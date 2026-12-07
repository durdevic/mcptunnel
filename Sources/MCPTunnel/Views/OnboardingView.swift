import SwiftUI

public struct OnboardingView: View {
    @ObservedObject var manager = TunnelProcessManager.shared
    var onComplete: () -> Void

    @State private var currentStep = 1

    // Step 1: Preset selection
    enum Preset: String, CaseIterable {
        case edits = "Edits (MetaPilot)"
        case blender = "Blender MCP"
        case opencode = "OpenCode Agent"
        case custom = "Custom MCP Server"

        var icon: String {
            switch self {
            case .edits: return "film"
            case .blender: return "cube"
            case .opencode: return "terminal"
            case .custom: return "slider.horizontal.3"
            }
        }

        var profileKey: String {
            switch self {
            case .edits: return "metapilot"
            case .blender: return "blender"
            case .opencode: return "opencode"
            case .custom: return "custom"
            }
        }

        var imageAssetName: String? {
            switch self {
            case .edits: return "edits"
            case .blender: return "blender"
            case .opencode: return nil
            case .custom: return nil
            }
        }

        var description: String {
            switch self {
            case .edits: return "Connects local video editor on port 19501"
            case .blender: return "Connects 3D modeling tools on port 9000"
            case .opencode: return "Drives a local coding agent on port 19503"
            case .custom: return "Connect any custom local MCP endpoint"
            }
        }
    }

    @State private var selectedPreset: Preset = .edits

    // Step 2: Credentials
    @State private var tunnelId: String = ""
    @State private var apiKey: String = ""
    @State private var bearerToken: String = ""
    @State private var customUrl: String = "http://127.0.0.1:19501/mcp"
    @State private var customPort: String = "8080"
    @State private var showApiKey: Bool = false
    @State private var copiedNotice: Bool = false
    @State private var setupError: String?
    @State private var setupProfileKey: String?
    @State private var customProfileKey = Preset.custom.profileKey

    private var setupIsReady: Bool {
        manager.state == .running && manager.currentProfile.profileKey == setupProfileKey
            && manager.currentProfile.tunnelId == tunnelId.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public init(onComplete: @escaping () -> Void) {
        self.onComplete = onComplete
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Top Header
            headerView
                .padding(.top, 24)
                .padding(.horizontal, 24)

            // Step Progress Indicator
            stepIndicator
                .padding(.vertical, 16)
                .padding(.horizontal, 24)

            Divider()

            // Step Content
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let message = setupError ?? manager.configurationError {
                        Text(message).foregroundColor(.red)
                    }
                    stepContent
                }
                .padding(24)
            }

            Divider()

