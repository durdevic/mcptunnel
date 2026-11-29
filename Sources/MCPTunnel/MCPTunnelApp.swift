import SwiftUI
import AppKit

class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let config = TunnelProcessManager.shared.config
        if config.hasCompletedOnboarding && config.autoStartOnLaunch {
            TunnelProcessManager.shared.start()
        }

        // Always show the appropriate window on launch so the user sees the app opened immediately
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            if !config.hasCompletedOnboarding {
                WindowManager.shared.showOnboarding()
            } else {
                WindowManager.shared.showSettings(tab: 0)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        TunnelProcessManager.shared.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let config = TunnelProcessManager.shared.config
        if !config.hasCompletedOnboarding {
            WindowManager.shared.showOnboarding()
        } else {
            WindowManager.shared.showSettings(tab: 0)
        }
        return true
    }
}

@main
struct MCPTunnelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @ObservedObject var manager = TunnelProcessManager.shared

    var body: some Scene {
        MenuBarExtra(isInserted: Binding(
            get: { manager.config.showMenuBarIcon },
            set: { newValue in
                guard newValue != manager.config.showMenuBarIcon else { return }
                var c = manager.config
                c.showMenuBarIcon = newValue
                manager.updateConfig(c)
            }
        )) {
            MenuBarView(
                openSettings: {
                    WindowManager.shared.showSettings(tab: 1)
                },
                openLogs: {
                    WindowManager.shared.showLogs()
                }
            )
        } label: {
            Image(systemName: menuBarIcon)
        }
        .menuBarExtraStyle(.window)
    }

    private var menuBarIcon: String {
        switch manager.state {
        case .running:
            return "bolt.shield.fill"
        case .starting:
            return "bolt.fill"
        case .stopped:
            return "bolt.slash"
        case .error:
            return "exclamationmark.triangle.fill"
        }
    }
}
