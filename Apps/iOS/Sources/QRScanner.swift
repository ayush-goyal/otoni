import SwiftUI
import VisionKit
import OtoniCore

/// Scans the pairing QR code shown by C3 on the Mac, inside the app. The link never leaves C3,
/// so no other app can intercept it and no extra confirmation is needed.
struct QRScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    var onScan: (URL) -> Void

    private var available: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    var body: some View {
        ZStack(alignment: .top) {
            if available {
                ScannerView { url in
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    dismiss()
                    onScan(url)
                }
                .ignoresSafeArea()
            } else {
                Color.black.ignoresSafeArea()
                VStack(spacing: 10) {
                    Image(systemName: "camera.fill").font(.largeTitle)
                    Text(DataScannerViewController.isSupported ? "Allow camera access in Settings to scan." : "This device can't scan QR codes.")
                        .multilineTextAlignment(.center)
                    Text("You can still pair with the link instead.")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.7))
                }
                .foregroundStyle(.white)
                .padding(32)
                .frame(maxHeight: .infinity)
            }
            HStack {
                Text("Scan the QR code on your Mac")
                    .font(.rounded(.headline))
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Close")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .shadow(radius: 6)
        }
    }
}

private struct ScannerView: UIViewControllerRepresentable {
    var onScan: (URL) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .fast,
            isHighlightingEnabled: true
        )
        vc.delegate = context.coordinator
        try? vc.startScanning()
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ vc: DataScannerViewController, coordinator: Coordinator) {
        vc.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let onScan: (URL) -> Void
        private var done = false
        init(onScan: @escaping (URL) -> Void) { self.onScan = onScan }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for case .barcode(let code) in items {
                // Only C3 pairing codes; anything else is ignored and scanning continues.
                guard let text = code.payloadStringValue, let url = URL(string: text),
                      PairingInvite(url: url) != nil else { continue }
                done = true
                scanner.stopScanning()
                onScan(url)
                return
            }
        }
    }
}

extension View {
    /// Presents the scanner; a scanned code pairs straight away (it came from inside the app).
    func pairingScanner(isPresented: Binding<Bool>, model: AppModel) -> some View {
        fullScreenCover(isPresented: isPresented) {
            QRScannerSheet { url in model.handle(url: url) }
        }
    }
}

@preconcurrency import AVFoundation
import CoreImage

/// A separate, explicit camera session. Never resume capture automatically.
struct CameraShare: View {
    @ObservedObject var connection: HostConnection
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var capture = CameraFeed()
    @State private var preview: UIImage?
    @State private var failed = false
    @State private var running = false

    var body: some View {
        VStack(spacing: 18) {
            Text("Camera → \(connection.host.name)").font(.headline)
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit()
            } else if failed {
                Text("Camera unavailable. Check camera access in Settings.")
            } else { ProgressView() }
            Text("Visible on the Mac and to apps that can see its screen.").font(.footnote)
            Button("Stop sharing", role: .destructive) { stop() }.buttonStyle(.borderedProminent)
        }
        .padding()
        .task {
            guard await AVCaptureDevice.requestAccess(for: .video) else { failed = true; return }
            guard !Task.isCancelled, phase == .active, connection.phase == .streaming else { dismiss(); return }
            running = true
            capture.start { data in
                guard running else { return }
                guard let data else { failed = true; return }
                preview = UIImage(data: data)
                connection.sendCamera(data)
            }
        }
        .onChange(of: phase) { _, state in if state != .active { stop() } }
        .onChange(of: connection.phase) { _, state in if state != .streaming { stop() } }
        .onDisappear { finish() }
    }

    private func stop() { finish(); dismiss() }
    private func finish() {
        running = false
        capture.stop()
        connection.sendCamera(nil)
    }
}

private final class CameraFeed: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "c3.phone.camera")
    private let session = AVCaptureSession()
    private let context = CIContext()
    private var deliver: (@MainActor (Data?) -> Void)?
    private var last = 0.0

    func start(_ callback: @escaping @MainActor (Data?) -> Void) {
        queue.async { [self] in
            let output = AVCaptureVideoDataOutput()
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
                DispatchQueue.main.async { callback(nil) }
                return
            }
            session.sessionPreset = .vga640x480
            session.addInput(input)
            guard session.canAddOutput(output) else { DispatchQueue.main.async { callback(nil) }; return }
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            session.addOutput(output)
            deliver = callback
            session.startRunning()
        }
    }

    func stop() {
        queue.async { [self] in deliver = nil; session.stopRunning() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - last >= 0.25, let deliver, let buffer = sampleBuffer.imageBuffer else { return }
        last = now
        let image = CIImage(cvPixelBuffer: buffer).oriented(.right)
        guard let data = context.jpegRepresentation(of: image, colorSpace: CGColorSpaceCreateDeviceRGB(),
                    options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.55]),
              data.count <= 128 * 1024 else { return }
        DispatchQueue.main.async { deliver(data) }
    }
}
