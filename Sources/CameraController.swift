import AVFoundation
import CoreVideo

final class CameraController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onFrame: ((CVPixelBuffer) -> Void)?
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let q = DispatchQueue(label: "camera")
    private var running = false

    func start() {
        guard !running else { return }
        AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
            guard ok, let self = self else { return }
            self.q.async {
                self.session.beginConfiguration()
                self.session.sessionPreset = .hd1280x720
                if let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                   let inp = try? AVCaptureDeviceInput(device: dev), self.session.canAddInput(inp) {
                    self.session.addInput(inp)
                }
                self.output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                self.output.alwaysDiscardsLateVideoFrames = true
                self.output.setSampleBufferDelegate(self, queue: self.q)
                if self.session.canAddOutput(self.output) { self.session.addOutput(self.output) }
                self.session.commitConfiguration()
                self.session.startRunning()
                self.running = true
            }
        }
    }

    func stop() {
        guard running else { return }
        q.async { self.session.stopRunning(); self.running = false }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if let pb = CMSampleBufferGetImageBuffer(sampleBuffer) { onFrame?(pb) }
    }
}
