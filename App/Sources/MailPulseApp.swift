import SwiftUI
import AppKit
import MailPulseCore

@main
struct MailPulseApp: App {
    @StateObject private var viewModel = AppViewModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup("MailPulse 邮脉", id: "main") {
            MainContentView(viewModel: viewModel)
                .frame(minWidth: 960, minHeight: 640)
                .onOpenURL { url in
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                    viewModel.handleDeepLink(url)
                }
        }
        .defaultSize(width: 1120, height: 740)
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(after: .newItem) {
                Button("立即整理今日邮件") {
                    Task { await viewModel.syncNow() }
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("载入示例邮件演示") {
                    Task { await viewModel.loadDemoData() }
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra("MailPulse", systemImage: "envelope.badge.clock") {
            MenuBarView(viewModel: viewModel) {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }
        }
        .menuBarExtraStyle(.window)
    }
}
