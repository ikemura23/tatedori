import AppKit
import ScreenCaptureKit

/// 録画の状態を管理し、枠とパネルをつなぐ。
@MainActor
final class RecordingController: ObservableObject {
    enum Phase: Equatable {
        case idle, starting, recording(since: Date), saving
    }

    @Published private(set) var phase = Phase.idle {
        didSet { frameWindow.isLocked = phase != .idle }
    }
    @Published private(set) var savedURL: URL?
    @Published private(set) var message: String?
    @Published private(set) var hasPermission = CGPreflightScreenCaptureAccess()

    let frameWindow: CaptureFrameWindow
    private var recorder: ScreenRecorder?
    /// 進行中の開始処理または保存処理。
    private var work: Task<Void, Never>?
    private var activity: NSObjectProtocol?

    init(frameWindow: CaptureFrameWindow) {
        self.frameWindow = frameWindow
    }

    func refreshPermission() {
        if CGPreflightScreenCaptureAccess() { hasPermission = true }
    }

    func openPrivacySettings() {
        // 一度要求しておくと、システム設定の一覧にこのアプリが載る。
        CGRequestScreenCaptureAccess()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }

    func revealSavedFile() {
        guard let savedURL else { return }
        guard FileManager.default.fileExists(atPath: savedURL.path) else {
            message = "ファイルが見つかりません。移動または削除された可能性があります。"
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([savedURL])
        // パネルを押してもこのアプリはアクティブにならないため、上の呼び出しだけでは
        // Finderが作業中のアプリの裏に開く。Finderを明示的に前面へ出す。
        guard let finder = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") else { return }
        NSWorkspace.shared.openApplication(at: finder, configuration: NSWorkspace.OpenConfiguration())
    }

    func toggle() {
        switch phase {
        case .idle: begin()
        case .recording: end()
        case .starting, .saving: break
        }
    }

    /// 録画中なら保存し終えるまで待つ。アプリの終了前に呼ぶ。保存に失敗したら理由を返す。
    func finishBeforeQuit() async -> String? {
        guard phase != .idle else { return nil }
        await work?.value
        end()
        await work?.value
        return savedURL == nil ? message : nil
    }

    private func begin() {
        savedURL = nil
        message = nil
        phase = .starting
        let screen = frameWindow.captureScreen
        let sourceRect = CaptureGeometry.sourceRect(for: frameWindow.captureRect, screenFrame: screen.frame)
        work = Task {
            do {
                let recorder = try ScreenRecorder(url: Self.newFileURL())
                recorder.onInterrupted = { [weak recorder] error in
                    Task { @MainActor in await self.interrupted(recorder, error) }
                }
                self.recorder = recorder
                try await recorder.start(displayID: screen.displayID, sourceRect: sourceRect)
                // 録画中に画面が消えたり、アプリが省電力で抑制されたりするのを防ぐ。
                activity = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiated, .idleDisplaySleepDisabled], reason: "画面を録画中")
                phase = .recording(since: Date())
            } catch {
                recorder = nil
                if (error as? SCStreamError)?.code == .userDeclined {
                    hasPermission = false
                } else {
                    message = "録画を開始できませんでした。\n\(error.localizedDescription)"
                }
                phase = .idle
            }
        }
    }

    private func end(interruptedBy reason: Error? = nil) {
        guard case .recording = phase, let recorder else { return }
        phase = .saving
        work = Task {
            do {
                savedURL = try await recorder.stop()
                if let reason {
                    message = "録画が中断されました。そこまでの内容は保存しました。\n\(reason.localizedDescription)"
                }
            } catch {
                message = "保存できませんでした。\n\(error.localizedDescription)"
            }
            self.recorder = nil
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
            phase = .idle
        }
    }

    private func interrupted(_ source: ScreenRecorder?, _ error: Error?) async {
        // 開始処理の途中で届くことがあるので、終わるのを待つ。
        if phase == .starting { await work?.value }
        guard let source, source === recorder else { return }
        end(interruptedBy: error)
    }

    private static func newFileURL() -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let folder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        return folder.appendingPathComponent("Recording \(formatter.string(from: Date())).mp4")
    }
}
