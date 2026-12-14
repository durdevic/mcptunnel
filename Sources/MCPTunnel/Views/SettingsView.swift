import SwiftUI

public struct SettingsView: View {
    @ObservedObject var manager = TunnelProcessManager.shared
    @ObservedObject private var binaryManager = TunnelBinaryManager.shared

    @State private var selectedTab = 0
    @State private var selectedProfileKey: String = ""

    // Profile form fields
    @State private var name: String = ""
    @State private var tunnelId: String = ""
    @State private var apiKey: String = ""
    @State private var mcpServerUrl: String = ""
    @State private var mcpBearerToken: String = ""
    @State private var healthPort: String = ""
    @State private var iconName: String = "app.badge.fill"
    @State private var autoStart: Bool = true
    @State private var bridgeFolders: [String] = []

    // Global settings
    @State private var autoStartOnLaunch: Bool = false
    @State private var showMenuBarIcon: Bool = true

    @State private var showApiKey: Bool = false
    @State private var showToken: Bool = false
    @State private var saveSuccessMessage: String? = nil
    @State private var formError: String?
    @State private var logFilter: String = ""
    @State private var logProfileKey: String = ""
    @State private var autoScrollLogs: Bool = true
    @State private var showingAddProfileSheet: Bool = false
    @State private var selectedTunnelKeys: Set<String> = []

    // New profile sheet fields
    @State private var newName: String = ""
    @State private var newKey: String = ""
    @State private var newPort: String = "0"
    @State private var newUrl: String = "http://127.0.0.1:8000/mcp"
    @State private var newIcon: String = "cube"

