import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct SwitchUpdaterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var viewModel = AppViewModel()

    var body: some Scene {
        WindowGroup("Switch 助手") {
            ContentView(viewModel: viewModel)
                .frame(minWidth: 920, minHeight: 640)
        }
        .windowStyle(.automatic)
        .defaultSize(width: 1040, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                Button("刷新当前视图") {
                    Task {
                        if viewModel.selectedTab == .mtp {
                            await viewModel.refreshMtpDirectory()
                        } else {
                            await viewModel.refreshVolumes()
                        }
                    }
                }
                .keyboardShortcut("r", modifiers: .command)
            }
            CommandGroup(after: .pasteboard) {
                if viewModel.selectedTab == .mtp && viewModel.mtpDevice != nil {
                    Button("全选 MTP 文件") {
                        viewModel.selectAllMtpEntries()
                    }
                    .keyboardShortcut("a", modifiers: .command)

                    Button("新建 MTP 文件夹") {
                        viewModel.showNewMtpFolderSheet = true
                    }
                    .keyboardShortcut("n", modifiers: [.command, .shift])

                    Button("删除选中 MTP 项目") {
                        viewModel.requestDeleteSelectedMtpEntries()
                    }
                    .keyboardShortcut(.delete, modifiers: [])
                    .disabled(viewModel.selectedMtpEntryIDs.isEmpty || viewModel.isMtpTransferring)
                }
            }
        }
    }
}
