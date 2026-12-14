import Foundation
import Combine
import Security

public enum TunnelState: Equatable {
    case stopped
    case starting
    case running
    case error(String)

    public var title: String {
        switch self {
        case .stopped: return "Stopped"
        case .starting: return "Connecting..."
        case .running: return "Connected"
        case .error(let err): return "Error: \(err)"
        }
    }

    public var statusDotColor: String {
        switch self {
        case .stopped: return "red"
        case .starting: return "yellow"
        case .running: return "green"
        case .error: return "red"
        }
    }
}

public class TunnelProcessManager: ObservableObject {
    public static let shared = TunnelProcessManager()

    @Published public private(set) var config: TunnelConfig
    @Published public private(set) var configurationError: String?

    @Published private var states: [String: TunnelState] = [:]
    @Published private var logsByProfile: [String: [String]] = [:]
    @Published private var reachabilityByProfile: [String: Bool] = [:]
    @Published private var uptimesByProfile: [String: Int] = [:]
    @Published public private(set) var isRestartingOpenCodeBridge = false
    @Published private var bridgeRestartMessages: [URL: String] = [:]

    private final class Runtime {
        let key: String
        var process: Process?
        var stdoutPipe: Pipe?
        var runDirectory: URL?
        var readyDeadline: Date?
        var startedAt: Date?
        var pendingRestart = false
        var stopRequested = false
        var healthRequest: URLSessionDataTask?
        var logBuffer = Data()
        var secrets: [String] = []

        init(key: String) {
            self.key = key
        }
    }

    private var runtimes: [String: Runtime] = [:]
    private var reachabilityRequests: [String: URLSessionDataTask] = [:]
    private var reachabilityGenerations: [String: UUID] = [:]
    private var ticker: AnyCancellable?
    private var canSaveConfiguration = true
    private var nextBridgeProbe = Date.distantPast
    private var bridgeProbeID: UUID?
    private var lastBridgeProbeURL: URL?
    private var bridgeMisses = 0
    private var attemptedBridgeRecovery: Set<URL> = []

    private init() {
        do {
            config = try TunnelConfig.load()
        } catch {
            config = .defaultConfig
            canSaveConfiguration = false
            configurationError = error.localizedDescription
        }
        testMcpReachability()
        ensureTicker()
    }

    // MARK: - Config

    public var currentProfile: AppProfile { config.activeProfile }

    public func profile(for key: String) -> AppProfile? {
        config.profiles.first { $0.profileKey == key }
    }

    @discardableResult
    public func updateConfig(_ newConfig: TunnelConfig) -> Bool {
        guard canSaveConfiguration else { return false }
        do {
            try newConfig.save()
        } catch {
            configurationError = error.localizedDescription
            return false
        }

        let oldProfiles = Dictionary(
            uniqueKeysWithValues: config.profiles.map { ($0.profileKey, $0) }
        )
        config = newConfig
        configurationError = nil

        // Stop profiles that were removed.
        let removedKeys = runtimes.keys.filter { key in
            !newConfig.profiles.contains(where: { $0.profileKey == key })
        }
        for key in removedKeys {
            stop(profileKey: key)
            runtimes.removeValue(forKey: key)
            var statesCopy = states
            statesCopy.removeValue(forKey: key)
            states = statesCopy
            var logsCopy = logsByProfile
            logsCopy.removeValue(forKey: key)
            logsByProfile = logsCopy
            var reachCopy = reachabilityByProfile
            reachCopy.removeValue(forKey: key)
            reachabilityByProfile = reachCopy
            var uptimeCopy = uptimesByProfile
            uptimeCopy.removeValue(forKey: key)
            uptimesByProfile = uptimeCopy
        }

        // Restart running profiles whose definition changed.
        var restarts: [String] = []
        for (key, runtime) in runtimes where runtime.process != nil {
            guard let old = oldProfiles[key],
                  let updated = newConfig.profiles.first(where: { $0.profileKey == key }),
                  old != updated else { continue }
            restarts.append(key)
        }

        testMcpReachability()
        for key in restarts { restart(profileKey: key) }
        return true
    }

    public func selectProfile(key: String) {
        guard key != config.activeProfileKey,
              config.profiles.contains(where: { $0.profileKey == key }) else { return }
        var updated = config
        updated.activeProfileKey = key
        updateConfig(updated)
    }

