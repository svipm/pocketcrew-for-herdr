import AVFoundation
import SwiftUI
import UIKit

/// Native camera QR code scanner for one-tap desktop pairing.
struct QRCodeScannerSheet: View {
    let onScanned: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var authorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var cameraError: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                switch authorizationStatus {
                case .authorized:
                    if let cameraError {
                        cameraUnavailableView(message: cameraError)
                    } else {
                        QRCodeCameraPreview(
                            onCodeScanned: { code in
                                PocketHaptics.notify(.success)
                                dismiss()
                                onScanned(code)
                            },
                            onError: { err in
                                cameraError = err
                            }
                        )
                        .ignoresSafeArea()

                        scannerOverlay
                    }

                case .notDetermined:
                    ProgressView("正在请求相机权限…")
                        .tint(.white)
                        .foregroundStyle(.white)
                        .task {
                            let granted = await AVCaptureDevice.requestAccess(for: .video)
                            authorizationStatus = granted ? .authorized : .denied
                        }

                case .denied, .restricted:
                    cameraUnavailableView(message: "未获得相机权限，请在系统设置中允许 PocketCrew 使用相机，或直接复制电脑端配对码后点「粘贴一键配对」。")

                @unknown default:
                    cameraUnavailableView(message: "当前设备不支持相机扫码，请改用「粘贴一键配对」。")
                }
            }
            .navigationTitle("扫码配对电脑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(.white)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("粘贴配对") {
                        pasteFromClipboard()
                    }
                    .foregroundStyle(.white)
                }
            }
        }
    }

    private var scannerOverlay: some View {
        VStack(spacing: 20) {
            Spacer()
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(PocketPalette.accent, lineWidth: 3)
                .frame(width: 246, height: 246)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            Text("对准电脑端 PocketCrew 配对二维码")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.black.opacity(0.62), in: Capsule())
            Spacer()
        }
        .padding()
        .allowsHitTesting(false)
    }

    private func cameraUnavailableView(message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "qrcode.viewfinder")
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
            Text("无法打开相机")
                .font(.headline)
                .foregroundStyle(.white)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            HStack(spacing: 12) {
                Button("粘贴剪贴板配对") {
                    pasteFromClipboard()
                }
                .buttonStyle(.borderedProminent)
                .tint(PocketPalette.accent)

                Button("关闭") { dismiss() }
                    .buttonStyle(.bordered)
                    .tint(.white)
            }
        }
    }

    private func pasteFromClipboard() {
        let raw = UIPasteboard.general.string ?? ""
        dismiss()
        onScanned(raw)
    }
}

private struct QRCodeCameraPreview: UIViewControllerRepresentable {
    let onCodeScanned: (String) -> Void
    let onError: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerViewController {
        let controller = ScannerViewController()
        controller.onCodeScanned = onCodeScanned
        controller.onError = onError
        return controller
    }

    func updateUIViewController(_ uiViewController: ScannerViewController, context: Context) {
        uiViewController.onCodeScanned = onCodeScanned
        uiViewController.onError = onError
    }

    final class ScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        var onCodeScanned: ((String) -> Void)?
        var onError: ((String) -> Void)?

        private let session = AVCaptureSession()
        private let sessionQueue = DispatchQueue(label: "app.pocketcrew.qr-scanner")
        private var previewLayer: AVCaptureVideoPreviewLayer?
        private var didEmitCode = false

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black

            let preview = AVCaptureVideoPreviewLayer(session: session)
            preview.videoGravity = .resizeAspectFill
            preview.frame = view.bounds
            view.layer.addSublayer(preview)
            previewLayer = preview

            sessionQueue.async { [weak self] in
                self?.configureAndStartSession()
            }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            previewLayer?.frame = view.bounds
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            sessionQueue.async { [weak self] in
                if self?.session.isRunning == true {
                    self?.session.stopRunning()
                }
            }
        }

        private func configureAndStartSession() {
            guard let device = AVCaptureDevice.default(for: .video) else {
                DispatchQueue.main.async { self.onError?("此设备没有可用后置摄像头（模拟器请使用「粘贴配对码」）。") }
                return
            }

            do {
                let input = try AVCaptureDeviceInput(device: device)
                guard session.canAddInput(input) else {
                    DispatchQueue.main.async { self.onError?("无法初始化摄像头输入流。") }
                    return
                }
                session.addInput(input)

                let output = AVCaptureMetadataOutput()
                guard session.canAddOutput(output) else {
                    DispatchQueue.main.async { self.onError?("无法初始化二维码识别器。") }
                    return
                }
                session.addOutput(output)
                output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
                output.metadataObjectTypes = [.qr]

                session.startRunning()
            } catch {
                DispatchQueue.main.async {
                    self.onError?("启动相机失败：\(error.localizedDescription)")
                }
            }
        }

        func metadataOutput(
            _ output: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard !didEmitCode,
                  let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
                  let value = readable.stringValue,
                  !value.isEmpty else {
                return
            }
            didEmitCode = true
            sessionQueue.async { [weak self] in
                self?.session.stopRunning()
            }
            onCodeScanned?(value)
        }
    }
}
