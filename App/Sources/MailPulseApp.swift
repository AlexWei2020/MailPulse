import SwiftUI
import AppKit
import MailPulseCore

@MainActor
final class MailPulseAppDelegate: NSObject, NSApplicationDelegate {
    weak var viewModel: AppViewModel?
    private var windowCloseObserver: NSObjectProtocol?

    func attach(viewModel: AppViewModel) {
        self.viewModel = viewModel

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

    private func handleWindowWillClose(_ window: NSWindow) {
        guard let viewModel else { return }
        guard Self.isMainAppWindow(window) else { return }
        guard viewModel.keepRunningInMenuBar, !viewModel.allowForceQuit else { return }

        // Check if another main window remains open; if not, switch to accessory (Menu Bar) mode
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
            // Intercept Cmd+Q when keepRunningInMenuBar is enabled: hide main windows to Menu Bar
            for window in sender.windows where Self.isMainAppWindow(window) {
                window.close()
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
        if className.contains("MenuBarExtra") || className.contains("StatusBar") {
            return false
        }
        return window.canBecomeMain
    }
}

@main
struct MailPulseApp: App {
    @NSApplicationDelegateAdaptor(MailPulseAppDelegate.self) private var appDelegate
    @StateObject private var viewModel = AppViewModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup("MailPulse", id: "main") {
            MainContentView(viewModel: viewModel)
                .frame(minWidth: 960, minHeight: 640)
                .onAppear {
                    wireDelegateAndWindowOpener()
                }
                .onOpenURL { url in
                    activateAndShowMainWindow()
                    viewModel.handleDeepLink(url)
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

        MenuBarExtra("MailPulse", systemImage: "envelope.badge", isInserted: $viewModel.keepRunningInMenuBar) {
            MenuBarView(viewModel: viewModel) {
                activateAndShowMainWindow()
            }
            .onAppear {
                wireDelegateAndWindowOpener()
            }
        }
        .menuBarExtraStyle(.window)
    }

    private func wireDelegateAndWindowOpener() {
        appDelegate.attach(viewModel: viewModel)
        viewModel.openMainWindowHandler = { [openWindow] in
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            if let existing = NSApp.windows.first(where: { MailPulseAppDelegate.isMainAppWindow($0) }) {
                existing.makeKeyAndOrderFront(nil)
            } else {
                openWindow(id: "main")
            }
        }
    }

    private func activateAndShowMainWindow() {
        wireDelegateAndWindowOpener()
        viewModel.requestOpenMainWindow()
    }
}
