import AVFoundation
import AVKit
import SwiftUI

final class CameraPreview: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var onLayout: ((CameraPreview) -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?(self)
    }
}

struct ScannerCamera: UIViewRepresentable {
    /// Shared by the drawn guide and AVFoundation's region of interest.
    static func targetRect(in bounds: CGRect) -> CGRect {
        let width = min(320, max(0, bounds.width - 32) * 0.8)
        let height = min(width * 0.44, max(0, bounds.height - 32) * 0.65)
        return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                      width: width, height: height)
    }
    let active: Bool
    let torch: Bool
    let onCode: (String) -> Void
    let onError: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode, onError: onError) }

    func makeUIView(context: Context) -> CameraPreview {
        let view = CameraPreview()
        view.previewLayer.videoGravity = .resizeAspectFill
        view.onLayout = { [weak coordinator = context.coordinator] in coordinator?.updateScanRect($0) }
        context.coordinator.configure(view)
        return view
    }

    func updateUIView(_ view: CameraPreview, context: Context) {
        context.coordinator.onCode = onCode
        context.coordinator.onError = onError
        context.coordinator.setActive(active, torch: torch)
        context.coordinator.updateScanRect(view)
    }

    static func dismantleUIView(_ view: CameraPreview, coordinator: Coordinator) {
        coordinator.setActive(false, torch: false)
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        var onCode: (String) -> Void
        var onError: (String) -> Void
        let session = AVCaptureSession()
        let queue = DispatchQueue(label: "library.camera.session")
        private var configured = false
        private var desiredActive = false
        private var desiredTorch = false
        private var device: AVCaptureDevice?
        private var metadataOutput: AVCaptureMetadataOutput?
        private var scanRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        private weak var preview: CameraPreview?
        private var cameraInput: AVCaptureDeviceInput?
        private var preferredDevice: AVCaptureDevice?
        // The direction coordinator is available starting with iOS 27.1.
        private var directionCoordinator: AnyObject?
        private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
        private var rotationObservation: NSKeyValueObservation?

        func updateScanRect(_ view: CameraPreview) {
            guard view.bounds.width > 0, view.bounds.height > 0 else { return }
            let frame = ScannerCamera.targetRect(in: view.bounds)
            let converted = view.previewLayer.metadataOutputRectConverted(fromLayerRect: frame)
                .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            guard !converted.isEmpty, !converted.isNull else { return }
            queue.async {
                self.scanRect = converted
                self.metadataOutput?.rectOfInterest = converted
            }
        }

        init(onCode: @escaping (String) -> Void, onError: @escaping (String) -> Void) {
            self.onCode = onCode; self.onError = onError
        }

        func configure(_ view: CameraPreview) {
            preview = view
            view.previewLayer.session = session
            if #available(iOS 27.1, *) {
                directionCoordinator = AVCaptureDeviceDirectionCoordinator(view: view,
                    deviceTypes: [.builtInWideAngleCamera]) { [weak self] directions in
                        let descriptors = directions.backwardFacingDeviceDescriptors
                        let descriptor = descriptors.first(where: { $0.position == .back }) ?? descriptors.first
                        guard let descriptor, let camera = AVCaptureDevice(uniqueID: descriptor.uniqueID) else { return }
                        self?.selectCamera(camera)
                    }
            }
            let status = AVCaptureDevice.authorizationStatus(for: .video)
            if status == .notDetermined {
                AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        if granted { self.setActive(self.desiredActive, torch: self.desiredTorch) }
                        else { self.onError("请在系统设置中允许相机权限，或改用照片与手动输入。") }
                    }
                }
            } else if status == .denied || status == .restricted {
                DispatchQueue.main.async { self.onError("相机不可用，请检查权限，或改用照片与手动输入。") }
            }
        }

        func setActive(_ active: Bool, torch: Bool) {
            desiredActive = active
            desiredTorch = torch
            queue.async { [weak self] in
                guard let self else { return }
                let allowed = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
                if active && !allowed { return }
                if active && !self.configured {
                    guard let device = self.preferredDevice ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                          let input = try? AVCaptureDeviceInput(device: device),
                          self.session.canAddInput(input) else {
                        DispatchQueue.main.async { self.onError("无法打开后置摄像头。") }
                        return
                    }
                    self.session.beginConfiguration()
                    let output = AVCaptureMetadataOutput()
                    guard self.session.canAddOutput(output) else {
                        self.session.commitConfiguration(); return
                    }
                    self.session.addInput(input)
                    self.cameraInput = input
                    self.session.addOutput(output)
                    self.metadataOutput = output
                    output.rectOfInterest = self.scanRect
                    output.setMetadataObjectsDelegate(self, queue: .main)
                    if output.availableMetadataObjectTypes.contains(.ean13) {
                        output.metadataObjectTypes = [.ean13]
                    }
                    self.session.commitConfiguration()
                    self.device = device
                    self.configured = true
                }
                if active {
                    if !self.session.isRunning { self.session.startRunning() }
                    self.setTorch(torch)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, let preview = self.preview else { return }
                        self.coordinateRotation(device: self.device, preview: preview)
                        self.updateScanRect(preview)
                    }
                } else {
                    self.setTorch(false)
                    if self.session.isRunning { self.session.stopRunning() }
                }
            }
        }

        private func selectCamera(_ camera: AVCaptureDevice) {
            queue.async { [weak self] in
                guard let self else { return }
                self.preferredDevice = camera
                guard self.configured, self.device?.uniqueID != camera.uniqueID,
                      let input = try? AVCaptureDeviceInput(device: camera),
                      let previous = self.cameraInput else { return }
                self.setTorch(false)
                self.session.beginConfiguration()
                self.session.removeInput(previous)
                if self.session.canAddInput(input) {
                    self.session.addInput(input)
                    self.cameraInput = input
                    self.device = camera
                } else {
                    self.session.addInput(previous)
                }
                self.session.commitConfiguration()
                self.setTorch(self.desiredTorch && self.session.isRunning)
                DispatchQueue.main.async { [weak self] in
                    guard let self, let preview = self.preview else { return }
                    self.coordinateRotation(device: self.device, preview: preview)
                    self.updateScanRect(preview)
                }
            }
        }

        private func coordinateRotation(device: AVCaptureDevice?, preview: CameraPreview) {
            guard let device else { return }
            if rotationCoordinator?.device?.uniqueID != device.uniqueID {
                rotationObservation = nil
                let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: preview.previewLayer)
                rotationCoordinator = coordinator
                rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview,
                                                           options: [.initial, .new]) { [weak self] coordinator, _ in
                    DispatchQueue.main.async {
                        guard let self, let preview = self.preview,
                              let connection = preview.previewLayer.connection else { return }
                        let angle = coordinator.videoRotationAngleForHorizonLevelPreview
                        if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
                        self.updateScanRect(preview)
                    }
                }
            }
        }

        private func setTorch(_ enabled: Bool) {
            guard let device, device.hasTorch, device.isTorchAvailable else { return }
            let mode: AVCaptureDevice.TorchMode = enabled ? .on : .off
            guard device.torchMode != mode else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                device.torchMode = mode
            } catch {
                DispatchQueue.main.async { self.onError("手电筒暂不可用。") }
            }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
                            from connection: AVCaptureConnection) {
            guard desiredActive else { return }
            for object in metadataObjects {
                guard let code = (object as? AVMetadataMachineReadableCodeObject)?.stringValue,
                      let isbn = ISBN.normalize(code) else { continue }
                onCode(isbn)
                break
            }
        }
    }
}

