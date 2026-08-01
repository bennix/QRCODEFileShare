import AVFoundation
import Foundation

#if os(macOS)
import Vision
#endif

protocol CameraBarcodeScannerDelegate: AnyObject {
    func scanner(_ scanner: CameraBarcodeScanner, didDecode data: Data)
    func scanner(_ scanner: CameraBarcodeScanner, didFail error: Error)
}

enum CameraScannerError: Error, LocalizedError {
    case cameraUnavailable
    case permissionDenied
    case configurationFailed

    var errorDescription: String? {
        switch self {
        case .cameraUnavailable: "未找到可用摄像头"
        case .permissionDenied: "摄像头权限被拒绝"
        case .configurationFailed: "摄像头初始化失败"
        }
    }
}

enum CameraScannerBackend: Equatable {
    case metadata
    case vision
}

/// Uses AVCaptureMetadataOutput (more reliable on real iPhones than Vision for dense QR).
final class CameraBarcodeScanner: NSObject, @unchecked Sendable {
    static var backend: CameraScannerBackend {
#if os(macOS)
        .vision
#else
        .metadata
#endif
    }

    static func decodedPayload(binary: Data?, string: String?) -> Data? {
        if let string, !string.isEmpty {
            return string.data(using: .utf8) ?? string.data(using: .isoLatin1)
        }
        if let binary, !binary.isEmpty {
            return binary
        }
        return nil
    }

    weak var delegate: CameraBarcodeScannerDelegate?

    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "oft.camera.session")
#if os(macOS)
    private let visionQueue = DispatchQueue(label: "oft.camera.vision")
#else
    private let metadataQueue = DispatchQueue(label: "oft.camera.metadata")
#endif
    private let stateLock = NSLock()
    private var isConfigured = false
    private var lastPayload: Data?
    private var lastDecodeTime = Date.distantPast
    private var debounceInterval: TimeInterval = 0.08
    private var preferredPreset: AVCaptureSession.Preset = .hd1920x1080
#if !os(macOS)
    private let metadataOutput = AVCaptureMetadataOutput()
#endif

    func start() {
        Task {
            let granted = await Self.requestPermission()
            guard granted else {
                await MainActor.run {
                    self.delegate?.scanner(self, didFail: CameraScannerError.permissionDenied)
                }
                return
            }
            sessionQueue.async { [weak self] in
                guard let self else { return }
                do {
                    // Serialize stop→start on the same queue so a previous stop() can't race.
                    if self.session.isRunning {
                        self.session.stopRunning()
                    }
                    self.clearAcceptanceState()
                    try self.configureIfNeeded()
                    self.applyPreferredPresetIfPossible()
#if !os(macOS)
                    self.configureMetadataTypesIfPossible()
#endif
                    if !self.session.isRunning {
                        self.session.startRunning()
                    }
                } catch {
                    DispatchQueue.main.async {
                        self.delegate?.scanner(self, didFail: error)
                    }
                }
            }
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            self.clearAcceptanceState()
        }
    }

    /// Clears duplicate-QR debounce so the same handshake code can be scanned again.
    func clearAcceptanceState() {
        stateLock.lock()
        lastPayload = nil
        lastDecodeTime = .distantPast
        stateLock.unlock()
    }

    private static func requestPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video)
        default:
            return false
        }
    }

    private func configureIfNeeded() throws {
        stateLock.lock()
        let already = isConfigured
        stateLock.unlock()
        guard !already else { return }

        session.beginConfiguration()
        if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
            preferredPreset = .hd1920x1080
        } else {
            session.sessionPreset = .high
            preferredPreset = .high
        }

        guard
            let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video),
            let input = try? AVCaptureDeviceInput(device: device),
            session.canAddInput(input)
        else {
            session.commitConfiguration()
            throw CameraScannerError.cameraUnavailable
        }
        session.addInput(input)

        // Continuous autofocus / exposure helps screen-to-camera QR.
        do {
            try device.lockForConfiguration()
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
#if os(iOS)
            if device.isAutoFocusRangeRestrictionSupported {
                device.autoFocusRangeRestriction = .near
            }
#endif
            device.unlockForConfiguration()
        } catch {
            // Keep default device configuration.
        }

#if os(macOS)
        let videoOutput = AVCaptureVideoDataOutput()
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: visionQueue)
        guard session.canAddOutput(videoOutput) else {
            session.commitConfiguration()
            throw CameraScannerError.configurationFailed
        }
        session.addOutput(videoOutput)
#else
        guard session.canAddOutput(metadataOutput) else {
            session.commitConfiguration()
            throw CameraScannerError.configurationFailed
        }
        session.addOutput(metadataOutput)
        metadataOutput.setMetadataObjectsDelegate(self, queue: metadataQueue)
#endif
        session.commitConfiguration()

        stateLock.lock()
        isConfigured = true
        stateLock.unlock()
    }

#if !os(macOS)
    private func configureMetadataTypesIfPossible() {
        let available = metadataOutput.availableMetadataObjectTypes
        if available.contains(.qr) {
            metadataOutput.metadataObjectTypes = [.qr]
        }
    }
#endif

    private func applyPreferredPresetIfPossible() {
        stateLock.lock()
        let preset = preferredPreset
        stateLock.unlock()

        let resolved: AVCaptureSession.Preset
        if session.canSetSessionPreset(preset) {
            resolved = preset
        } else if session.canSetSessionPreset(.hd1920x1080) {
            resolved = .hd1920x1080
        } else {
            resolved = .high
        }

        guard session.sessionPreset != resolved else { return }
        session.beginConfiguration()
        session.sessionPreset = resolved
        session.commitConfiguration()
    }

    private func shouldAccept(_ payload: Data) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        let now = Date()
        if payload == lastPayload, now.timeIntervalSince(lastDecodeTime) < debounceInterval {
            return false
        }
        lastPayload = payload
        lastDecodeTime = now
        return true
    }
}

#if !os(macOS)
extension CameraBarcodeScanner: AVCaptureMetadataOutputObjectsDelegate {
    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard
            let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
            object.type == .qr,
            let text = object.stringValue,
            !text.isEmpty
        else { return }

        // Metadata API returns text; our wire format is ASCII/UTF-8 Base64.
        guard let payload = text.data(using: .utf8) ?? text.data(using: .isoLatin1) else { return }
        guard shouldAccept(payload) else { return }

        DispatchQueue.main.async {
            self.delegate?.scanner(self, didDecode: payload)
        }
    }
}
#else
extension CameraBarcodeScanner: AVCaptureVideoDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let request = VNDetectBarcodesRequest { [weak self] request, _ in
            guard
                let self,
                let results = request.results as? [VNBarcodeObservation],
                let best = results.first(where: { $0.symbology == .qr })
            else { return }

            let payload = Self.decodedPayload(
                binary: best.payloadData,
                string: best.payloadStringValue
            )

            guard let payload, !payload.isEmpty, self.shouldAccept(payload) else { return }
            DispatchQueue.main.async {
                self.delegate?.scanner(self, didDecode: payload)
            }
        }
        request.symbologies = [.qr]

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
        try? handler.perform([request])
    }
}
#endif
