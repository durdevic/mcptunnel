import AppKit
import SwiftUI
import Combine

public class StatusItemManager: NSObject {
    public static let shared = StatusItemManager()

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var cancellables = Set<AnyCancellable>()

    public func setup() {
        guard statusItem == nil else { return }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: currentIconName, accessibilityDescription: "MCP Tunnel")
            button.target = self
            button.action = #selector(handleButtonAction(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        self.statusItem = item

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(
            rootView: MenuBarView(
                openSettings: { [weak self] in
                    self?.closePopover()
                    WindowManager.shared.showSettings(tab: 1)
                },
                openLogs: { [weak self] in
                    self?.closePopover()
                    WindowManager.shared.showLogs()
                }
            )
        )
        self.popover = popover

        // Observe manager state for icon updates
        TunnelProcessManager.shared.activeStatePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateIcon()
            }
            .store(in: &cancellables)

        // Observe config for showMenuBarIcon
        TunnelProcessManager.shared.$config
            .map { $0.showMenuBarIcon }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] showIcon in
                self?.statusItem?.isVisible = showIcon
                if !showIcon {
                    self?.closePopover()
                }
            }
            .store(in: &cancellables)

        statusItem?.isVisible = TunnelProcessManager.shared.config.showMenuBarIcon
    }

    private var currentIconName: String {
        switch TunnelProcessManager.shared.state {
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

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        button.image = NSImage(systemSymbolName: currentIconName, accessibilityDescription: "MCP Tunnel")
    }

    @objc private func handleButtonAction(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover(sender)
            return
        }

        if event.type == .rightMouseUp {
            showContextMenu(sender)
        } else {
            togglePopover(sender)
        }
    }

    public func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem?.button, let popover = popover else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.contentViewController?.view.needsLayout = true
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    public func closePopover() {
        popover?.performClose(nil)
    }

    private func showContextMenu(_ sender: NSStatusBarButton) {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "MCP Tunnel", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Settings...", action: #selector(menuOpenSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "Logs...", action: #selector(menuOpenLogs), keyEquivalent: "l"))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit MCP Tunnel", action: #selector(menuQuit), keyEquivalent: "q"))
        for item in menu.items {
            item.target = self
        }
        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.statusItem?.menu = nil
        }
    }

    @objc private func menuOpenSettings() {
        WindowManager.shared.showSettings(tab: 0)
    }

    @objc private func menuOpenLogs() {
        WindowManager.shared.showLogs()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}
