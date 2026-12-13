import AppKit
import AVFoundation
import CoreMedia
import CoreVideo

// Screenshots retain the device's original PNG bytes and pixel dimensions.
enum NativeCapture {
    static func savePNG(_ data: Data, to destination: URL) throws -> (Int, Int) {
        guard let bitmap = NSBitmapImageRep(data: data), bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0 else {
            throw CoreError.message(L("Unable to capture the screen. Protected content may be hidden."))
        }
        try data.write(to: destination, options: .withoutOverwriting)
        return (bitmap.pixelsWide, bitmap.pixelsHigh)
    }
}

// Re-time decoded frames to an exact constant output rate. Missing source frames
// are repeated; this does not invent motion or claim native high-frame-rate capture.
enum VideoExporter {
    static func export(source: URL, destination: URL, fps: Int, progress: (Double) -> Void = { _ in }) throws {
        guard [30, 60, 120].contains(fps) else { throw CoreError.message(L("Select a device and a supported frame rate.")) }
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw CoreError.message(L("Choose a new file name. The destination already exists.")) }
        let asset = AVURLAsset(url: source)
        guard let track = asset.tracks(withMediaType: .video).first else { throw CoreError.message(L("The recording contains no video frames.")) }
        let reader = try AVAssetReader(asset: asset)
        let decoder = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ])
        decoder.alwaysCopiesSampleData = false
        guard reader.canAdd(decoder) else { throw CoreError.message(L("Unable to decode the recording.")) }
        reader.add(decoder)
        guard reader.startReading(), let first = decoder.copyNextSampleBuffer(), let initialPixels = CMSampleBufferGetImageBuffer(first) else {
            throw reader.error ?? CoreError.message(L("The recording contains no video frames."))
        }
        defer { reader.cancelReading() }
        let width = CVPixelBufferGetWidth(initialPixels), height = CVPixelBufferGetHeight(initialPixels)
        let origin = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(first))
        let duration = CMTimeGetSeconds(asset.duration) - origin
        guard origin.isFinite, duration.isFinite, duration > 0 else { throw CoreError.message(L("The recording has an invalid duration.")) }
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".aft-export-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let writer = try AVAssetWriter(outputURL: temporary, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoAverageBitRateKey: fps == 120 ? 24_000_000 : (fps == 60 ? 12_000_000 : 8_000_000),
                AVVideoMaxKeyFrameIntervalKey: fps * 2,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ])
        input.expectsMediaDataInRealTime = false; input.transform = track.preferredTransform
        let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
        ])
        guard writer.canAdd(input) else { throw CoreError.message(L("Unable to encode the selected frame rate.")) }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CoreError.message(L("Unable to encode the selected frame rate.")) }
        writer.startSession(atSourceTime: .zero)
        var completed = false
        defer { if !completed { writer.cancelWriting() } }
        var current = first, next = decoder.copyNextSampleBuffer()
        let frameCount = max(1, Int(ceil(duration * Double(fps) - 0.000001)))
        for index in 0..<frameCount {
            try autoreleasepool {
                let time = CMTime(value: Int64(index), timescale: Int32(fps))
                let seconds = Double(index) / Double(fps)
                while let candidate = next, CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(candidate)) - origin <= seconds + 0.000001 {
                    current = candidate; next = decoder.copyNextSampleBuffer()
                }
                if reader.status == .failed { throw reader.error ?? CoreError.message(L("Unable to decode the recording.")) }
                guard let pixels = CMSampleBufferGetImageBuffer(current) else { throw CoreError.message(L("Unable to decode the recording.")) }
                let began = Date()
                while !input.isReadyForMoreMediaData {
                    guard writer.status == .writing, Date().timeIntervalSince(began) < 30 else { throw writer.error ?? CoreError.message(L("Video export stopped responding.")) }
                    Thread.sleep(forTimeInterval: 0.002)
                }
                guard adapter.append(pixels, withPresentationTime: time) else { throw writer.error ?? CoreError.message(L("Unable to encode the selected frame rate.")) }
                if index % max(1, fps / 4) == 0 { progress(Double(index) / Double(frameCount)) }
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: Int64(frameCount), timescale: Int32(fps)))
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else { throw writer.error ?? CoreError.message(L("Unable to encode the selected frame rate.")) }
        // moveItem refuses to overwrite a destination created during export.
        try FileManager.default.moveItem(at: temporary, to: destination)
        completed = true; progress(1)
    }
}



enum CaptureFiles {
    static var timestamp: String {
        let formatter = DateFormatter(); formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return formatter.string(from: Date())
    }
}
