import AVFoundation
import Foundation

/// Check the exported movie, including its composited captions and frames.
/// The app-content area excludes captions, footers and the Fluxfinch mark.
func hasAppContent(_ image: CVPixelBuffer) -> Bool {
    CVPixelBufferLockBaseAddress(image, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
    guard CVPixelBufferGetWidth(image) == 1440, CVPixelBufferGetHeight(image) == 960,
          let address = CVPixelBufferGetBaseAddress(image) else { return false }
    let bytes = address.assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRow(image)
    let background = 8 * stride + 8 * 4
    var distinct = 0
    for y in Swift.stride(from: 88, to: 892, by: 5) {
        for x in Swift.stride(from: 44, to: 1395, by: 5) {
            let pixel = y * stride + x * 4
            let contrast = (0..<3).reduce(0) { $0 + abs(Int(bytes[pixel + $1]) - Int(bytes[background + $1])) }
            if contrast > 60 {
                distinct += 1
                if distinct >= 80 { return true }
            }
        }
    }
    return false
}

@main struct VerifyRecording {
    static func main() async throws {
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw NSError(domain: "VisualTest", code: 1, userInfo: [NSLocalizedDescriptionKey: "No video track"])
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        var frames = 0
        var last = -1.0
        while let sample = output.copyNextSampleBuffer() {
            let time = sample.presentationTimeStamp.seconds
            guard let image = sample.imageBuffer, time > last, hasAppContent(image) else {
                fputs(String(format: "FAIL: invalid or empty app content at %.2f s\n", time), stderr)
                exit(1)
            }
            frames += 1
            last = time
        }
        guard frames > 0, reader.status == .completed else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
        print("PASS: decoded the full recording and verified visible app content in all \(frames) frames.")
    }
}
