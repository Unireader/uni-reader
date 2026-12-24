import AVFoundation
import UIKit
import UniCore

/// 扫二维码。扫到的交给 `found`，返回 true 才算数（别的二维码接着扫）。
final class CodeScanViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let found: (String) -> Bool
    private let capture = AVCaptureSession()
    private var preview: AVCaptureVideoPreviewLayer?
    private var done = false

    init(found: @escaping (String) -> Bool) {
        self.found = found
        super.init(nibName: nil, bundle: nil)
        title = L("Scan Code")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        Task {
            if await AVCaptureDevice.requestAccess(for: .video) { start() } else { explain() }
        }
    }

    private func start() {
        let out = AVCaptureMetadataOutput()
        guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera),
              capture.canAddInput(input), capture.canAddOutput(out) else { explain(); return }
        capture.addInput(input)
        capture.addOutput(out)
        out.setMetadataObjectsDelegate(self, queue: .main)
        out.metadataObjectTypes = [.qr]
        let p = AVCaptureVideoPreviewLayer(session: capture)
        p.videoGravity = .resizeAspectFill
        p.frame = view.bounds
        view.layer.addSublayer(p)
        preview = p
        let s = capture
        DispatchQueue.global(qos: .userInitiated).async { s.startRunning() }   // 开相机要一会儿，别卡界面
    }

    private func explain() {
        var c = UIContentUnavailableConfiguration.empty()
        c.image = UIImage(systemName: "camera")
        c.text = L("The camera isn’t available.")
        c.secondaryText = L("Allow the camera in Settings, or enter the address instead.")
        c.background.backgroundColor = .systemBackground
        contentUnavailableConfiguration = c
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        let s = capture
        DispatchQueue.global(qos: .userInitiated).async { if s.isRunning { s.stopRunning() } }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !done, let text = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
        done = found(text)
    }
}