/// Geometry stays independent of view identity, so resizing never recreates the scan session or camera.
struct ScannerLayout {
    let camera: CGRect
    let controls: CGRect

    init(size: CGSize, divisions: [CGRect] = [], occlusions: [CGRect] = []) {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            camera = .zero
            controls = .zero
            return
        }
        let bounds = CGRect(origin: .zero, size: size)
        let divisions = divisions.map { $0.intersection(bounds) }.filter { !$0.isNull && !$0.isEmpty }
        var camera: CGRect
        var controls: CGRect
        if let fold = divisions.first(where: {
            ($0.height >= size.height * 0.8 && $0.midX > 0 && $0.midX < size.width)
                || ($0.width >= size.width * 0.8 && $0.midY > 0 && $0.midY < size.height)
        }) {
            if fold.height >= size.height * 0.8 {
                camera = CGRect(x: 0, y: 0, width: max(0, fold.minX), height: size.height)
                controls = CGRect(x: fold.maxX, y: 0, width: max(0, size.width - fold.maxX), height: size.height)
            } else {
                camera = CGRect(x: 0, y: 0, width: size.width, height: max(0, fold.minY))
                controls = CGRect(x: 0, y: fold.maxY, width: size.width, height: max(0, size.height - fold.maxY))
            }
        } else if size.width >= 700 || (size.width > size.height && size.width >= 540) {
            let panelWidth = min(400, size.width * 0.42)
            camera = CGRect(x: 0, y: 0, width: size.width - panelWidth, height: size.height)
            controls = CGRect(x: camera.maxX, y: 0, width: panelWidth, height: size.height)
        } else {
            let cameraHeight = size.height * 0.48
            camera = CGRect(x: 0, y: 0, width: size.width, height: cameraHeight)
            controls = CGRect(x: 0, y: cameraHeight, width: size.width, height: size.height - cameraHeight)
        }
        self.camera = Self.avoiding(occlusions, in: camera)
        self.controls = Self.avoiding(occlusions, in: controls)
    }

    private static func avoiding(_ occlusions: [CGRect], in rect: CGRect) -> CGRect {
        occlusions.reduce(rect) { available, occlusion in
            let cut = available.intersection(occlusion)
            guard !cut.isNull, !cut.isEmpty else { return available }
            // Keep the largest unobstructed rectangle rather than placing controls under a camera.
            return [
                CGRect(x: available.minX, y: available.minY, width: max(0, cut.minX - available.minX), height: available.height),
                CGRect(x: cut.maxX, y: available.minY, width: max(0, available.maxX - cut.maxX), height: available.height),
                CGRect(x: available.minX, y: available.minY, width: available.width, height: max(0, cut.minY - available.minY)),
                CGRect(x: available.minX, y: cut.maxY, width: available.width, height: max(0, available.maxY - cut.maxY))
            ].max(by: { $0.width * $0.height < $1.width * $1.height }) ?? available
        }
    }
}
