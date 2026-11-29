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

    @Published public var state: TunnelState = .stopped
    @Published public private(set) var config: TunnelConfig
    @Published public var logs: [String] = []
    @Published public var isMcpReachable: Bool?
    @Published public var uptimeSeconds = 0
    @Published public private(set) var configurationError: String?

    private var process: Process?
    private var stdoutPipe: Pipe?
    private var logBuffer = Data()
    private var runDirectory: URL?
    private var healthTimer: AnyCancellable?
    private var healthRequest: URLSessionDataTask?
    private var reachabilityRequest: URLSessionDataTask?
    private var reachabilityGeneration = UUID()
    private var uptimeTimer: AnyCancellable?
    private var startTimestamp: Date?
    private var readyDeadline: Date?
    private var pendingRestart = false
    private var stopRequested = false
    private var canSaveConfiguration = true

    private init() {
        do {
            config = try TunnelConfig.load()
        } catch {
            config = .defaultConfig
            canSaveConfiguration = false
            configurationError = error.localizedDescription
        }
        testMcpReachability()
    }

    public var currentProfile: AppProfile { config.activeProfile }

    @discardableResult
    public func updateConfig(_ newConfig: TunnelConfig) -> Bool {
        guard canSaveConfiguration else { return false }
        do {
            try newConfig.save()
            if newConfig.activeProfile != currentProfile { stop() }
            config = newConfig
            configurationError = nil
            testMcpReachability()
            return true
        } catch {
            configurationError = error.localizedDescription
            return false
        }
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
        var updated = config
        updated.profiles.removeAll(where: { $0.profileKey == key })
        if updated.activeProfileKey == key, let first = updated.profiles.first {
            updated.activeProfileKey = first.profileKey
        }
        updateConfig(updated)
    }

    public var dashboardURL: URL? {
        guard state == .running else { return nil }
        return healthBaseURL?.appendingPathComponent("ui")
    }

    private var healthBaseURL: URL? {
        guard let file = runDirectory?.appendingPathComponent("health-url"),
              let address = try? String(contentsOf: file, encoding: .utf8),
              let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "http", url.host == "127.0.0.1", url.port != nil else { return nil }
        return url
    }

    public func start() {
        guard process == nil else { return }
        let profile = currentProfile
        guard canSaveConfiguration else {
            state = .error(configurationError ?? "Saved configuration is unavailable.")
            return
        }
        guard let endpoint = profile.endpoint, (0...65535).contains(profile.healthPort),
              !profile.tunnelId.isEmpty, !profile.apiKey.isEmpty else {
            state = .error("Enter a tunnel ID, runtime API key, loopback HTTP or HTTPS MCP URL, and valid health port.")
            return
        }
        guard let binary = TunnelBinaryManager.shared.resolvedBinaryURL else {
            state = .error("The bundled tunnel-client executable is missing.")
            return
        }

        state = .starting
        stopRequested = false
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MCP Tunnel-\(UUID())", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                   attributes: [.posixPermissions: 0o700])
            runDirectory = directory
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

            let pipe = Pipe()
            child.standardOutput = pipe
            child.standardError = pipe
            stdoutPipe = pipe
            logBuffer.removeAll()
            pipe.fileHandleForReading.readabilityHandler = { [weak self, weak child] handle in
                let bytes = handle.availableData
                guard !bytes.isEmpty else { return }
                DispatchQueue.main.async {
                    guard let self = self, let child = child, self.process === child else { return }
                    self.readLogs(bytes, secrets: [profile.apiKey, bearerToken])
                }
            }
            child.terminationHandler = { [weak self] exited in
                DispatchQueue.main.async {
                    self?.processExited(exited)
                }
            }

            try child.run()
            process = child
            readyDeadline = Date().addingTimeInterval(45)
            healthTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect().sink { [weak self] _ in
                self?.pollHealth()
            }
            appendLog("[TunnelBar] Started tunnel client for '\(profile.name)'.")
        } catch {
            clearRun()
            state = .error("Could not start tunnel-client: \(error.localizedDescription)")
        }
    }

    public func stop() {
        pendingRestart = false
        guard let child = process, !stopRequested else { return }
        stopRequested = true
        state = .stopped
        stopUptimeTimer()
        healthTimer?.cancel()
        healthRequest?.cancel()
        if child.isRunning { child.terminate() }
    }

    public func restart() {
        guard process != nil else {
            start()
            return
        }
        stop()
        pendingRestart = true
    }

    private func processExited(_ child: Process) {
        guard process === child else { return }
        let restart = pendingRestart
        pendingRestart = false
        let expected = stopRequested
        let status = child.terminationStatus
        clearRun()
        appendLog("[TunnelBar] Tunnel client exited with status \(status).")
        if !expected { state = .error("Tunnel client exited. Check the logs for details.") }
        if restart { start() }
    }

    private func clearRun() {
        process = nil
        stopRequested = false
        readyDeadline = nil
        healthTimer?.cancel()
        healthTimer = nil
        healthRequest?.cancel()
        healthRequest = nil
        stopUptimeTimer()
        stdoutPipe?.fileHandleForReading.readabilityHandler = nil
        stdoutPipe = nil
        logBuffer.removeAll()
        if let directory = runDirectory { try? FileManager.default.removeItem(at: directory) }
        runDirectory = nil
    }

    public func pollHealth() {
        guard let child = process, child.isRunning, !stopRequested, healthRequest == nil else { return }
        if let deadline = readyDeadline, Date() > deadline {
            stop()
            state = .error("The tunnel did not become ready. Check your workspace, key permissions, and logs.")
            return
        }
        guard let url = healthBaseURL?.appendingPathComponent("readyz") else { return }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.timeoutInterval = 2
        healthRequest = URLSession.shared.dataTask(with: request) { [weak self, weak child] _, response, _ in
            DispatchQueue.main.async {
                guard let self = self, let child = child, self.process === child, !self.stopRequested else { return }
                self.healthRequest = nil
                if (response as? HTTPURLResponse)?.statusCode == 200, response?.url == url {
                    if self.state != .running {
                        self.state = .running
                        self.readyDeadline = nil
                        self.startTimestamp = Date()
                        self.startUptimeTimer()
                    }
                } else if self.state == .running {
                    self.state = .starting
                    self.readyDeadline = Date().addingTimeInterval(45)
                    self.stopUptimeTimer()
                }
            }
        }
        healthRequest?.resume()
    }

    public func testMcpReachability() {
        reachabilityRequest?.cancel()
        let generation = UUID()
        reachabilityGeneration = generation
        isMcpReachable = nil
        guard let url = currentProfile.endpoint else {
            isMcpReachable = false
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 2
        reachabilityRequest = URLSession.shared.dataTask(with: request) { [weak self] _, response, _ in
            DispatchQueue.main.async {
                guard let self = self, self.reachabilityGeneration == generation else { return }
                self.isMcpReachable = response is HTTPURLResponse
            }
        }
        reachabilityRequest?.resume()
    }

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

    private func readLogs(_ bytes: Data, secrets: [String]) {
        logBuffer.append(bytes)
        while let newline = logBuffer.firstIndex(of: 10) {
            let line = logBuffer[..<newline]
            if line.count <= 16_384 {
                var value = String(decoding: line, as: UTF8.self)
                for secret in secrets where !secret.isEmpty {
                    value = value.replacingOccurrences(of: secret, with: "[redacted]")
                }
                appendLog(value)
            }
            logBuffer.removeSubrange(...newline)
        }
        if logBuffer.count > 16_384 {
            // Suppress the remainder of an overlong line, including split secrets.
            logBuffer = Data(repeating: 32, count: 16_385)
        }
    }

    private func startUptimeTimer() {
        uptimeTimer?.cancel()
        uptimeTimer = Timer.publish(every: 1.0, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self = self, let start = self.startTimestamp else { return }
                self.uptimeSeconds = Int(Date().timeIntervalSince(start))
            }
    }

    private func stopUptimeTimer() {
        uptimeTimer?.cancel()
        uptimeTimer = nil
        startTimestamp = nil
        uptimeSeconds = 0
    }

    public func appendLog(_ message: String) {
        let timestamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        logs.append("[\(timestamp)] \(message)")
        if logs.count > 1000 {
            logs.removeFirst(logs.count - 1000)
        }
    }

    public func clearLogs() {
        logs.removeAll()
    }
}
