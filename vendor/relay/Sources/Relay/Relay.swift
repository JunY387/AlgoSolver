import SwiftUI

/// Quitting waits when the meeting could not be saved, because the words exist nowhere else.
final class Quitting: NSObject, NSApplicationDelegate {
    @MainActor weak var workspace: Workspace?
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        guard let workspace else { return .terminateNow }
        workspace.stop()
        guard !workspace.archive() else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "这场没能存档"
        alert.informativeText = "退出后，这场的文字会丢失。\n" + workspace.archiveIssue
        alert.addButton(withTitle:"先不退出")
        alert.addButton(withTitle:"仍然退出")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }
}

@main struct RelayApp: App {
    @NSApplicationDelegateAdaptor(Quitting.self) var quitting
    @StateObject var workspace = Workspace()
    var body: some Scene {
        Window("Relay",id:"main") {
            Root(w:workspace)
                .onAppear {
                    quitting.workspace = workspace
                    workspace.restoreConnection()
                    workspace.installHotKey()
                    workspace.phone.resume(workspace)
                    if CommandLine.arguments.contains("--preview-prompt") && !workspace.floating {
                        workspace.togglePanel()
                    }
                }
                .onDisappear { workspace.stop(); workspace.cancelAll() }
                .task {
                    // A call may start long after the browser or native app was launched.
                    while !Task.isCancelled {
                        if !workspace.busy && !workspace.consent &&
                            (workspace.floating || (NSApp.isActive && workspace.page == .room)) {
                            workspace.refreshApps()
                        }
                        do { try await Task.sleep(for:.seconds(2)) } catch { return }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)) { _ in workspace.stop() }
        }
        .defaultSize(width:1120,height:790)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
    }
}
