import AVFoundation

enum MovieWriterError: LocalizedError {
    case noFrames
    case writeFailed(Error?)

    var errorDescription: String? {
        switch self {
        case .noFrames:
            return "画面の映像が1フレームも届きませんでした。"
        case .writeFailed(let error):
            return "ファイルに書き込めませんでした。" + (error.map { "\n\($0.localizedDescription)" } ?? "")
        }
    }
}

/// 映像と音声のサンプルを1つのMP4に書き込む。
/// 初期化のあとは、すべてのメソッドを同じ直列キューから呼ぶこと。そのためSendableの検査は外している。
final class MovieWriter: @unchecked Sendable {
    static let videoSize = (width: 1080, height: 1920)
    static let frameDuration = CMTime(value: 1, timescale: 30)

    let url: URL
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let audio: AVAssetWriterInput
    private var startTime: CMTime?
    private var lastFrame: CMSampleBuffer?
    private var audioEnd: CMTime?

    init(url: URL) throws {
        self.url = url
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Self.videoSize.width,
            AVVideoHeightKey: Self.videoSize.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 12_000_000,
                AVVideoExpectedSourceFrameRateKey: 30,
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ])
        audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192_000,
        ])
        for input in [video, audio] {
            input.expectsMediaDataInRealTime = true
            writer.add(input)
        }
        guard writer.startWriting() else { throw MovieWriterError.writeFailed(writer.error) }
    }

    /// 書き込みが失敗していれば、その理由。
    var failure: Error? {
        writer.status == .failed ? MovieWriterError.writeFailed(writer.error) : nil
    }

    func appendVideo(_ sample: CMSampleBuffer) {
        guard writer.status == .writing else { return }
        let time = sample.presentationTimeStamp
        if startTime == nil {
            writer.startSession(atSourceTime: time)
            startTime = time
        }
        if let lastFrame, time <= lastFrame.presentationTimeStamp { return }
        guard video.isReadyForMoreMediaData, video.append(sample) else { return }
        lastFrame = sample
    }

    func appendAudio(_ sample: CMSampleBuffer) {
        guard writer.status == .writing,
              let startTime, sample.presentationTimeStamp >= startTime,
              audio.isReadyForMoreMediaData, audio.append(sample) else { return }
        audioEnd = sample.presentationTimeStamp + sample.duration
    }

    /// 残りを書き出してファイルを閉じる。失敗したら不完全なファイルは残さない。
    func finish(stoppedAt stopTime: CMTime, completion: @escaping (Result<URL, Error>) -> Void) {
        guard writer.status == .writing else {
            let error = failure ?? MovieWriterError.writeFailed(nil)
            try? FileManager.default.removeItem(at: url)
            return completion(.failure(error))
        }
        guard let lastFrame else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            return completion(.failure(MovieWriterError.noFrames))
        }

        // 音声は映像より少し遅れて届く。停止直前まで届いていれば、その終わりに両方をそろえる。
        // それより後の映像はendSessionで切り捨てられる。
        var end = max(stopTime, lastFrame.presentationTimeStamp + Self.frameDuration)
        if let audioEnd, abs((stopTime - audioEnd).seconds) < 0.5 { end = audioEnd }

        // 静止画面では新しいフレームが届かないので、最後のフレームを終端に置き直す。
        // 終了時刻ちょうどに置くとendSessionで切り捨てられるため、1フレーム手前に置く。
        let closingTime = end - Self.frameDuration
        if closingTime > lastFrame.presentationTimeStamp,
           let closing = try? CMSampleBuffer(copying: lastFrame, withNewTiming: [
               CMSampleTimingInfo(duration: Self.frameDuration,
                                  presentationTimeStamp: closingTime,
                                  decodeTimeStamp: .invalid),
           ]) {
            let deadline = Date(timeIntervalSinceNow: 2)
            while !video.isReadyForMoreMediaData, writer.status == .writing, Date() < deadline {
                usleep(5_000)
            }
            if video.isReadyForMoreMediaData { video.append(closing) }
        }
        self.lastFrame = nil

        guard writer.status == .writing else {
            return finish(stoppedAt: stopTime, completion: completion)
        }
        writer.endSession(atSourceTime: end)
        video.markAsFinished()
        audio.markAsFinished()
        writer.finishWriting { [self] in
            if writer.status == .completed {
                completion(.success(url))
            } else {
                try? FileManager.default.removeItem(at: url)
                completion(.failure(MovieWriterError.writeFailed(writer.error)))
            }
        }
    }
}
