import AVFoundation
import SwiftUI
import VisionKit

struct ScanTriggerControls: View {
    let isBusy: Bool
    let progressTitle: String
    let scanTitle: String
    let photoTitle: String
    let onCamera: () -> Void
    let onPhotoLibrary: () -> Void

    var body: some View {
        let hasCamera = UIImagePickerController.isSourceTypeAvailable(.camera)
        HStack {
            if isBusy {
                ProgressView(progressTitle)
            } else {
                Button(scanTitle, systemImage: "viewfinder") {
                    if hasCamera { onCamera() } else { onPhotoLibrary() }
                }
                if hasCamera {
                    Spacer()
                    Button(photoTitle, systemImage: "photo", action: onPhotoLibrary)
                        .labelStyle(.iconOnly)
                }
            }
        }
        .buttonStyle(.borderless)
    }
}

private struct ManualScanCamera: UIViewControllerRepresentable {
    let onComplete: (Data?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            camera.sourceType = .camera
        }
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ camera: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onComplete: onComplete) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onComplete: (Data?) -> Void

        init(onComplete: @escaping (Data?) -> Void) {
            self.onComplete = onComplete
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onComplete(nil)
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onComplete((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.95))
        }
    }
}

enum DisplayScanMode {
    case pump, trip

    var prompt: String {
        switch self {
        case .pump: "Frame the sale and gallons"
        case .trip: "Frame the trip label and distance"
        }
    }

}

// Keep the original bounds while tracking so gradual camera movement resets the timer.
struct DisplayScanLock {
    private(set) var anchor: CGRect?
    private(set) var visible = false
    private(set) var generation = 0
    private var missingSince: TimeInterval?

    mutating func update(boxes: [CGRect], now: TimeInterval) {
        if let missingSince, now - missingSince > 0.3 { anchor = nil }
        visible = !boxes.isEmpty
        guard visible else {
            if missingSince == nil { missingSince = now }
            return
        }
        missingSince = nil
        if let anchor, boxes.contains(where: { box in
            let overlap = anchor.intersection(box)
            guard !overlap.isNull else { return false }
            let intersection = overlap.width * overlap.height
            return intersection >= 0.55 * (anchor.width * anchor.height + box.width * box.height - intersection)
        }) { return }
        generation += 1
        anchor = boxes.max { $0.width * $0.height < $1.width * $1.height }
    }
}

struct LiveScanCamera: View {
    let mode: DisplayScanMode
    let onComplete: (Data?) -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var scanner: DataScannerViewController?
    @State private var lock = DisplayScanLock()
    @State private var capturing = false
    @State private var finished = false
    @State private var manual = false
    @State private var denied = false

    var body: some View {
        Group {
            if manual {
                ManualScanCamera(onComplete: finish).ignoresSafeArea()
            } else {
                ZStack {
                    Color.black.ignoresSafeArea()
                    if let scanner { CameraPreview(scanner: scanner).ignoresSafeArea() }
                    LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 170)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    VStack {
                        HStack {
                            Button("Cancel") { finish(nil) }
                            Spacer()
                        }
                        Spacer()
                        if denied {
                            Text("Allow camera access in Settings to scan a display.")
                        } else {
                            Text(capturing ? "Capturing…" : lock.visible ? "Hold steady…" : mode.prompt)
                            Button("Capture now", systemImage: "camera") {
                                if let scanner { Task { await capture(scanner) } }
                            }
                            .disabled(scanner == nil || capturing)
                        }
                    }
                    .font(.headline)
                    .foregroundStyle(.white)
                    .buttonStyle(.bordered)
                    .padding()
                }
                .task(id: scenePhase) {
                    guard scenePhase == .active, !finished, !manual else { return }
                    let allowed = await AVCaptureDevice.requestAccess(for: .video)
                    guard !Task.isCancelled, !finished else { return }
                    denied = !allowed
                    guard allowed else { return }
                    guard DataScannerViewController.isSupported, DataScannerViewController.isAvailable else {
                        switchToManual()
                        return
                    }
                    scanner = DataScannerViewController(recognizedDataTypes: [.text(languages: ["en-US"])],
                        qualityLevel: .balanced, recognizesMultipleItems: true, isHighFrameRateTrackingEnabled: true,
                        isGuidanceEnabled: false, isHighlightingEnabled: false)
                }
                .task(id: scanner) {
                    guard let scanner else { return }
                    await track(scanner)
                }
                .task(id: lock.generation) {
                    guard let anchor = lock.anchor, let scanner else { return }
                    do {
                        try await Task.sleep(for: .seconds(1.2))
                        // Let a briefly missing box return without capturing an empty frame.
                        if !lock.visible { try await Task.sleep(for: .milliseconds(310)) }
                    } catch { return }
                    guard lock.visible, lock.anchor == anchor, scenePhase == .active else { return }
                    await capture(scanner)
                }
                .onChange(of: scenePhase) {
                    if scenePhase != .active { stop() }
                }
            }
        }
        .onDisappear { stop() }
    }

    @MainActor private func track(_ scanner: DataScannerViewController) async {
        let outlines = CAShapeLayer()
        outlines.strokeColor = UIColor.systemTeal.cgColor
        outlines.fillColor = UIColor.systemTeal.withAlphaComponent(0.12).cgColor
        outlines.lineWidth = 2
        scanner.overlayContainerView.layer.addSublayer(outlines)
        defer { outlines.removeFromSuperlayer(); scanner.stopScanning() }
        do { try scanner.startScanning() } catch { switchToManual(); return }
        for await items in scanner.recognizedItems {
            guard !Task.isCancelled, !finished else { return }
            let path = UIBezierPath()
            var boxes: [CGRect] = []
            for case .text(let text) in items {
                guard text.transcript.contains(where: \.isNumber) else { continue }
                let box = text.bounds
                let outline = UIBezierPath()
                outline.move(to: box.topLeft)
                outline.addLine(to: box.topRight)
                outline.addLine(to: box.bottomRight)
                outline.addLine(to: box.bottomLeft)
                outline.close()
                path.append(outline)
                if !outline.bounds.isEmpty { boxes.append(outline.bounds) }
            }
            outlines.path = path.cgPath
            lock.update(boxes: boxes, now: ProcessInfo.processInfo.systemUptime)
        }
    }

    @MainActor private func capture(_ device: DataScannerViewController) async {
        guard !capturing, !finished, scanner === device, device.isScanning else { return }
        capturing = true
        defer { capturing = false }
        do {
            let photo = try await device.capturePhoto()
            guard scanner === device, !finished else { return }
            guard let data = photo.jpegData(compressionQuality: 0.95) else { switchToManual(); return }
            finish(data)
        } catch {
            if scanner === device && !finished { switchToManual() }
        }
    }

    private func switchToManual() {
        stop()
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            manual = true
        } else {
            finish(nil)
        }
    }

    private func stop() {
        scanner?.stopScanning()
        scanner = nil
        lock = DisplayScanLock()
    }

    private func finish(_ data: Data?) {
        guard !finished else { return }
        finished = true
        stop()
        onComplete(data)
    }
}

private struct CameraPreview: UIViewControllerRepresentable {
    let scanner: DataScannerViewController
    func makeUIViewController(context: Context) -> DataScannerViewController { scanner }
    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}
}
