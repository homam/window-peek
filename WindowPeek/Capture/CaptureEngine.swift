import Foundation
import ScreenCaptureKit
import CoreVideo
import CoreMedia
import AppKit

@MainActor
protocol CaptureEngineDelegate: AnyObject {
    func captureEngine(_ engine: CaptureEngine, didProduceSurface surface: IOSurface, size: CGSize)
    func captureEngineDidStop(_ engine: CaptureEngine, error: Error?)
}

final class CaptureEngine: NSObject, SCStreamDelegate, SCStreamOutput {
    weak var delegate: CaptureEngineDelegate?

    private var stream: SCStream?
    private(set) var currentWindow: SCWindow?
    private var currentConfig: SCStreamConfiguration?
    private(set) var currentFPS: Double = 30
    private let sampleQueue = DispatchQueue(label: "com.homam.WindowPeek.capture", qos: .userInteractive)

    func start(window: SCWindow, fps: Double) async throws {
        await stop()
        let filter = SCContentFilter(desktopIndependentWindow: window)

        let cfg = SCStreamConfiguration()
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0
        let frameW = max(window.frame.width, 320)
        let frameH = max(window.frame.height, 180)
        cfg.width = Int(frameW * scale)
        cfg.height = Int(frameH * scale)
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        cfg.minimumFrameInterval = Self.frameInterval(forFPS: fps)
        cfg.queueDepth = 5
        cfg.showsCursor = false
        cfg.scalesToFit = true

        let stream = SCStream(filter: filter, configuration: cfg, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        try await stream.startCapture()
        self.stream = stream
        self.currentWindow = window
        self.currentConfig = cfg
        self.currentFPS = fps
    }

    /// Live-update the frame rate without stopping the stream.
    /// Returns true if the update was applied.
    @discardableResult
    func setFPS(_ fps: Double) async -> Bool {
        guard let stream = stream, let cfg = currentConfig else { return false }
        guard abs(fps - currentFPS) > 0.001 else { return false }
        cfg.minimumFrameInterval = Self.frameInterval(forFPS: fps)
        do {
            try await stream.updateConfiguration(cfg)
            currentFPS = fps
            return true
        } catch {
            NSLog("WindowPeek: updateConfiguration(fps=\(fps)) failed: \(error)")
            return false
        }
    }

    func stop() async {
        guard let s = stream else { return }
        do { try await s.stopCapture() } catch { }
        self.stream = nil
        self.currentWindow = nil
        self.currentConfig = nil
    }

    static func frameInterval(forFPS fps: Double) -> CMTime {
        let safeFPS = max(0.01, fps)
        if safeFPS >= 1.0 {
            let scale = max(1, Int32(safeFPS.rounded()))
            return CMTime(value: 1, timescale: scale)
        }
        let seconds = max(1.0, (1.0 / safeFPS).rounded())
        return CMTime(value: CMTimeValue(seconds), timescale: 1)
    }

    // MARK: - SCStreamOutput
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid else { return }
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let attach = attachments.first,
              let statusRaw = attach[.status] as? Int,
              let status = SCFrameStatus(rawValue: statusRaw),
              status == .complete else { return }
        guard let pixelBuffer = sampleBuffer.imageBuffer else { return }
        guard let surfaceRef = CVPixelBufferGetIOSurface(pixelBuffer) else { return }
        let surface = unsafeBitCast(surfaceRef.takeUnretainedValue(), to: IOSurface.self)
        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.delegate?.captureEngine(self, didProduceSurface: surface, size: CGSize(width: w, height: h))
        }
    }

    // MARK: - SCStreamDelegate
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.stream = nil
            self.delegate?.captureEngineDidStop(self, error: error)
        }
    }
}
