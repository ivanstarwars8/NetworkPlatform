#if os(iOS)
import AVFoundation
import SwiftUI
import Vision
import VisionKit

/// Camera frames never leave the device. Callers review scanned text before networking.
struct ScopeQRScanner: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var ready = false
    @State private var message: String?
    @State private var denied = false
    let onCode: (String) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if let message {
                    ContentUnavailableView {
                        Label("Камера недоступна", systemImage: "camera.fill")
                    } description: {
                        Text(message)
                    } actions: {
                        if denied, let settings = URL(string: UIApplication.openSettingsURLString) {
                            Button("Открыть настройки") { openURL(settings) }
                        }
                    }
                } else if ready {
                    ScopeLiveCamera(onCode: { value in
                        onCode(value)
                        dismiss()
                    }, onFailure: {
                        message = "Камера занята. Попробуйте ещё раз."
                    })
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Сканировать QR-код")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Отмена") { dismiss() } }
        }
        .task {
            guard DataScannerViewController.isSupported else {
                message = "На этом устройстве используйте ввод ссылки вручную."
                return
            }
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                denied = true
                message = "Разрешите доступ к камере для сканирования кода."
                return
            }
            guard DataScannerViewController.isAvailable else {
                message = "Проверьте ограничения камеры на устройстве."
                return
            }
            ready = true
        }
    }
}

private struct ScopeLiveCamera: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onFailure: () -> Void

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let scanner: ScopeLiveCamera
        var finished = false
        init(_ scanner: ScopeLiveCamera) { self.scanner = scanner }

        func dataScanner(_ dataScanner: DataScannerViewController,
                         didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !finished else { return }
            for item in addedItems {
                if case .barcode(let code) = item, let payload = code.payloadStringValue, !payload.isEmpty {
                    finished = true
                    dataScanner.stopScanning()
                    scanner.onCode(payload)
                    return
                }
            }
        }

        func dataScanner(_ dataScanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            guard !finished else { return }
            scanner.onFailure()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                recognizesMultipleItems: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        Task { @MainActor [weak scanner] in
            guard let scanner, scanner.delegate != nil else { return }
            do { try scanner.startScanning() }
            catch { onFailure() }
        }
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.delegate = nil
        controller.stopScanning()
    }
}
#endif