    @discardableResult
    public func addProfile(_ profile: AppProfile) -> Bool {
        guard AppProfile.validProfileKey(profile.profileKey),
              !config.profiles.contains(where: { $0.profileKey == profile.profileKey }) else {
            configurationError = "Use a unique profile key with letters, numbers, hyphens or underscores."
            return false
        }
        guard profile.endpoint != nil, (0...65535).contains(profile.healthPort) else {
            configurationError = "Enter a loopback HTTP or HTTPS MCP URL and a valid health port."
            return false
        }
        var updated = config
        updated.activeProfile = profile
        return updateConfig(updated)
    }

    public func deleteProfile(key: String) {
        guard config.profiles.count > 1 else { return }
        stop(profileKey: key)
        var updated = config
        updated.profiles.removeAll(where: { $0.profileKey == key })
        if updated.activeProfileKey == key, let first = updated.profiles.first {
            updated.activeProfileKey = first.profileKey
        }
        updateConfig(updated)
    }

    // MARK: - Per-profile state

    public func state(for key: String) -> TunnelState {
        states[key] ?? .stopped
    }

    public func logs(for key: String) -> [String] {
        logsByProfile[key] ?? []
    }

    public func isMcpReachable(for key: String) -> Bool? {
        reachabilityByProfile[key]
    }

    public func uptime(for key: String) -> Int {
        uptimesByProfile[key] ?? 0
    }

    public func isRunning(_ key: String) -> Bool {
        runtimes[key]?.process != nil
    }

    public var runningProfileKeys: [String] {
        config.profiles.map(\.profileKey).filter { isRunning($0) }
    }

    // Legacy accessors for the active profile, used by the status card.
    public var state: TunnelState { state(for: config.activeProfileKey) }

    public var activeStatePublisher: AnyPublisher<TunnelState, Never> {
        Publishers.CombineLatest($states, $config)
            .map { states, config in states[config.activeProfileKey] ?? .stopped }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }
    public var logs: [String] { logs(for: config.activeProfileKey) }
    public var isMcpReachable: Bool? { isMcpReachable(for: config.activeProfileKey) }
    public var uptimeSeconds: Int { uptime(for: config.activeProfileKey) }

    private func setState(_ value: TunnelState, for key: String) {
        var copy = states
        copy[key] = value
        states = copy
    }

    private func setReachability(_ value: Bool?, for key: String) {
        var copy = reachabilityByProfile
        if let value {
            copy[key] = value
        } else {
            copy.removeValue(forKey: key)
        }
        reachabilityByProfile = copy
    }

    // MARK: - Lifecycle

    public func start() {
        start(profileKey: config.activeProfileKey)
    }

    public func start(profileKey key: String) {
        guard let profile = profile(for: key) else { return }
        let runtime = runtimes[key] ?? Runtime(key: key)
        runtimes[key] = runtime
        guard runtime.process == nil else { return }
        guard canSaveConfiguration else {
            setState(.error(configurationError ?? "Saved configuration is unavailable."), for: key)
            return
        }
        guard let endpoint = profile.endpoint, (0...65535).contains(profile.healthPort),
              !profile.tunnelId.isEmpty, !profile.apiKey.isEmpty else {
            setState(
                .error("Enter a tunnel ID, runtime API key, loopback HTTP or HTTPS MCP URL, and valid health port."),
                for: key
            )
            return
        }
        if profile.healthPort > 0, let conflict = config.profiles.first(where: {
            $0.profileKey != key && $0.healthPort == profile.healthPort && isRunning($0.profileKey)
        }) {
            setState(
                .error("Health port \(profile.healthPort) is already used by '\(conflict.name)'."),
                for: key
            )
            return
        }
        guard let binary = TunnelBinaryManager.shared.resolvedBinaryURL else {
            setState(.error("The bundled tunnel-client executable is missing."), for: key)
            return
        }

        setState(.starting, for: key)
        runtime.stopRequested = false
        runtime.pendingRestart = false
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MCP Tunnel-\(UUID())", isDirectory: true)

        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
            runtime.runDirectory = directory
            let configFile = directory.appendingPathComponent("config.yaml")
            try Data("config_version: 1\n".utf8).write(to: configFile)

            let child = Process()
            child.executableURL = binary
            child.arguments = ["run", "--config", configFile.path]
            var environment = [
                "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                "CONTROL_PLANE_TUNNEL_ID": profile.tunnelId,
                "CONTROL_PLANE_API_KEY": profile.apiKey,
                "MCP_SERVER_URL": endpoint.absoluteString,
                "MCP_OAUTH_DISCOVERY": "disabled",
                "OPEN_WEB_UI": "false",
                "HEALTH_LISTEN_ADDR": "127.0.0.1:\(profile.healthPort)",
                "HEALTH_URL_FILE": directory.appendingPathComponent("health-url").path
            ]
            let bearerToken: String
            if profile.mcpBearerToken.isEmpty,
               profile.profileKey == TunnelConfig.editsProfile.profileKey,
               endpoint.absoluteString == TunnelConfig.editsProfile.mcpServerUrl {
                bearerToken = readEditsBearerToken() ?? ""
            } else {
                bearerToken = profile.mcpBearerToken
            }
            if !bearerToken.isEmpty {
                environment["MCPTUNNEL_MCP_AUTHORIZATION"] = "Bearer \(bearerToken)"
                let reference = "Authorization: env:MCPTUNNEL_MCP_AUTHORIZATION"
                environment["MCP_EXTRA_HEADERS"] = reference
                environment["MCP_DISCOVERY_EXTRA_HEADERS"] = reference
            }
            child.environment = environment
            runtime.secrets = [profile.apiKey, bearerToken]

            let pipe = Pipe()
            child.standardOutput = pipe
            child.standardError = pipe
            runtime.stdoutPipe = pipe
            runtime.logBuffer.removeAll()
            pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let bytes = handle.availableData
                guard !bytes.isEmpty else { return }
                DispatchQueue.main.async {
                    self?.readLogs(bytes, for: key)
                }
            }
            child.terminationHandler = { [weak self] exited in
                DispatchQueue.main.async {
                    self?.processExited(exited)
                }
            }

