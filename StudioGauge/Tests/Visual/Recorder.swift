import AppKit
import AVFoundation
import ScreenCaptureKit

struct VisualFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Only our own NSWindow IDs are ever submitted to ScreenCaptureKit. macOS
/// hosts NSStatusBarButton in another process, so that control is drawn from
/// its live AppKit view in menu-bar scenes.
@MainActor final class VisualRecorder {
    static let size = CGSize(width: 1440, height: 960)
    static func menuBarBackground(dark: Bool) -> NSColor {
        PanelInk.rgb(dark ? 0x26282D : 0xE8EAEB)
    }
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
    let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var activeWindow: Int?
    private var activeFilter: SCContentFilter?
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private(set) var frames = 0

    init(url: URL) throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let w = Int(Self.size.width), h = Int(Self.size.height)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 5_500_000, AVVideoMaxKeyFrameIntervalKey: 20]
        ])
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? VisualFailure("Cannot start movie writer") }
        writer.startSession(atSourceTime: .zero)
    }

    func frame(window: NSWindow) async throws -> CGImage {
        let id = window.windowNumber
        if activeWindow != id {
            let content = try await SCShareableContent.currentProcess
            guard let target = content.windows.first(where: { Int($0.windowID) == id && $0.owningApplication?.processID == getpid() }) else {
                throw VisualFailure("Own window \(id) missing from ScreenCaptureKit (\(window.title))")
            }
            activeFilter = SCContentFilter(desktopIndependentWindow: target)
            activeWindow = id
        }
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.scalesToFit = true
        config.captureResolution = .best
        config.ignoreShadowsSingleWindow = true
        let size = window.frame.size
        let scale = min(2, 1440 / size.width, 960 / size.height)
        config.width = max(2, Int((size.width * scale).rounded()))
        config.height = max(2, Int((size.height * scale).rounded()))
        return try await SCScreenshotManager.captureImage(contentFilter: activeFilter!, configuration: config)
    }

    func frame(status: NSStatusBarButton) throws -> CGImage {
        status.layoutSubtreeIfNeeded()
        status.displayIfNeeded()
        let rect = status.bounds
        guard rect.width > 0, rect.height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(rect.width * 2), pixelsHigh: Int(rect.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { throw VisualFailure("Missing live menu-bar button") }
        rep.size = rect.size
        status.cacheDisplay(in: rect, to: rep)
        guard let image = rep.cgImage else { throw VisualFailure("Empty menu-bar drawing") }
        return image
    }

    func append(image: CGImage, logicalSize: CGSize, time: Double, caption: String, trayAppearance: NSAppearance?) async throws {
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing else { throw writer.error ?? VisualFailure("Movie writer stopped") }
            try await Task.sleep(nanoseconds: 4_000_000)
        }
        guard let pool = adaptor.pixelBufferPool else { throw VisualFailure("No encoder buffer pool") }
        var pixel: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixel) == kCVReturnSuccess, let pixel else {
            throw VisualFailure("Cannot allocate video frame")
        }
        CVPixelBufferLockBaseAddress(pixel, [])
        defer { CVPixelBufferUnlockBaseAddress(pixel, []) }
        let w = Int(Self.size.width), h = Int(Self.size.height)
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let cg = CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: w, height: h, bitsPerComponent: 8,
                                 bytesPerRow: CVPixelBufferGetBytesPerRow(pixel), space: colorSpace, bitmapInfo: info) else {
            throw VisualFailure("Cannot draw video frame")
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
        let canvas = CGRect(origin: .zero, size: Self.size)
        PanelInk.railBackground.setFill()
        canvas.fill()
        PanelInk.brandMark?.draw(in: CGRect(x: 41, y: 893, width: 46, height: 46), from: .zero, operation: .sourceOver, fraction: 1)
        let titleStyle: [NSAttributedString.Key: Any] = [.foregroundColor: PanelInk.white, .font: PanelInk.displayFont(size: 25)]
        (caption as NSString).draw(at: CGPoint(x: 102, y: 902), withAttributes: titleStyle)
        let source = trayAppearance == nil ? "ScreenCaptureKit · application window" : "AppKit · enlarged menu bar readout"
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let subtitle = "F1NCH \(version)   /   \(source)   /   Automated UI test with sample data"
        (subtitle as NSString).draw(at: CGPoint(x: 44, y: 22), withAttributes: [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: PanelInk.navText])
        let viewport = CGRect(x: 42, y: 63, width: 1356, height: 815)
        let scale = min(trayAppearance == nil ? 1.26 : 3.0, viewport.width / logicalSize.width, viewport.height / logicalSize.height)
        let size = CGSize(width: logicalSize.width * scale, height: logicalSize.height * scale)
        let rect = CGRect(x: viewport.midX - size.width / 2, y: viewport.midY - size.height / 2, width: size.width, height: size.height)
        if let appearance = trayAppearance {
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            Self.menuBarBackground(dark: dark).setFill()
            rect.insetBy(dx: -22, dy: -15).fill()
        }
        cg.interpolationQuality = .high
        cg.draw(image, in: rect)
        NSGraphicsContext.restoreGraphicsState()
        guard adaptor.append(pixel, withPresentationTime: CMTime(seconds: time, preferredTimescale: 60000)) else {
            throw writer.error ?? VisualFailure("Movie frame rejected")
        }
        frames += 1
    }

    func finish() async throws {
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? VisualFailure("Movie did not finalize") }
    }
}
