import AppKit
import ScreenCaptureKit

enum RecorderError: LocalizedError {
    case displayNotFound
    case ownAppNotFound

    var errorDescription: String? {
        switch self {
        case .displayNotFound: return "録画するディスプレイが見つかりません。"
        case .ownAppNotFound: return "枠とパネルを録画から除外できないため、録画を開始しませんでした。"
        }
    }
}

/// 1回分の録画。開始から保存までを受け持つ。
final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate {
    /// システム側の都合や書き込みの失敗で、録画を続けられなくなったときに1度だけ呼ぶ。
    /// 引数は中断の理由。ユーザーがメニューバーから共有を止めた場合はnil。
    var onInterrupted: ((Error?) -> Void)?

    /// 映像と音声のサンプルを届いた順に処理する直列キュー。writerはこのキューでだけ触る。
    private let queue = DispatchQueue(label: "local.tatedori.samples", qos: .userInitiated)
    private let writer: MovieWriter
    private var stream: SCStream?
    private var interrupted = false

    init(url: URL) throws {
        writer = try MovieWriter(url: url)
    }

    func start(displayID: CGDirectDisplayID, sourceRect: CGRect) async throws {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                throw RecorderError.displayNotFound
            }
            let ownApps = content.applications.filter { $0.processID == getpid() }
            guard !ownApps.isEmpty else { throw RecorderError.ownAppNotFound }

            let config = SCStreamConfiguration()
            config.sourceRect = sourceRect
            config.width = MovieWriter.videoSize.width
            config.height = MovieWriter.videoSize.height
            config.scalesToFit = true
            config.captureResolution = .best
            config.showsCursor = true
            config.minimumFrameInterval = MovieWriter.frameDuration
            config.queueDepth = 8
            config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            config.colorSpaceName = CGColorSpace.itur_709
            config.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
            config.capturesAudio = true
            config.sampleRate = 48_000
            config.channelCount = 2

            let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
            let stream = SCStream(filter: filter, configuration: config, delegate: self)
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            try await stream.startCapture()
            self.stream = stream
        } catch {
            // 開始できなかったときは、書きかけのファイルを片付ける。
            _ = try? await finishWriting(stoppedAt: .zero)
            throw error
        }
    }

    /// 録画を止めて保存し、ファイルの場所を返す。中断されたあとに呼んでもよい。
    func stop() async throws -> URL {
        let stopTime = CMClockGetTime(CMClockGetHostTimeClock())
        // すでに止まっているストリームではエラーになるが、保存は続ける。
        try? await stream?.stopCapture()
        stream = nil
        return try await finishWriting(stoppedAt: stopTime)
    }

    private func finishWriting(stoppedAt time: CMTime) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            // 直列キューの末尾に積むので、届いているサンプルの処理がすべて終わってから実行される。
            queue.async { [writer] in
                writer.finish(stoppedAt: time) { continuation.resume(with: $0) }
            }
        }
    }

    private func interrupt(_ error: Error?) {
        queue.async { [self] in
            guard !interrupted else { return }
            interrupted = true
            onInterrupted?(error)
        }
    }

    // MARK: - SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sample.isValid else { return }
        switch type {
        case .screen:
            guard Self.isComplete(sample) else { return }
            writer.appendVideo(sample)
        case .audio:
            writer.appendAudio(sample)
        default:
            return
        }
        if let failure = writer.failure { interrupt(failure) }
    }

    private static func isComplete(_ sample: CMSampleBuffer) -> Bool {
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
            as? [[SCStreamFrameInfo: Any]]
        guard let raw = attachments?.first?[.status] as? Int else { return false }
        return SCFrameStatus(rawValue: raw) == .complete
    }

    // MARK: - SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let userStopped = (error as? SCStreamError)?.code == .userStopped
        interrupt(userStopped ? nil : error)
    }
}
