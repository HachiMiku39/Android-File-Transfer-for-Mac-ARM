import Foundation
import AppKit
import AVFoundation
import CoreVideo

func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    guard condition() else { fatalError("FAIL: " + label) }
}
let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aft-capture-test-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
defer { try? FileManager.default.removeItem(at: folder) }
// Deliberately odd pixel dimensions prove PNG export does not use a scaled preview.
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 641, pixelsHigh: 359, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let png = bitmap.representation(using: .png, properties: [:])!
let pngURL = folder.appendingPathComponent("screen.png")
let size = try NativeCapture.savePNG(png, to: pngURL)
check(size == (641, 359), "original screenshot dimensions")
let savedPNG = try Data(contentsOf: pngURL)
check(savedPNG == png, "exact original PNG bytes")
do { _ = try NativeCapture.savePNG(png, to: pngURL); fatalError("FAIL: screenshot overwrote existing file") } catch {}

let source = folder.appendingPathComponent("source.mp4")
let writer = try AVAssetWriter(outputURL: source, fileType: .mp4)
let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240])
let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240, kCVPixelBufferIOSurfacePropertiesKey as String: [:]])
writer.add(input); check(writer.startWriting(), "fixture writer start"); writer.startSession(atSourceTime: .zero)
for index in 0..<30 {
    var pixels: CVPixelBuffer?
    CVPixelBufferCreate(kCFAllocatorDefault, 320, 240, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixels)
    let frame = pixels!; CVPixelBufferLockBaseAddress(frame, [])
    let stride = CVPixelBufferGetBytesPerRow(frame), base = CVPixelBufferGetBaseAddress(frame)!
    for y in 0..<240 {
        let row = base.advanced(by: y * stride).assumingMemoryBound(to: UInt32.self)
        for x in 0..<320 { row[x] = 0xff000000 | UInt32((index * 7 + 20) % 256) << 16 | UInt32(100) << 8 | 60 }
    }
    CVPixelBufferUnlockBaseAddress(frame, [])
    while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
    check(adapter.append(frame, withPresentationTime: CMTime(value: Int64(index), timescale: 15)), "fixture append")
}
writer.endSession(atSourceTime: CMTime(value: 2, timescale: 1)); input.markAsFinished()
let done = DispatchSemaphore(value: 0); writer.finishWriting { done.signal() }; done.wait()
check(writer.status == .completed, "fixture complete")
for fps in [30, 60, 120] {
    let url = folder.appendingPathComponent("output-\(fps).mp4")
    try VideoExporter.export(source: source, destination: url, fps: fps)
    let asset = AVURLAsset(url: url)
    let track = asset.tracks(withMediaType: .video).first!
    check(abs(Double(track.nominalFrameRate) - Double(fps)) < 0.01, "nominal output FPS")
    check(abs(CMTimeGetSeconds(asset.duration) - 2) < 0.01, "output duration")
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    reader.add(output); check(reader.startReading(), "output reader")
    var count = 0
    while let sample = output.copyNextSampleBuffer() {
        let seconds = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
        check(abs(seconds - Double(count) / Double(fps)) < 0.00001, "constant frame timestamps")
        let pixels = CMSampleBufferGetImageBuffer(sample)!
        check(CVPixelBufferGetWidth(pixels) == 320 && CVPixelBufferGetHeight(pixels) == 240, "video dimensions")
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        let red = Int(CVPixelBufferGetBaseAddress(pixels)!.assumingMemoryBound(to: UInt8.self)[2])
        CVPixelBufferUnlockBaseAddress(pixels, .readOnly)
        let expectedSource = count * 15 / fps
        check(abs(red - (expectedSource * 7 + 20)) < 15, "source frame repetition preserves timeline")
        count += 1
    }
    check(reader.status == .completed && count == fps * 2, "exact frame count")
    do { try VideoExporter.export(source: source, destination: url, fps: fps); fatalError("FAIL: export overwrote existing file") } catch {}
}
print("PASS: original PNG bytes/resolution, overwrite protection, exact 30/60/120 FPS MP4 timestamps/counts, duration and frame repetition")
