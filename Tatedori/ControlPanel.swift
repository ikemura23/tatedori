import AppKit
import Combine
import SwiftUI

/// 枠の外に置く操作パネル。
@MainActor
final class ControlPanel: NSPanel {
    private let controller: RecordingController
    private let hosting: NSHostingView<ControlView>
    private var subscription: AnyCancellable?

    init(controller: RecordingController) {
        self.controller = controller
        hosting = NSHostingView(rootView: ControlView(controller: controller))
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        // 枠と重なっても押せるよう、枠より手前に置く。
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = hosting
        // objectWillChangeは変更前に届くので、反映されてから大きさを測る。
        subscription = controller.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reposition() }
        reposition()
    }

    override var canBecomeKey: Bool { true }

    func reposition() {
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        let origin = CaptureGeometry.panelOrigin(size: size, around: controller.frameWindow.captureRect,
                                                 visibleFrame: controller.frameWindow.captureScreen.visibleFrame)
        setFrame(CGRect(origin: origin, size: size), display: true)
    }
}

private struct ControlView: View {
    @ObservedObject var controller: RecordingController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if controller.hasPermission {
                HStack {
                    recordButton
                    Spacer()
                    elapsed
                }
            } else {
                Text("画面収録の許可が必要です。システム設定でTatedoriをオンにして、アプリを開き直してください。")
                    .fixedSize(horizontal: false, vertical: true)
                Button("システム設定を開く") { controller.openPrivacySettings() }
            }
            if let message = controller.message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if controller.savedURL != nil {
                Button("Finderで表示") { controller.revealSavedFile() }
            }
        }
        .padding(12)
        .frame(width: 200)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var recordButton: some View {
        Button(action: controller.toggle) {
            switch controller.phase {
            case .idle, .starting: Label("録画", systemImage: "record.circle")
            case .recording: Label("停止", systemImage: "stop.fill")
            case .saving: Text("保存中…")
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(.red)
        .disabled(controller.phase == .starting || controller.phase == .saving)
    }

    @ViewBuilder private var elapsed: some View {
        if case .recording(let since) = controller.phase {
            TimelineView(.periodic(from: since, by: 1)) { context in
                Text(Self.format(context.date.timeIntervalSince(since)))
            }
            .monospacedDigit()
        } else {
            Text(Self.format(0)).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private static func format(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}
