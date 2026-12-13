import SwiftUI

public struct MenuBarView: View {
    @ObservedObject var manager = TunnelProcessManager.shared
    @ObservedObject var binaryManager = TunnelBinaryManager.shared
    var openSettings: () -> Void
    var openLogs: () -> Void

    public var body: some View {
        VStack(spacing: 12) {
            // Update hint banner if new version is available
            if binaryManager.hasAppUpdate, let latest = binaryManager.latestAppVersion {
                Button(action: {
                    if let url = URL(string: "https://github.com/durdevic/mcptunnel/releases/latest") {
                        NSWorkspace.shared.open(url)
                    }
                }) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle.fill")
                        Text("Update available: \(latest)")
                            .font(.system(size: 11, weight: .semibold))
                        Spacer()
                        Text("Download ↗")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.accentColor.opacity(0.15))
                    .foregroundColor(.accentColor)
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)
            }

            // Top Bar: App Title + Status Pill + Window buttons
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.shield.fill")
                        .foregroundColor(.accentColor)
                        .font(.system(size: 14, weight: .bold))
                    Text("MCP Tunnel")
                        .font(.system(size: 13, weight: .semibold))
                }

                Spacer()

                // Status Badge Pill
                statusPill

                // Settings icon button
                Button(action: openSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Settings & Variables")

                // Hide to background button
                Button(action: {
                    var c = manager.config
                    c.showMenuBarIcon = false
                    manager.updateConfig(c)
                }) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Hide Menu Bar Icon (Runs in background; open from Spotlight to restore)")

                // Quit button
                Button(action: { NSApplication.shared.terminate(nil) }) {
                    Image(systemName: "power")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Quit MCP Tunnel")
            }

            // Profile / App Selector Switcher
            if manager.config.profiles.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(manager.config.profiles) { p in
                            profileChip(for: p)
                        }
                    }
                }

                HStack(spacing: 10) {
                    Text("\(manager.runningProfileKeys.count) of \(manager.config.profiles.count) connected")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("Stop All") { manager.stopAll() }
                        .buttonStyle(.link)
                        .font(.system(size: 10))
                        .disabled(manager.runningProfileKeys.isEmpty)
                }
            }

            // Target Service Info Card
            VStack(spacing: 8) {
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: manager.currentProfile.iconName)
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                        Text(manager.currentProfile.name)
                            .font(.system(size: 12, weight: .medium))
                    }
                    Spacer()
                    if let reachable = manager.isMcpReachable {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(reachable ? Color.green : Color.red)
                                .frame(width: 6, height: 6)
                            Text(reachable ? "Online" : "Offline")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(reachable ? .green : .red)
                        }
                    } else {
                        Text("Checking...")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }

                Divider()
                    .opacity(0.6)

                HStack {
                    Text("Port: \(manager.dashboardURL?.port.map(String.init) ?? (manager.currentProfile.healthPort == 0 ? "auto" : String(manager.currentProfile.healthPort)))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.secondary)
                    Spacer()
                    if manager.state == .running {
                        HStack(spacing: 4) {
                            Image(systemName: "clock")
                                .font(.system(size: 10))
                            Text(formattedUptime)
                                .font(.system(size: 10, design: .monospaced))
                        }
                        .foregroundColor(.secondary)
                    }
                }
            }
            .padding(10)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.8))
            .cornerRadius(8)

            // Primary Action Button (Start / Stop)
            if manager.state == .running {
                HStack(spacing: 8) {
                    Button(action: { manager.stop() }) {
                        HStack(spacing: 6) {
                            Image(systemName: "stop.fill")
                            Text("Stop Tunnel")
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)

                    Button(action: { manager.restart() }) {
                        Image(systemName: "arrow.clockwise")
                            .padding(.vertical, 6)
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(.bordered)
                    .help("Restart Tunnel")
                }
            } else {
                Button(action: { manager.start() }) {
                    HStack(spacing: 6) {
                        if manager.state == .starting {
                            ProgressView()
                                .scaleEffect(0.6)
                            Text("Connecting...")
                        } else {
                            Image(systemName: "play.fill")
                            Text("Start Tunnel")
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .disabled(manager.state == .starting)
            }

            // Bottom Quick Links
            HStack {
                Button(action: openDashboard) {
                    HStack(spacing: 4) {
                        Image(systemName: "safari")
                            .font(.system(size: 10))
                        Text("Dashboard")
                            .font(.system(size: 11))
                    }
                }
                .buttonStyle(.link)
                .disabled(manager.state != .running)

                Spacer()

                Button(action: openLogs) {
                    HStack(spacing: 4) {
                        Image(systemName: "terminal")
                            .font(.system(size: 10))
                        Text("Live Logs")
                            .font(.system(size: 11))
                    }
                }
                .buttonStyle(.link)

                Spacer()

                Button(action: openSettings) {
                    HStack(spacing: 4) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 10))
                        Text("Config")
                            .font(.system(size: 11))
                    }
                }
                .buttonStyle(.link)
            }
            .padding(.top, 2)
        }
        .padding(14)
        .frame(width: 300)
    }

    @ViewBuilder
    private func profileChip(for profile: AppProfile) -> some View {
        let isSelected = profile.profileKey == manager.currentProfile.profileKey
        let isRunning = manager.isRunning(profile.profileKey)
        HStack(spacing: 4) {
            Button(action: {
                manager.selectProfile(key: profile.profileKey)
            }) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(color(for: manager.state(for: profile.profileKey)))
                        .frame(width: 5, height: 5)
                    Image(systemName: profile.iconName)
                        .font(.system(size: 10))
                    Text(profile.name)
                        .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Select \(profile.name)")

            Button(action: {
                if isRunning {
                    manager.stop(profileKey: profile.profileKey)
                } else {
                    manager.start(profileKey: profile.profileKey)
                }
            }) {
                Image(systemName: isRunning ? "stop.fill" : "play.fill")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(isRunning ? .red : .green)
                    .frame(width: 12, height: 12)
            }
            .buttonStyle(.plain)
            .help(isRunning ? "Stop \(profile.name)" : "Start \(profile.name)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(isSelected ? Color.accentColor.opacity(0.2) : Color(NSColor.controlBackgroundColor))
        .foregroundColor(isSelected ? .accentColor : .primary)
        .cornerRadius(6)
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 1)
        )
    }

    private var statusPill: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(statusColor)
                .frame(width: 7, height: 7)
            Text(manager.state.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(statusColor)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(statusColor.opacity(0.12))
        .cornerRadius(12)
    }

    private var statusColor: Color {
        color(for: manager.state)
    }

    private func color(for state: TunnelState) -> Color {
        switch state {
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

    private func openDashboard() {
        if let url = manager.dashboardURL {
            NSWorkspace.shared.open(url)
        }
    }
}
