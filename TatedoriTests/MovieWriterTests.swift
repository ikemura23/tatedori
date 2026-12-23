import AVFoundation
import XCTest

final class MovieWriterTests: XCTestCase {
    private var url: URL!

    override func setUp() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: url)
    }

    /// 静止画面: 映像は最初の1フレームだけで、音声が30秒続く。
    func testStillScreenKeepsVideoAsLongAsAudio() async throws {
        let writer = try MovieWriter(url: url)
        writer.appendVideo(try videoSample(at: 100))
        try feedAudio(to: writer, from: 100, seconds: 30)
        _ = try await finish(writer, at: 130.05)

        let (video, audio) = try await durations()
        XCTAssertEqual(video, 30, accuracy: 0.05)
        XCTAssertEqual(audio, 30, accuracy: 0.05)
    }

    func testAudioBeforeFirstFrameIsDropped() async throws {
        let writer = try MovieWriter(url: url)
        try feedAudio(to: writer, from: 98, seconds: 2)
        writer.appendVideo(try videoSample(at: 100))
        try feedAudio(to: writer, from: 100, seconds: 3)
        _ = try await finish(writer, at: 103)

        let (video, audio) = try await durations()
        XCTAssertEqual(video, 3, accuracy: 0.05)
        XCTAssertEqual(audio, 3, accuracy: 0.05)
    }

    /// 音声は映像より少し遅れて届くので、停止時には映像のほうが先に進んでいる。
    func testVideoIsTrimmedToAudioEnd() async throws {
        let writer = try MovieWriter(url: url)
        writer.appendVideo(try videoSample(at: 100))
        try feedAudio(to: writer, from: 100, seconds: 3)
        writer.appendVideo(try videoSample(at: 102.95))
        writer.appendVideo(try videoSample(at: 103.1))
        _ = try await finish(writer, at: 103.12)

        let (video, audio) = try await durations()
        XCTAssertEqual(video, audio, accuracy: 0.01)
    }

    func testOutputFormat() async throws {
        let writer = try MovieWriter(url: url)
        for i in 0..<60 {
            writer.appendVideo(try videoSample(at: 10 + Double(i) / 30))
            try await Task.sleep(for: .milliseconds(5))
        }
        try feedAudio(to: writer, from: 10, seconds: 2)
        _ = try await finish(writer, at: 12)

        let asset = AVURLAsset(url: url)
        let videoTrack = try await asset.loadTracks(withMediaType: .video)[0]
        let videoFormat = try await videoTrack.load(.formatDescriptions)[0]
        XCTAssertEqual(videoFormat.mediaSubType, .h264)
        XCTAssertEqual(videoFormat.dimensions.width, 1080)
        XCTAssertEqual(videoFormat.dimensions.height, 1920)
        let audioTrack = try await asset.loadTracks(withMediaType: .audio)[0]
        let audioFormat = try await audioTrack.load(.formatDescriptions)[0].audioStreamBasicDescription
        XCTAssertEqual(audioFormat?.mFormatID, kAudioFormatMPEG4AAC)
        XCTAssertEqual(audioFormat?.mSampleRate, 48_000)
        XCTAssertEqual(audioFormat?.mChannelsPerFrame, 2)
    }

    func testNoFramesFailsAndLeavesNoFile() async throws {
        let writer = try MovieWriter(url: url)
        do {
            _ = try await finish(writer, at: 1)
            XCTFail("失敗するはず")
        } catch MovieWriterError.noFrames {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    // MARK: - 補助

    private func finish(_ writer: MovieWriter, at seconds: Double) async throws -> URL {
        try await withCheckedThrowingContinuation { c in
            writer.finish(stoppedAt: time(seconds)) { c.resume(with: $0) }
        }
    }

    private func durations() async throws -> (video: Double, audio: Double) {
        let asset = AVURLAsset(url: url)
        let video = try await asset.loadTracks(withMediaType: .video)[0].load(.timeRange)
        let audio = try await asset.loadTracks(withMediaType: .audio)[0].load(.timeRange)
        return (video.duration.seconds, audio.duration.seconds)
    }

    private func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 48_000) }

    private func videoSample(at seconds: Double) throws -> CMSampleBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1080, 1920, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        let pixels = try XCTUnwrap(buffer)
        return try CMSampleBuffer(imageBuffer: pixels,
                                  formatDescription: CMVideoFormatDescription(imageBuffer: pixels),
                                  sampleTiming: CMSampleTimingInfo(duration: .invalid,
                                                                   presentationTimeStamp: time(seconds),
                                                                   decodeTimeStamp: .invalid))
    }

    /// 20ミリ秒ごとの無音を続けて渡す。
    private func feedAudio(to writer: MovieWriter, from start: Double, seconds: Double) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        for i in 0..<Int(seconds * 50) {
            let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960))
            pcm.frameLength = 960
            var sample: CMSampleBuffer?
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000),
                                            presentationTimeStamp: time(start) + CMTime(value: Int64(i) * 960, timescale: 48_000),
                                            decodeTimeStamp: .invalid)
            CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil,
                                 refcon: nil, formatDescription: format.formatDescription, sampleCount: 960,
                                 sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                 sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample)
            let result = try XCTUnwrap(sample)
            CMSampleBufferSetDataBufferFromAudioBufferList(result, blockBufferAllocator: nil,
                                                           blockBufferMemoryAllocator: nil, flags: 0,
                                                           bufferList: pcm.audioBufferList)
            CMSampleBufferSetDataReady(result)
            writer.appendAudio(result)
            usleep(300)
        }
    }
}
