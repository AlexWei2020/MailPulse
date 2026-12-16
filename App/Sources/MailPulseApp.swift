import SwiftUI
import AppKit
import MailPulseCore

@MainActor
final class MailPulseAppDelegate: NSObject, NSApplicationDelegate {
    weak var viewModel: AppViewModel?
    private var windowCloseObserver: NSObjectProtocol?
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?

    func attach(viewModel: AppViewModel) {
        if self.viewModel !== viewModel {
            self.viewModel = viewModel
            setupStatusItemIfNeeded(viewModel: viewModel)
        }

        statusItem?.isVisible = viewModel.keepRunningInMenuBar

        viewModel.onKeepRunningInMenuBarChanged = { [weak self] enabled in
            self?.statusItem?.isVisible = enabled
            if !enabled {
                self?.popover?.performClose(nil)
            }
        }

        if windowCloseObserver == nil {
            windowCloseObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                guard let window = notification.object as? NSWindow else { return }
                Task { @MainActor [weak self] in
                    self?.handleWindowWillClose(window)
                }
            }
        }
    }

    private func setupStatusItemIfNeeded(viewModel: AppViewModel) {
        guard statusItem == nil else { return }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "envelope.badge", accessibilityDescription: "MailPulse")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "MailPulse"
            button.target = self
            button.action = #selector(togglePopover(_:))
        }
        item.isVisible = viewModel.keepRunningInMenuBar
        self.statusItem = item

        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.contentViewController = NSHostingController(
            rootView: MenuBarView(viewModel: viewModel) { [weak self] in
                self?.popover?.performClose(nil)
            }
        )
        self.popover = pop
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let pop = popover, let button = statusItem?.button else { return }
        if pop.isShown {
            pop.performClose(sender)
        } else {
            pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            pop.contentViewController?.view.window?.makeKey()
        }
    }

    private func handleWindowWillClose(_ window: NSWindow) {
        guard let viewModel else { return }
        guard Self.isMainAppWindow(window) else { return }
        window.isReleasedWhenClosed = false
        guard viewModel.keepRunningInMenuBar, !viewModel.allowForceQuit else { return }

        let otherVisibleMainWindows = NSApp.windows.contains { candidate in
            candidate !== window && candidate.isVisible && Self.isMainAppWindow(candidate)
        }
        if !otherVisibleMainWindows {
            DispatchQueue.main.async {
                if viewModel.keepRunningInMenuBar && !viewModel.allowForceQuit {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        MainActor.assumeIsolated {
            guard let viewModel else { return true }
            return !viewModel.keepRunningInMenuBar
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard let viewModel else { return .terminateNow }
            if !viewModel.keepRunningInMenuBar || viewModel.allowForceQuit {
                return .terminateNow
            }
            for window in sender.windows where Self.isMainAppWindow(window) {
                window.isReleasedWhenClosed = false
                window.orderOut(nil)
            }
            NSApp.setActivationPolicy(.accessory)
            return .terminateCancel
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            if !flag {
                viewModel?.requestOpenMainWindow()
            }
            return true
        }
    }

    static func isMainAppWindow(_ window: NSWindow) -> Bool {
        if window.level != .normal { return false }
        if window is NSPanel { return false }
        let className = NSStringFromClass(type(of: window))
        if className.contains("StatusBar") || className.contains("Popover") {
            return false
        }
        return window.canBecomeMain
    }
}

@main
struct MailPulseApp: App {
    @NSApplicationDelegateAdaptor(MailPulseAppDelegate.self) private var appDelegate
    @StateObject private var viewModel = AppViewModel()

    var body: some Scene {
        WindowGroup("MailPulse", id: "main") {
            MainContentView(viewModel: viewModel)
                .frame(minWidth: 960, minHeight: 640)
                .task {
                    appDelegate.attach(viewModel: viewModel)
                }
        }
        .defaultSize(width: 1120, height: 740)
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(after: .newItem) {
                Button("同步邮件") {
                    Task { await viewModel.syncNow() }
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("重新整理") {
                    Task { await viewModel.reprocessDigest() }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
    }
}
