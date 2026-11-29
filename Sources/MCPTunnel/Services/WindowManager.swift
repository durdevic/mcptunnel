import SwiftUI
import AppKit

public class WindowManager {
    public static let shared = WindowManager()

    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?

    private class WindowCloseHandler: NSObject, NSWindowDelegate {
        static let shared = WindowCloseHandler()

        func windowWillClose(_ notification: Notification) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                let hasVisible = NSApp.windows.contains { $0.isVisible && $0.canBecomeMain }
                if !hasVisible && TunnelProcessManager.shared.config.showMenuBarIcon {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
    }

    public func showSettings(tab: Int = 0) {
        NSApp.setActivationPolicy(.regular)
        if let window = settingsWindow {
            window.contentView = NSHostingView(rootView: SettingsView(initialTab: tab))
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 520),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.center()
        window.title = "MCP Tunnel - Configuration & Controls"
        window.contentView = NSHostingView(rootView: SettingsView(initialTab: tab))
        window.isReleasedWhenClosed = false
        window.delegate = WindowCloseHandler.shared

        self.settingsWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func showOnboarding() {
        NSApp.setActivationPolicy(.regular)
        if let window = onboardingWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 530),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.center()
        window.title = "MCP Tunnel - Setup Wizard"
        window.contentView = NSHostingView(rootView: OnboardingView(onComplete: { [weak window] in
            window?.close()
        }))
        window.isReleasedWhenClosed = false
        window.delegate = WindowCloseHandler.shared

        self.onboardingWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func showLogs() {
        showSettings(tab: 2)
    }
}