            footerNavigation
                .padding(16)
                .background(Color(NSColor.windowBackgroundColor))
        }
        .frame(width: 580, height: 530)
        .onAppear {
            let profile = manager.currentProfile
            tunnelId = profile.tunnelId
            apiKey = profile.apiKey
            bearerToken = profile.mcpBearerToken
            customUrl = profile.mcpServerUrl
            customPort = String(profile.healthPort)
            selectedPreset = Preset.allCases.first { $0.profileKey == profile.profileKey } ?? .custom
            if selectedPreset == .custom { customProfileKey = profile.profileKey }
        }
    }

    @ViewBuilder
    private var stepContent: some View {
        switch currentStep {
        case 1: stepOneView
        case 2: stepTwoView
        case 3:
            if setupIsReady {
                stepThreeView
            } else {
                Text(manager.state.title)
                Text("Keep the tunnel connected while you add it in ChatGPT.")
            }
        default: EmptyView()
        }
    }

    // MARK: - Header & Step Indicator

    private var headerView: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(red: 0.05, green: 0.16, blue: 0.11))
                    .frame(width: 44, height: 44)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Welcome to MCP Tunnel")
                        .font(.headline)

                    HStack(spacing: 4) {
                        Text("by Uros")
                            .font(.caption2.bold())
                            .foregroundColor(.primary)

                        HStack(spacing: 3) {
                            Text("(")
                                .foregroundColor(.secondary)
                            Button("X") {
                                if let url = URL(string: "https://x.com/lucky_uros") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.link)
                            .help("Follow Uros on X (@lucky_uros)")

                            Text("·")
                                .foregroundColor(.secondary)

                            Button("IG") {
                                if let url = URL(string: "https://instagram.com/uros_luckynote") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.link)
                            .help("Follow Uros on Instagram (@uros_luckynote)")

                            Text(")")
                                .foregroundColor(.secondary)
                        }

                        Text("at")
                            .foregroundColor(.secondary)

                        Button("Luckynote ↗") {
                            if let url = URL(string: "https://luckynote.io?ref=mcptunnel_app") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.link)
                        .font(.caption2.bold())
                    }
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.12))
                    .cornerRadius(6)
                }
                Text("Connect local Mac applications to ChatGPT in 3 simple steps.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
    }

    private var stepIndicator: some View {
        HStack(spacing: 12) {
            stepBadge(number: 1, title: "Choose App", active: currentStep == 1, done: currentStep > 1)
            Rectangle()
                .fill(currentStep > 1 ? Color.accentColor : Color.secondary.opacity(0.3))
                .frame(height: 2)
            stepBadge(number: 2, title: "OpenAI Tunnel", active: currentStep == 2, done: currentStep > 2)
            Rectangle()
                .fill(currentStep > 2 ? Color.accentColor : Color.secondary.opacity(0.3))
                .frame(height: 2)
            stepBadge(number: 3, title: "ChatGPT Link", active: currentStep == 3, done: false)
        }
    }

    private func stepBadge(number: Int, title: String, active: Bool, done: Bool) -> some View {
        HStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(done ? Color.green : (active ? Color.accentColor : Color.secondary.opacity(0.2)))
                    .frame(width: 20, height: 20)
                if done {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                } else {
                    Text("\(number)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(active ? .white : .secondary)
                }
            }
            Text(title)
                .font(.system(size: 12, weight: active ? .semibold : .regular))
                .foregroundColor(active ? .primary : .secondary)
        }
    }

    // MARK: - Step 1: Choose Preset

    private var stepOneView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Select your local application:")
                .font(.subheadline.bold())

            ForEach(Preset.allCases, id: \.self) { preset in
                Button(action: {
                    guard selectedPreset != preset else { return }
                    selectedPreset = preset
                    let key = preset == .custom ? customProfileKey : preset.profileKey
                    let saved = manager.config.profiles.first { $0.profileKey == key }
                    tunnelId = saved?.tunnelId ?? ""
                    apiKey = saved?.apiKey ?? ""
                    bearerToken = saved?.mcpBearerToken ?? ""
                    switch preset {
                    case .edits:
                        customUrl = saved?.mcpServerUrl ?? TunnelConfig.editsProfile.mcpServerUrl
                        customPort = String(saved?.healthPort ?? 8080)
                    case .blender:
                        customUrl = saved?.mcpServerUrl ?? "http://127.0.0.1:9000/mcp"
                        customPort = String(saved?.healthPort ?? 8081)
                    case .opencode:
                        customUrl = saved?.mcpServerUrl ?? "http://127.0.0.1:19503/mcp"
                        customPort = String(saved?.healthPort ?? 8083)
                    case .custom:
                        customUrl = saved?.mcpServerUrl ?? ""
                        customPort = String(saved?.healthPort ?? 0)
                    }
                }) {
                    HStack(spacing: 14) {
                        presetIconView(for: preset)
                            .frame(width: 32, height: 32)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(preset.rawValue)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.primary)
                            Text(preset.description)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }

                        Spacer()

                        Image(systemName: selectedPreset == preset ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(selectedPreset == preset ? .accentColor : .secondary.opacity(0.5))
                    }
                    .padding(12)
                    .background(selectedPreset == preset ? Color.accentColor.opacity(0.08) : Color(NSColor.controlBackgroundColor))
                    .cornerRadius(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(selectedPreset == preset ? Color.accentColor : Color.clear, lineWidth: 1.5)
                    )
                }
                .buttonStyle(.plain)
            }

            if selectedPreset == .custom {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Local MCP Server URL:")
                        .font(.caption.bold())
                    TextField("http://127.0.0.1:PORT/mcp", text: $customUrl)
                        .textFieldStyle(.roundedBorder)
                }
                .padding(.top, 4)
            }

            Spacer()
        }
    }

    @ViewBuilder
    private func presetIconView(for preset: Preset) -> some View {
        if let assetName = preset.imageAssetName,
           let image = loadPresetImage(named: assetName) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 28, height: 28)
                .cornerRadius(6)
        } else {
            Image(systemName: preset.icon)
                .font(.system(size: 20))
                .foregroundColor(selectedPreset == preset ? .accentColor : .secondary)
        }
    }

    private func loadPresetImage(named name: String) -> NSImage? {
        if let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "PresetIcons"),
           let img = NSImage(contentsOf: url), img.isValid {
            return img
        }
        if let url = Bundle.main.url(forResource: name, withExtension: "png"),
           let img = NSImage(contentsOf: url), img.isValid {
            return img
        }
        if let resPath = Bundle.main.resourcePath {
            let direct = (resPath as NSString).appendingPathComponent("PresetIcons/\(name).png")
            if FileManager.default.fileExists(atPath: direct), let img = NSImage(contentsOfFile: direct), img.isValid {
                return img
            }
            let root = (resPath as NSString).appendingPathComponent("\(name).png")
            if FileManager.default.fileExists(atPath: root), let img = NSImage(contentsOfFile: root), img.isValid {
                return img
            }
        }
        if let path = Bundle.main.path(forResource: name, ofType: "png", inDirectory: "PresetIcons"),
           let img = NSImage(contentsOfFile: path), img.isValid {
            return img
        }
        if let path = Bundle.main.path(forResource: name, ofType: "png"),
           let img = NSImage(contentsOfFile: path), img.isValid {
            return img
        }
        if let img = NSImage(named: name), img.isValid {
            return img
        }
        return nil
    }

    // MARK: - Step 2: OpenAI Tunnel Credentials

    private var stepTwoView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Connect your OpenAI Tunnel:")
                .font(.subheadline.bold())

            Text("ChatGPT communicates with your Mac through a private outbound tunnel.")
                .font(.caption)
                .foregroundColor(.secondary)

            Text("Associate your tunnel with the right ChatGPT workspace. Use a restricted runtime key with Tunnels Read and Use permissions.")
                .font(.caption)
                .foregroundColor(.secondary)

            // Tunnel ID
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("1. OpenAI Tunnel ID")
                        .font(.caption.bold())
                    Spacer()
                    Button("Open Tunnels in Browser ↗") {
                        if let url = URL(string: "https://platform.openai.com/settings/organization/tunnels") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .font(.caption)
                    .buttonStyle(.link)

                    Button("Paste") {
                        if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty {
                            tunnelId = clip
                        }
                    }
                    .font(.caption)
                    .buttonStyle(.link)
                }
                TextField("tunnel_...", text: $tunnelId)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
            }

            // OpenAI API Key
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("2. OpenAI Runtime API Key (Tunnels Read + Use)")
                        .font(.caption.bold())
                    Spacer()
                    Button("Create API Key ↗") {
                        if let url = URL(string: "https://platform.openai.com/settings/organization/api-keys") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .font(.caption)
                    .buttonStyle(.link)

                    Button("Paste") {
                        if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty {
                            apiKey = clip
                        }
                    }
                    .font(.caption)
                    .buttonStyle(.link)

                    Button(showApiKey ? "Hide" : "Show") { showApiKey.toggle() }
                        .font(.caption)
                        .buttonStyle(.link)
                }
                if showApiKey {
                    TextField("sk-proj-...", text: $apiKey)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                } else {
                    SecureField("sk-proj-...", text: $apiKey)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                }
            }

            // Bearer Token
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("3. Target MCP Bearer Token (Optional)")
                        .font(.caption.bold())
                    Spacer()
                    Button("Paste") {
                        if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty {
                            bearerToken = clip
                        }
                    }
                    .font(.caption)
                    .buttonStyle(.link)
                }
                SecureField("Token if required by your MCP app...", text: $bearerToken)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))

                if selectedPreset == .edits {
                    Text("Edits frequently resets this token on restart or updates. Copy from Edits Settings (⌘,) → Automation.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()
        }
    }

    // MARK: - Step 3: Connect in ChatGPT

    private var stepThreeView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Link Tunnel to ChatGPT:")
                .font(.subheadline.bold())

            // Highlight Box with Tunnel ID & Copy
            VStack(alignment: .leading, spacing: 8) {
                Text("Your Tunnel ID:")
                    .font(.caption.bold())
                    .foregroundColor(.secondary)

                HStack {
                    Text(tunnelId.isEmpty ? "tunnel_YOUR_ID" : tunnelId)
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button(copiedNotice ? "Copied! ✓" : "Copy ID") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(tunnelId, forType: .string)
                        copiedNotice = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                            copiedNotice = false
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            .padding(12)
            .background(Color.accentColor.opacity(0.1))
            .cornerRadius(8)

            // Step by step instructions
            VStack(alignment: .leading, spacing: 8) {
                Text("In ChatGPT:")
                    .font(.caption.bold())

                HStack(alignment: .top, spacing: 8) {
                    Text("1.")
                        .font(.caption.bold())
                    Text("Open **Plugins** in ChatGPT.")
                        .font(.caption)
                    Spacer()
                    Button("Open ChatGPT ↗") {
                        if let url = URL(string: "https://chatgpt.com/plugins") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .font(.caption)
                    .buttonStyle(.link)
                }

                HStack(alignment: .top, spacing: 8) {
                    Text("2.")
                        .font(.caption.bold())
                    Text("Click **+ Add Custom MCP Server**.")
                        .font(.caption)
                }

                HStack(alignment: .top, spacing: 8) {
                    Text("3.")
                        .font(.caption.bold())
                    Text("Choose **Tunnel** as Connection Type and paste your Tunnel ID.")
                        .font(.caption)
                }

                HStack(alignment: .top, spacing: 8) {
                    Text("4.")
                        .font(.caption.bold())
                    Text("Configure authentication for your connector and create the plugin.")
                        .font(.caption)
                }
            }
            .padding(12)
            .background(Color(NSColor.controlBackgroundColor))
            .cornerRadius(8)

            Spacer()
        }
    }

    // MARK: - Footer Navigation

    private var footerNavigation: some View {
        HStack {
            if currentStep > 1 {
                Button("Back") {
                    if currentStep == 3 { manager.stop() }
                    setupError = nil
                    currentStep -= 1
                }
            }

            Spacer()

            if currentStep == 1 {
                Button("Continue") { currentStep = 2 }
                    .buttonStyle(.borderedProminent)
            } else if currentStep == 2 {
                Button("Start Tunnel") { startTunnel() }
                    .buttonStyle(.borderedProminent)
            } else if setupIsReady {
                Button("Finish Setup") {
                    var updated = manager.config
                    updated.hasCompletedOnboarding = true
                    if manager.updateConfig(updated) { onComplete() }
                }
                .buttonStyle(.borderedProminent)
            } else if manager.state != .starting {
                Button("Retry Connection") { startTunnel() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private func startTunnel() {
        guard let port = Int(customPort), (0...65535).contains(port) else {
            setupError = "Enter a valid health port."
            return
        }
        let profile = AppProfile(
            name: selectedPreset.rawValue,
            profileKey: selectedPreset == .custom ? customProfileKey : selectedPreset.profileKey,
            tunnelId: tunnelId.trimmingCharacters(in: .whitespacesAndNewlines),
            apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
            mcpServerUrl: customUrl.trimmingCharacters(in: .whitespacesAndNewlines),
            mcpBearerToken: bearerToken.trimmingCharacters(in: .whitespacesAndNewlines),
            healthPort: port,
            iconName: selectedPreset.icon
        )

        guard !profile.tunnelId.isEmpty, !profile.apiKey.isEmpty, profile.endpoint != nil else {
            setupError = "Enter a tunnel ID, restricted runtime key, and a valid MCP URL."
            return
        }
        setupError = nil
        var updated = manager.config
        updated.activeProfile = profile
        guard manager.updateConfig(updated) else { return }
        setupProfileKey = profile.profileKey
        currentStep = 3
        manager.restart()
    }
}