            try child.run()
            runtime.process = child
            runtime.readyDeadline = Date().addingTimeInterval(45)
            appendLog("[TunnelBar] Started tunnel client for '\(profile.name)'.", for: key)
        } catch {
            clearRuntime(runtime)
            setState(.error("Could not start tunnel-client: \(error.localizedDescription)"), for: key)
        }
    }

    public func stop() {
        stop(profileKey: config.activeProfileKey)
    }

    public func stop(profileKey key: String) {
        guard let runtime = runtimes[key] else { return }
        runtime.pendingRestart = false
        runtime.healthRequest?.cancel()
        runtime.healthRequest = nil
        guard let child = runtime.process, !runtime.stopRequested else {
            setState(.stopped, for: key)
            return
        }
        runtime.stopRequested = true
        setState(.stopped, for: key)
        stopUptime(for: key)
        if child.isRunning { child.terminate() }
    }

    public func restart() {
        restart(profileKey: config.activeProfileKey)
    }

    public func restart(profileKey key: String) {
        let runtime = runtimes[key] ?? Runtime(key: key)
        runtimes[key] = runtime
        guard runtime.process != nil else {
            start(profileKey: key)
            return
        }
        runtime.pendingRestart = true
        stop(profileKey: key)
    }

    public func startAll() {
        for profile in config.profiles {
            start(profileKey: profile.profileKey)
        }
    }

    public func startAutoStartProfiles() {
        for profile in config.profiles where profile.autoStart {
            guard !profile.tunnelId.isEmpty, !profile.apiKey.isEmpty, profile.endpoint != nil else { continue }
            start(profileKey: profile.profileKey)
        }
    }

    public func stopAll() {
        for profile in config.profiles {
            stop(profileKey: profile.profileKey)
        }
    }

    private func processExited(_ child: Process) {
        guard let entry = runtimes.first(where: { $0.value.process === child }) else { return }
        let key = entry.key
        let runtime = entry.value
        let restart = runtime.pendingRestart
        runtime.pendingRestart = false
        let expected = runtime.stopRequested
        let status = child.terminationStatus
        clearRuntime(runtime)
        appendLog("[TunnelBar] Tunnel client exited with status \(status).", for: key)
        if !expected {
            setState(.error("Tunnel client exited. Check the logs for details."), for: key)
        } else {
            setState(.stopped, for: key)
        }
        if restart { start(profileKey: key) }
    }

    private func clearRuntime(_ runtime: Runtime) {
        runtime.process = nil
        runtime.stopRequested = false
        runtime.readyDeadline = nil
        runtime.healthRequest?.cancel()
        runtime.healthRequest = nil
        stopUptime(for: runtime.key)
        runtime.stdoutPipe?.fileHandleForReading.readabilityHandler = nil
        runtime.stdoutPipe = nil
        runtime.logBuffer.removeAll()
        if let directory = runtime.runDirectory {
            try? FileManager.default.removeItem(at: directory)
        }
        runtime.runDirectory = nil
    }

    // MARK: - Health

    private func ensureTicker() {
        guard ticker == nil else { return }
        ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in
                self?.tick()
            }
    }

    private func tick() {
        for (key, runtime) in runtimes {
            guard let child = runtime.process, child.isRunning else { continue }
            if let started = runtime.startedAt {
                let value = Int(Date().timeIntervalSince(started))
                if uptimesByProfile[key] != value {
                    var copy = uptimesByProfile
                    copy[key] = value
                    uptimesByProfile = copy
                }
            }
            pollHealth(profileKey: key, runtime: runtime)
        }
        pollOpenCodeBridge()
    }

    public func pollHealth() {
        guard let runtime = runtimes[config.activeProfileKey] else { return }
        pollHealth(profileKey: config.activeProfileKey, runtime: runtime)
    }

    private func pollHealth(profileKey key: String, runtime: Runtime) {
        guard let child = runtime.process, child.isRunning, !runtime.stopRequested,
              runtime.healthRequest == nil else { return }
        if let deadline = runtime.readyDeadline, Date() > deadline {
            stop(profileKey: key)
            setState(
                .error("The tunnel did not become ready. Check your workspace, key permissions, and logs."),
                for: key
            )
            return
        }
        guard let url = healthBaseURL(for: runtime)?.appendingPathComponent("readyz") else { return }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.timeoutInterval = 2
        runtime.healthRequest = URLSession.shared.dataTask(with: request) { [weak self] _, response, _ in
            DispatchQueue.main.async {
                guard let self = self, runtime.process === child, !runtime.stopRequested else { return }
                runtime.healthRequest = nil
                if (response as? HTTPURLResponse)?.statusCode == 200, response?.url == url {
                    if self.state(for: key) != .running {
                        self.setState(.running, for: key)
                        runtime.readyDeadline = nil
                        runtime.startedAt = Date()
                        var copy = self.uptimesByProfile
                        copy[key] = 0
                        self.uptimesByProfile = copy
                    }
                } else if self.state(for: key) == .running {
                    self.setState(.starting, for: key)
                    runtime.readyDeadline = Date().addingTimeInterval(45)
                    runtime.startedAt = nil
                    self.stopUptime(for: key)
                }
            }
        }
        runtime.healthRequest?.resume()
    }

    public var dashboardURL: URL? {
        dashboardURL(profileKey: config.activeProfileKey)
    }

    public func dashboardURL(profileKey key: String) -> URL? {
        guard state(for: key) == .running, let runtime = runtimes[key] else { return nil }
        return healthBaseURL(for: runtime)?.appendingPathComponent("ui")
    }

    private func healthBaseURL(for runtime: Runtime) -> URL? {
        guard let file = runtime.runDirectory?.appendingPathComponent("health-url"),
              let address = try? String(contentsOf: file, encoding: .utf8),
              let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "http", url.host == "127.0.0.1", url.port != nil else { return nil }
        return url
    }

    // MARK: - OpenCode bridge recovery

    public var canRestartOpenCodeBridge: Bool {
        OpenCodeBridgeService.healthURL(for: currentProfile) != nil
    }

    public var openCodeBridgeRestartMessage: String? {
        guard let url = OpenCodeBridgeService.healthURL(for: currentProfile) else { return nil }
        return bridgeRestartMessages[url]
    }

    public func restartOpenCodeBridge() {
        restartOpenCodeBridge(for: currentProfile)
    }

    private var monitoredBridgeProfile: AppProfile {
        config.profiles.first(where: { profile in
            let runtime = runtimes[profile.profileKey]
            return runtime?.process?.isRunning == true && runtime?.stopRequested == false
                && OpenCodeBridgeService.healthURL(for: profile) != nil
        }) ?? currentProfile
    }

    private func pollOpenCodeBridge() {
        guard !isRestartingOpenCodeBridge, bridgeProbeID == nil, Date() >= nextBridgeProbe else { return }
        guard let url = OpenCodeBridgeService.healthURL(for: monitoredBridgeProfile) else {
            lastBridgeProbeURL = nil
            bridgeMisses = 0
            return
        }
        if lastBridgeProbeURL != url {
            lastBridgeProbeURL = url
            bridgeMisses = 0
        }

        nextBridgeProbe = Date().addingTimeInterval(5)
        let probeID = UUID()
        bridgeProbeID = probeID
        Task { @MainActor in
            let health = await OpenCodeBridgeService.health(at: url)
            guard bridgeProbeID == probeID else { return }
            bridgeProbeID = nil
            let monitored = monitoredBridgeProfile
            guard OpenCodeBridgeService.healthURL(for: monitored) == url else {
                lastBridgeProbeURL = nil
                return
            }

            switch health {
            case .ready:
                bridgeMisses = 0
                attemptedBridgeRecovery.remove(url)
            case .unexpectedResponse:
                bridgeMisses = 0
            case .unavailable:
                guard !attemptedBridgeRecovery.contains(url) else { return }
                bridgeMisses += 1
                if bridgeMisses >= 2 { restartOpenCodeBridge(for: monitored) }
            }
        }
    }

    private func restartOpenCodeBridge(for profile: AppProfile) {
        guard !isRestartingOpenCodeBridge,
              let url = OpenCodeBridgeService.healthURL(for: profile) else { return }
        isRestartingOpenCodeBridge = true
        bridgeRestartMessages[url] = nil
        attemptedBridgeRecovery.insert(url)
        bridgeProbeID = nil
        bridgeMisses = 0
        appendLog("[TunnelBar] Restarting the local OpenCode bridge.", for: profile.profileKey)

        Task { @MainActor in
            let message: String
            if await OpenCodeBridgeService.kickstart() {
                let deadline = Date().addingTimeInterval(30)
                var ready = false
                repeat {
                    if case .ready = await OpenCodeBridgeService.health(at: url) {
                        ready = true
                        break
                    }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                } while Date() < deadline
                if ready {
                    attemptedBridgeRecovery.remove(url)
                    message = "OpenCode bridge is back online."
                } else {
                    message = "OpenCode bridge did not become ready. Check its service log."
                }
            } else {
                message = "Could not restart the OpenCode bridge. Check that its login service is installed."
            }

            bridgeRestartMessages[url] = message
            isRestartingOpenCodeBridge = false
            nextBridgeProbe = Date().addingTimeInterval(5)
            if let updated = self.profile(for: profile.profileKey),
               OpenCodeBridgeService.healthURL(for: updated) == url {
                appendLog("[TunnelBar] \(message)", for: profile.profileKey)
                testMcpReachability(profileKey: profile.profileKey)
            }
        }
    }

    // MARK: - Reachability

    public func testMcpReachability() {
        testMcpReachability(profileKey: config.activeProfileKey)
    }

    public func testMcpReachability(profileKey key: String) {
        reachabilityRequests[key]?.cancel()
        let generation = UUID()
        reachabilityGenerations[key] = generation
        setReachability(nil, for: key)
        guard let profile = profile(for: key), let url = profile.endpoint else {
            setReachability(false, for: key)
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 2
        let task = URLSession.shared.dataTask(with: request) { [weak self] _, response, _ in
            DispatchQueue.main.async {
                guard let self = self,
                      self.reachabilityGenerations[key] == generation else { return }
                self.setReachability(response is HTTPURLResponse, for: key)
            }
        }
        reachabilityRequests[key] = task
        task.resume()
    }

    // MARK: - Uptime

    private func stopUptime(for key: String) {
        if uptimesByProfile[key] != nil {
            var copy = uptimesByProfile
            copy.removeValue(forKey: key)
            uptimesByProfile = copy
        }
    }

    // MARK: - Edits token

    private func readEditsBearerToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.burbn.basel.mac.mcp-bearer-token",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - Logs

    private func readLogs(_ bytes: Data, for key: String) {
        guard let runtime = runtimes[key] else { return }
        runtime.logBuffer.append(bytes)
        while let newline = runtime.logBuffer.firstIndex(of: 10) {
            let line = runtime.logBuffer[..<newline]
            if line.count <= 16_384 {
                var value = String(decoding: line, as: UTF8.self)
                for secret in runtime.secrets where !secret.isEmpty {
                    value = value.replacingOccurrences(of: secret, with: "[redacted]")
                }
                appendLog(value, for: key)
            }
            runtime.logBuffer.removeSubrange(...newline)
        }
        if runtime.logBuffer.count > 16_384 {
            // Suppress the remainder of an overlong line, including split secrets.
            runtime.logBuffer = Data(repeating: 32, count: 16_385)
        }
    }

    public func appendLog(_ message: String) {
        appendLog(message, for: config.activeProfileKey)
    }

    public func appendLog(_ message: String, for key: String) {
        let timestamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        var copy = logsByProfile
        var lines = copy[key] ?? []
        lines.append("[\(timestamp)] \(message)")
        if lines.count > 1000 {
            lines.removeFirst(lines.count - 1000)
        }
        copy[key] = lines
        logsByProfile = copy
    }

    public func clearLogs() {
        clearLogs(profileKey: config.activeProfileKey)
    }

    public func clearLogs(profileKey key: String) {
        var copy = logsByProfile
        copy.removeValue(forKey: key)
        logsByProfile = copy
    }
}