    public init(initialTab: Int = 0) {
        _selectedTab = State(initialValue: initialTab)
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let message = formError ?? manager.configurationError {
                Text(message).foregroundColor(.red).padding(.horizontal)
            }
            TabView(selection: $selectedTab) {
                statusTab
                    .tabItem {
                        Label("Status", systemImage: "gauge.with.needle")
                    }
                    .tag(0)

                profilesAndVariablesTab
                    .tabItem {
                        Label("App Profiles & Variables", systemImage: "slider.horizontal.3")
                    }
                    .tag(1)

                logsTab
                    .tabItem {
                        Label("Live Logs", systemImage: "terminal")
                    }
                    .tag(2)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)

            Divider()
                .padding(.top, 4)

            // Luckynote Branding Footer
            HStack(spacing: 5) {
                Text("Crafted with ❤️ by")
                    .font(.caption2)
                    .foregroundColor(.secondary)

                Button("Uros") {
                    if let url = URL(string: "https://x.com/lucky_uros") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.link)
                .font(.caption2.bold())
                .help("Follow Uros on X (@lucky_uros)")

                HStack(spacing: 3) {
                    Text("(")
                        .foregroundColor(.secondary)
                    Button("X") {
                        if let url = URL(string: "https://x.com/lucky_uros") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.link)
                    .help("Follow on X (@lucky_uros)")

                    Text("·")
                        .foregroundColor(.secondary)

                    Button("Instagram") {
                        if let url = URL(string: "https://instagram.com/uros_luckynote") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.link)
                    .help("Follow on Instagram (@uros_luckynote)")

                    Text(")")
                        .foregroundColor(.secondary)
                }
                .font(.caption2)

                Text("at")
                    .font(.caption2)
                    .foregroundColor(.secondary)

                Button("Luckynote") {
                    if let url = URL(string: "https://luckynote.io?ref=mcptunnel") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.link)
                .font(.caption2.bold())

                Text("• Notes, bookmarks & tasks.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)

                Spacer()

                Button("☕ Coffee") {
                    if let url = URL(string: "https://buymeacoffee.com/qkigmtazk") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.link)
                .font(.caption2)
                .help("Support Uros on Buy Me a Coffee")

                Button("luckynote.io ↗") {
                    if let url = URL(string: "https://luckynote.io?ref=mcptunnel") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.link)
                .font(.caption2)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(Color(NSColor.windowBackgroundColor))
        }
        .frame(minWidth: 640, minHeight: 560)
        .onAppear {
            selectedProfileKey = manager.config.activeProfileKey
            if logProfileKey.isEmpty { logProfileKey = manager.config.activeProfileKey }
            loadProfileFields(for: manager.currentProfile)
            if selectedTunnelKeys.isEmpty {
                selectedTunnelKeys = Set(
                    manager.config.profiles
                        .filter { $0.autoStart || manager.isRunning($0.profileKey) }
                        .map(\.profileKey)
                )
            }
        }
    }

    // MARK: - Tab 1: Status

    private var statusTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Main status card
            HStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(statusColor.opacity(0.15))
                        .frame(width: 56, height: 56)
                    Circle()
                        .fill(statusColor)
                        .frame(width: 24, height: 24)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(manager.state.title)
                        .font(.title2.bold())
                    Text("Selected App: \(manager.currentProfile.name)")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Text("\(manager.runningProfileKeys.count) of \(manager.config.profiles.count) tunnels running")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 6) {
                    if manager.state == .running {
                        Button(action: { manager.stop() }) {
                            Label("Stop Tunnel", systemImage: "stop.fill")
                                .foregroundColor(.red)
                        }
                        .controlSize(.large)
                    } else {
                        Button(action: { manager.start() }) {
                            Label(manager.state == .starting ? "Connecting..." : "Start Tunnel", systemImage: "play.fill")
                        }
                        .controlSize(.large)
                        .buttonStyle(.borderedProminent)
                        .disabled(manager.state == .starting)
                    }
                }
            }
            .padding()
            .background(Color(NSColor.controlBackgroundColor))
            .cornerRadius(12)

            tunnelsCard

            // Connection Info Card
            GroupBox(label: Label("Connection Info", systemImage: "network")) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Tunnel ID:")
                            .foregroundColor(.secondary)
                            .frame(width: 140, alignment: .leading)
                        Text(manager.currentProfile.tunnelId.isEmpty ? "Not configured" : manager.currentProfile.tunnelId)
                            .font(.system(.body, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    HStack {
                        Text("Local MCP URL:")
                            .foregroundColor(.secondary)
                            .frame(width: 140, alignment: .leading)
                        Text(manager.currentProfile.mcpServerUrl)
                            .font(.system(.body, design: .monospaced))
                        Spacer()
                        if let reachable = manager.isMcpReachable {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(reachable ? Color.green : Color.red)
                                    .frame(width: 8, height: 8)
                                Text(reachable ? "Online" : "Offline")
                                    .font(.caption)
                                    .foregroundColor(reachable ? .green : .red)
                            }
                        }
                        Button("Test Connection") {
                            manager.testMcpReachability()
                        }
                        .buttonStyle(.borderless)
                    }

                    if manager.canRestartOpenCodeBridge {
                        HStack(alignment: .firstTextBaseline) {
                            Button(manager.isRestartingOpenCodeBridge ? "Restarting OpenCode Bridge…" : "Restart OpenCode Bridge") {
                                manager.restartOpenCodeBridge()
                            }
                            .disabled(manager.isRestartingOpenCodeBridge)
                            .help("Restart the local OpenCode bridge login service")

                            if let message = manager.openCodeBridgeRestartMessage {
                                Text(message)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }

                    HStack {
                        Text("Health & UI Port:")
                            .foregroundColor(.secondary)
                            .frame(width: 140, alignment: .leading)
                        Text(healthPortDisplay)
                            .font(.system(.body, design: .monospaced))
                        Spacer()
                        if manager.state == .running {
                            Button("Open Web Dashboard") {
                                if let url = manager.dashboardURL {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.link)
                        }
                    }

                    if manager.state == .running {
                        HStack {
                            Text("Uptime:")
                                .foregroundColor(.secondary)
                                .frame(width: 140, alignment: .leading)
                            Text(formattedUptime)
                                .font(.system(.body, design: .monospaced))
                        }
                    }
                }
                .padding(8)
            }

            HStack {
                Button(action: {
                    WindowManager.shared.showOnboarding()
                }) {
                    Label("Run Setup Wizard...", systemImage: "wand.and.stars")
                }
                .buttonStyle(.link)

                Spacer()

                Button(action: {
                    if binaryManager.hasAppUpdate {
                        if let url = URL(string: "https://github.com/durdevic/mcptunnel/releases/latest") {
                            NSWorkspace.shared.open(url)
                        }
                    } else {
                        TunnelBinaryManager.shared.checkForAppUpdates()
                    }
                }) {
                    if let latest = binaryManager.latestAppVersion {
                        if binaryManager.hasAppUpdate {
                            Label("Update to \(latest) ↗", systemImage: "arrow.down.circle.fill")
                                .foregroundColor(.accentColor)
                        } else {
                            Label("Up to date (\(latest))", systemImage: "checkmark.circle.fill")
                                .foregroundColor(.green)
                        }
                    } else if binaryManager.isCheckingAppUpdates {
                        Label("Checking...", systemImage: "arrow.triangle.2.circlepath")
                    } else {
                        Label("Check for App Updates", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .buttonStyle(.link)
            }

            Spacer()
        }
    }

    // MARK: - Tunnels card (per-app start selection)

    private var tunnelsCard: some View {
        GroupBox(label: Label("Tunnels", systemImage: "point.3.connected.trianglepath.dotted")) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(manager.config.profiles) { profile in
                    tunnelRow(profile)
                }

                if manager.config.profiles.count > 1 {
                    Divider()

                    HStack(spacing: 8) {
                        Button(action: startSelectedTunnels) {
                            Label(
                                "Start Selected (\(selectedTunnelKeys.count))",
                                systemImage: "play.fill"
                            )
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .disabled(startableSelectedKeys.isEmpty)

                        Button(action: stopSelectedTunnels) {
                            Label("Stop Selected", systemImage: "stop.fill")
                        }
                        .controlSize(.small)
                        .disabled(
                            selectedTunnelKeys.allSatisfy { !manager.isRunning($0) }
                        )

                        Spacer()

                        Button(selectedTunnelKeys.count == manager.config.profiles.count ? "Select None" : "Select All") {
                            if selectedTunnelKeys.count == manager.config.profiles.count {
                                selectedTunnelKeys.removeAll()
                            } else {
                                selectedTunnelKeys = Set(manager.config.profiles.map(\.profileKey))
                            }
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                }
            }
            .padding(8)
        }
    }

    private func tunnelRow(_ profile: AppProfile) -> some View {
        let state = manager.state(for: profile.profileKey)
        let isRunning = manager.isRunning(profile.profileKey)
        let isSelected = profile.profileKey == manager.currentProfile.profileKey

        return HStack(spacing: 10) {
            Toggle("", isOn: selectionBinding(for: profile.profileKey))
                .labelsHidden()
                .toggleStyle(.checkbox)
                .help("Include '\(profile.name)' when starting or stopping the selection")

            Image(systemName: profile.iconName)
                .foregroundColor(.secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(profile.name)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                Text(profile.mcpServerUrl)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            Circle()
                .fill(color(for: state))
                .frame(width: 7, height: 7)

            Text(state.title)
                .font(.caption)
                .foregroundColor(color(for: state))
                .lineLimit(1)
                .frame(width: 110, alignment: .leading)

            Button(isRunning ? "Stop" : "Start") {
                if isRunning {
                    manager.stop(profileKey: profile.profileKey)
                } else {
                    manager.start(profileKey: profile.profileKey)
                }
            }
            .controlSize(.small)
            .frame(width: 56)
        }
        .contentShape(Rectangle())
        .onTapGesture { manager.selectProfile(key: profile.profileKey) }
    }

    private func selectionBinding(for key: String) -> Binding<Bool> {
        Binding(
            get: { selectedTunnelKeys.contains(key) },
            set: { included in
                if included {
                    selectedTunnelKeys.insert(key)
                } else {
                    selectedTunnelKeys.remove(key)
                }
            }
        )
    }

    private var startableSelectedKeys: [String] {
        manager.config.profiles
            .map(\.profileKey)
            .filter { selectedTunnelKeys.contains($0) && !manager.isRunning($0) }
    }

    private func startSelectedTunnels() {
        for key in startableSelectedKeys {
            manager.start(profileKey: key)
        }
    }

    private func stopSelectedTunnels() {
        for key in manager.config.profiles.map(\.profileKey)
        where selectedTunnelKeys.contains(key) && manager.isRunning(key) {
            manager.stop(profileKey: key)
        }
    }

    // MARK: - Tab 2: Profiles & Variables

    private var profilesAndVariablesTab: some View {
        HStack(spacing: 16) {
            // Left sidebar: Profiles List
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Connected Apps")
                        .font(.headline)
                    Spacer()
                    Button(action: { showingAddProfileSheet = true }) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 14))
                    }
                    .buttonStyle(.borderless)
                    .help("Add New App")
                }

                List(selection: $selectedProfileKey) {
                    ForEach(manager.config.profiles) { p in
                        HStack(spacing: 8) {
                            Image(systemName: p.iconName)
                                .foregroundColor(.accentColor)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name)
                                    .font(.system(size: 12, weight: .medium))
                                Text(manager.isRunning(p.profileKey) ? "Running" : ":\(p.healthPort)")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(manager.isRunning(p.profileKey) ? .green : .secondary)
                            }
                            Spacer()
                            Circle()
                                .fill(color(for: manager.state(for: p.profileKey)))
                                .frame(width: 6, height: 6)
                        }
                        .tag(p.profileKey)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .onChange(of: selectedProfileKey) { newKey in
                    if let prof = manager.config.profiles.first(where: { $0.profileKey == newKey }) {
                        loadProfileFields(for: prof)
                    }
                }

                if manager.config.profiles.count > 1 {
                    Button(role: .destructive, action: {
                        let deletedKey = selectedProfileKey
                        manager.deleteProfile(key: deletedKey)
                        selectedProfileKey = manager.config.activeProfileKey
                        if logProfileKey == deletedKey {
                            logProfileKey = manager.config.activeProfileKey
                        }
                        loadProfileFields(for: manager.currentProfile)
                    }) {
                        Label("Remove App", systemImage: "trash")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .padding(.top, 4)
                }
            }
            .frame(width: 180)

            Divider()

            // Right Pane: Variables Editor
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let success = saveSuccessMessage {
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                            Text(success)
                                .font(.subheadline)
                                .foregroundColor(.green)
                            Spacer()
                        }
                        .padding(8)
                        .background(Color.green.opacity(0.1))
                        .cornerRadius(8)
                    }

                    // Profile Details
                    VStack(alignment: .leading, spacing: 10) {
                        Text("App Configuration")
                            .font(.headline)

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Display Name")
                                    .font(.caption.bold())
                                TextField("e.g. Edits", text: $name)
                                    .textFieldStyle(.roundedBorder)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Profile ID")
                                    .font(.caption.bold())
                                Text(selectedProfileKey)
                                    .font(.system(.body, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                        }

                        // OpenAI Tunnel ID
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("OpenAI Tunnel ID")
                                    .font(.caption.bold())
                                Spacer()
                                Button("Paste") {
                                    if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty {
                                        tunnelId = clip
                                    }
                                }
                                .buttonStyle(.link)
                                .font(.caption2)
                            }
                            TextField("tunnel_...", text: $tunnelId)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.body, design: .monospaced))
                        }

                        // OpenAI API Key
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("OpenAI Control Plane API Key")
                                    .font(.caption.bold())
                                Spacer()
                                Button("Paste") {
                                    if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty {
                                        apiKey = clip
                                    }
                                }
                                .buttonStyle(.link)
                                .font(.caption2)

                                Button(showApiKey ? "Hide" : "Show") { showApiKey.toggle() }
                                    .buttonStyle(.link)
                                    .font(.caption2)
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

                        // Target MCP URL
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Local MCP Server URL")
                                .font(.caption.bold())
                            TextField("http://127.0.0.1:19501/mcp", text: $mcpServerUrl)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.body, design: .monospaced))
                        }

                        // Target MCP Token
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Target MCP Bearer Token")
                                    .font(.caption.bold())
                                Spacer()
                                Button("Paste") {
                                    if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty {
                                        mcpBearerToken = clip
                                    }
                                }
                                .buttonStyle(.link)
                                .font(.caption2)

                                Button(showToken ? "Hide" : "Show") { showToken.toggle() }
                                    .buttonStyle(.link)
                                    .font(.caption2)
                            }
                            if showToken {
                                TextField("Bearer token...", text: $mcpBearerToken)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(.body, design: .monospaced))
                            } else {
                                SecureField("Bearer token...", text: $mcpBearerToken)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(.body, design: .monospaced))
                            }

                            if selectedProfileKey == "metapilot" || name.localizedCaseInsensitiveContains("edits") {
                                Text("Edits frequently resets this token on restart or updates. Copy from Edits Settings (⌘,) → Automation.")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Health Port")
                                    .font(.caption.bold())
                                TextField("auto", text: $healthPort)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 90)
                                Text("Blank = automatic")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("SF Symbol Icon")
                                    .font(.caption.bold())
                                TextField("film", text: $iconName)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 120)
                            }
                        }

                        Toggle("Start this tunnel when MCP Tunnel launches", isOn: $autoStart)
                            .font(.caption)
                    }
                    .padding()
                    .background(Color(NSColor.controlBackgroundColor))
                    .cornerRadius(10)

                    if editingBridgeProfile {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Workspace Folders")
                                .font(.headline)
                            Text("Folders ChatGPT may read, edit, and run commands in through the OpenCode bridge. Changes apply live. The bridge's default workspace from .env is always allowed.")
                                .font(.caption)
                                .foregroundColor(.secondary)

                            if bridgeFolders.isEmpty {
                                Text("Using the bridge default from .env")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            } else {
                                ForEach(bridgeFolders, id: \.self) { folder in
                                    HStack(spacing: 8) {
                                        Image(systemName: "folder.fill")
                                            .foregroundColor(.accentColor)
                                        Text(folder)
                                            .font(.system(size: 11, design: .monospaced))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer()
                                        Button {
                                            updateBridgeFolders(bridgeFolders.filter { $0 != folder })
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .foregroundColor(.secondary)
                                        }
                                        .buttonStyle(.borderless)
                                    }
                                }
                            }

                            Button {
                                chooseBridgeFolders()
                            } label: {
                                Label("Add Folder…", systemImage: "folder.badge.plus")
                            }
                            .buttonStyle(.link)
                        }
                        .padding()
                        .background(Color(NSColor.controlBackgroundColor))
                        .cornerRadius(10)
                    }

                    // General & Background Behavior Card
                    VStack(alignment: .leading, spacing: 10) {
                        Text("General & Background Behavior")
                            .font(.headline)

                        Toggle("Show Menu Bar Icon", isOn: $showMenuBarIcon)
                            .onChange(of: showMenuBarIcon) { newVal in
                                var c = manager.config
                                c.showMenuBarIcon = newVal
                                manager.updateConfig(c)
                            }

                        if !showMenuBarIcon {
                            HStack(spacing: 6) {
                                Image(systemName: "info.circle")
                                    .foregroundColor(.orange)
                                Text("Menu bar icon is hidden. The app runs silently in the background. Open MCP Tunnel from Spotlight (⌘+Space) or Applications to access this window.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            .padding(8)
                            .background(Color.orange.opacity(0.1))
                            .cornerRadius(6)
                        }

                        Toggle("Auto-start tunnel when MCP Tunnel launches", isOn: $autoStartOnLaunch)
                    }
                    .padding()
                    .background(Color(NSColor.controlBackgroundColor))
                    .cornerRadius(10)

                    HStack {
                        Button("Make Active App") {
                            manager.selectProfile(key: selectedProfileKey)
                            if manager.config.activeProfileKey == selectedProfileKey {
                                saveSuccessMessage = "'\(name)' is now the active tunnel app."
                            }
                        }
                        .disabled(selectedProfileKey == manager.config.activeProfileKey)

                        Spacer()

                        Button("Save & Apply") {
                            saveCurrentProfile()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .sheet(isPresented: $showingAddProfileSheet) {
            addProfileSheet
        }
    }

    private var addProfileSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add New App Connection")
                .font(.headline)

            VStack(alignment: .leading, spacing: 8) {
                if let message = formError ?? manager.configurationError {
                    Text(message).foregroundColor(.red)
                }

                TextField("App Name (e.g. Blender, SQLite)", text: $newName)
                    .textFieldStyle(.roundedBorder)

                TextField("Profile Key (e.g. blender)", text: $newKey)
                    .textFieldStyle(.roundedBorder)

                TextField("Local MCP URL (e.g. http://127.0.0.1:9000/mcp)", text: $newUrl)
                    .textFieldStyle(.roundedBorder)

                TextField("Local Health Port (blank = automatic)", text: $newPort)
                    .textFieldStyle(.roundedBorder)

                TextField("SF Symbol (e.g. cube, server.rack, film)", text: $newIcon)
                    .textFieldStyle(.roundedBorder)
            }

            HStack {
                Button("Cancel") {
                    formError = nil
                    showingAddProfileSheet = false
                }
                Spacer()
                Button("Add App") {
                    guard let port = parseHealthPort(newPort) else {
                        formError = "Enter a valid health port, or leave it blank for automatic."
                        return
                    }
                    formError = nil
                    let newProf = AppProfile(
                        name: newName.isEmpty ? "New App" : newName,
                        profileKey: newKey.isEmpty ? "app_\(UUID().uuidString.lowercased())" : newKey,
                        tunnelId: "",
                        apiKey: "",
                        mcpServerUrl: newUrl,
                        mcpBearerToken: "",
                        healthPort: port,
                        iconName: newIcon.isEmpty ? "app.badge.fill" : newIcon,
                        autoStart: true
                    )
                    guard manager.addProfile(newProf) else { return }
                    selectedProfileKey = newProf.profileKey
                    loadProfileFields(for: newProf)
                    showingAddProfileSheet = false
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    // MARK: - Tab 3: Live Logs

    private var logsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Profile", selection: $logProfileKey) {
                    ForEach(manager.config.profiles) { p in
                        Text(p.name).tag(p.profileKey)
                    }
                }
                .labelsHidden()
                .frame(width: 150)

                TextField("Filter logs...", text: $logFilter)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)

                Toggle("Auto-scroll", isOn: $autoScrollLogs)
                    .font(.caption)

                Spacer()

                Button("Copy All") {
                    let fullText = manager.logs(for: logProfileKey).joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(fullText, forType: .string)
                }

                Button("Clear") {
                    manager.clearLogs(profileKey: logProfileKey)
                }
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(filteredLogs.indices, id: \.self) { idx in
                            Text(filteredLogs[idx])
                                .font(.system(size: 11, weight: .regular, design: .monospaced))
                                .foregroundColor(colorForLog(filteredLogs[idx]))
                                .textSelection(.enabled)
                                .id(idx)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Color.black.opacity(0.9))
                .cornerRadius(8)
                .onChange(of: manager.logs(for: logProfileKey).count) { _ in
                    if autoScrollLogs && !filteredLogs.isEmpty {
                        proxy.scrollTo(filteredLogs.count - 1, anchor: .bottom)
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private var statusColor: Color {
        switch manager.state {
        case .running: return .green
        case .starting: return .yellow
        case .stopped, .error: return .red
        }
    }

    private var formattedUptime: String {
        let sec = manager.uptimeSeconds
        let m = (sec % 3600) / 60
        let s = sec % 60
        let h = sec / 3600
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    private var healthPortDisplay: String {
        if let port = manager.dashboardURL?.port {
            return "http://127.0.0.1:\(port)"
        }
        if manager.currentProfile.healthPort == 0 {
            return "Auto (free port at start)"
        }
        return "http://127.0.0.1:\(manager.currentProfile.healthPort)"
    }

    private func parseHealthPort(_ value: String) -> Int? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.isEmpty || trimmed == "auto" { return 0 }
        guard let port = Int(trimmed), (0...65535).contains(port) else { return nil }
        return port
    }

    private var filteredLogs: [String] {
        let lines = manager.logs(for: logProfileKey)
        if logFilter.isEmpty {
            return lines
        }
        return lines.filter { $0.localizedCaseInsensitiveContains(logFilter) }
    }

    private func color(for state: TunnelState) -> Color {
        switch state {
        case .running: return .green
        case .starting: return .yellow
        case .stopped, .error: return .red
        }
    }

    private var editingBridgeProfile: Bool {
        if selectedProfileKey == "opencode" { return true }
        guard let parts = URLComponents(string: mcpServerUrl),
              let host = parts.host?.lowercased() else { return false }
        let loopback = ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host)
        return loopback && parts.port == 19503
    }

    private func chooseBridgeFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.prompt = "Allow Folder"
        guard panel.runModal() == .OK else { return }
        let paths = panel.urls.map { $0.resolvingSymlinksInPath().path }
        updateBridgeFolders(bridgeFolders + paths)
    }

    private func updateBridgeFolders(_ folders: [String]) {
        var seen = Set<String>()
        let clean = folders
            .filter { FileManager.default.fileExists(atPath: $0) }
            .filter { seen.insert($0).inserted }
            .sorted()

        do {
            try BridgeConfiguration.write(allowedDirectories: clean)
        } catch {
            formError = "Could not write bridge configuration: \(error.localizedDescription)"
            return
        }

        var updated = manager.config
        updated.bridgeAllowedDirectories = clean
        guard manager.updateConfig(updated) else { return }
        bridgeFolders = clean
        saveSuccessMessage = "Workspace folders updated."
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            saveSuccessMessage = nil
        }
    }

    private func colorForLog(_ line: String) -> Color {
        if line.contains("[ERROR]") || line.contains("error") {
            return .red
        }
        if line.contains("[TunnelBar]") {
            return .cyan
        }
        return .white
    }

    private func loadProfileFields(for profile: AppProfile) {
        name = profile.name
        tunnelId = profile.tunnelId
        apiKey = profile.apiKey
        mcpServerUrl = profile.mcpServerUrl
        mcpBearerToken = profile.mcpBearerToken
        healthPort = profile.healthPort == 0 ? "" : String(profile.healthPort)
        iconName = profile.iconName
        autoStart = profile.autoStart
        bridgeFolders = manager.config.bridgeAllowedDirectories.isEmpty
            ? BridgeConfiguration.read()
            : manager.config.bridgeAllowedDirectories
        showMenuBarIcon = manager.config.showMenuBarIcon
        autoStartOnLaunch = manager.config.autoStartOnLaunch
    }

    private func saveCurrentProfile() {
        guard let port = parseHealthPort(healthPort) else {
            formError = "Enter a valid health port, or leave it blank for automatic."
            return
        }
        formError = nil
        let updatedProfile = AppProfile(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            profileKey: selectedProfileKey,
            tunnelId: tunnelId.trimmingCharacters(in: .whitespacesAndNewlines),
            apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
            mcpServerUrl: mcpServerUrl.trimmingCharacters(in: .whitespacesAndNewlines),
            mcpBearerToken: mcpBearerToken.trimmingCharacters(in: .whitespacesAndNewlines),
            healthPort: port,
            iconName: iconName.trimmingCharacters(in: .whitespacesAndNewlines),
            autoStart: autoStart
        )

        guard updatedProfile.endpoint != nil else {
            formError = "Enter a loopback HTTP or HTTPS MCP URL."
            return
        }
        var newConfig = manager.config
        guard let index = newConfig.profiles.firstIndex(where: { $0.profileKey == selectedProfileKey }) else { return }
        newConfig.profiles[index] = updatedProfile
        newConfig.showMenuBarIcon = showMenuBarIcon
        newConfig.autoStartOnLaunch = autoStartOnLaunch
        guard manager.updateConfig(newConfig) else { return }

        saveSuccessMessage = "Saved profile '\(updatedProfile.name)'!"
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            saveSuccessMessage = nil
        }

    }
}
