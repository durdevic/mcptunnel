import AppKit
import SwiftUI

@main
class AppDelegate: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ProcessInfo.processInfo.disableAutomaticTermination("MCP Tunnel Background Service")

        // Setup standard application main menu (Edit -> Cut/Copy/Paste/Select All)
        setupMainMenu()

        // Initialize native AppKit status bar item
        StatusItemManager.shared.setup()

        // Automatically check for app updates on launch
        TunnelBinaryManager.shared.checkForAppUpdates()

        let config = TunnelProcessManager.shared.config
        if config.hasCompletedOnboarding && config.autoStartOnLaunch {
            TunnelProcessManager.shared.startAutoStartProfiles()
        }

        // Always show the appropriate window on launch so the user sees the app opened immediately
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            if !config.hasCompletedOnboarding && config.activeProfile.tunnelId.isEmpty {
                WindowManager.shared.showOnboarding()
            } else {
                WindowManager.shared.showSettings(tab: 0)
            }
        }
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // 1. Application Menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu
        appMenu.addItem(withTitle: "About MCP Tunnel", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Quit MCP Tunnel", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // 2. Edit Menu (Crucial for ⌘C, ⌘V, ⌘X, ⌘A, ⌘Z in TextFields and SecureFields)
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenuItem.submenu = editMenu
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        // 3. Window Menu
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenuItem.submenu = windowMenu
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")

        NSApp.mainMenu = mainMenu
    }

    func applicationWillTerminate(_ notification: Notification) {
        TunnelProcessManager.shared.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let config = TunnelProcessManager.shared.config
        if !config.hasCompletedOnboarding && config.activeProfile.tunnelId.isEmpty {
            WindowManager.shared.showOnboarding()
        } else {
            WindowManager.shared.showSettings(tab: 0)
        }
        return true
    }
}
