import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: RecordingController!
    private var panel: ControlPanel!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.makeMenu()

        let frameWindow = CaptureFrameWindow()
        controller = RecordingController(frameWindow: frameWindow)
        panel = ControlPanel(controller: controller)
        frameWindow.onChange = { [weak panel] in panel?.reposition() }
        frameWindow.orderFrontRegardless()
        panel.orderFrontRegardless()

        #if DEBUG
        runAutoRecordIfRequested()
        #endif
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        controller.refreshPermission()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard controller.phase != .idle else { return .terminateNow }
        Task {
            if let failure = await controller.finishBeforeQuit() {
                let alert = NSAlert()
                alert.messageText = "録画の保存に失敗しました"
                alert.informativeText = failure
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private static func makeMenu() -> NSMenu {
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Tatedoriを終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let item = NSMenuItem()
        item.submenu = appMenu
        let menu = NSMenu()
        menu.addItem(item)
        return menu
    }

    #if DEBUG
    /// 動作確認用。`-autoRecordSeconds 5 -autoRecordCount 3`を付けて起動すると、録画を繰り返して終了する。
    private func runAutoRecordIfRequested() {
        let seconds = UserDefaults.standard.double(forKey: "autoRecordSeconds")
        guard seconds > 0, controller.hasPermission else { return }
        Task {
            for _ in 0..<max(1, UserDefaults.standard.integer(forKey: "autoRecordCount")) {
                controller.toggle()
                while controller.phase == .starting { try? await Task.sleep(for: .milliseconds(20)) }
                try? await Task.sleep(for: .seconds(seconds))
                controller.toggle()
                while controller.phase != .idle { try? await Task.sleep(for: .milliseconds(20)) }
                NSLog("autoRecord: %@ %@", controller.savedURL?.path ?? "-", controller.message ?? "")
                try? await Task.sleep(for: .seconds(1))
            }
            NSApp.terminate(nil)
        }
    }
    #endif
}
