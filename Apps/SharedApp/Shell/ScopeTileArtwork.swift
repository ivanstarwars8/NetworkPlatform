#if os(iOS)
import CoreTransferable
import Foundation
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

extension View {
    /// Apply to a sized tile before clipping. Decorative content never contributes to its layout.
    func scopeTileArtwork(_ asset: String, enabled: Bool, hero: Bool = false) -> some View {
        modifier(ScopeTileArtwork(asset: asset, enabled: enabled, hero: hero))
    }
}

private struct ScopeTileArtwork: ViewModifier {
    let asset: String
    let enabled: Bool
    let hero: Bool

    @AppStorage("scope.photoTiles") private var displayPhotos = true
    @State private var custom: UIImage?
    @State private var hasFile = false
    @State private var pickerVisible = false
    @State private var selection: PhotosPickerItem?
    @State private var busy = false
    @State private var failure: ArtworkFailure?

    func body(content: Content) -> some View {
        content
            .background {
                ScopeGlass(name: asset)
                    .overlay {
                        if enabled, let custom {
                            GeometryReader { proxy in
                                Image(uiImage: custom).resizable().scaledToFill()
                                    .frame(width: proxy.size.width, height: proxy.size.height)
                                    .clipped()
                                    .overlay(shade)
                            }
                        }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .clipShape(RoundedRectangle(cornerRadius: hero ? 29 : 21, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: hero ? 29 : 21, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.32), .white.opacity(0.06),
                                                        .white.opacity(0.09), .white.opacity(0.23)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .contextMenu { commands }
            .accessibilityActions { commands }
            .overlay(alignment: .topTrailing) {
                if busy {
                    ProgressView().tint(.white).controlSize(.small)
                        .padding(8).background(.black.opacity(0.7), in: Circle()).padding(6)
                        .accessibilityLabel("Подготовка фото")
                        .allowsHitTesting(false)
                }
            }
            .photosPicker(isPresented: $pickerVisible, selection: $selection,
                          matching: .images, preferredItemEncoding: .current)
            .onChange(of: selection) { _, item in
                guard let item, !busy else { return }
                selection = nil
                busy = true
                Task { await replace(with: item) }
            }
            .task(id: asset) { await restore() }
            .alert("Фото плитки", isPresented: Binding(
                get: { failure != nil }, set: { if !$0 { failure = nil } }
            )) {
                Button("Закрыть", role: .cancel) { failure = nil }
            } message: {
                if failure == .image {
                    Text("Не удалось открыть выбранное фото. Попробуйте другое изображение.")
                } else {
                    Text("Не удалось сохранить изменения. Проверьте свободное место и повторите попытку.")
                }
            }
    }

    private var shade: LinearGradient {
        if hero {
            return LinearGradient(stops: [
                .init(color: .black.opacity(0.80), location: 0),
                .init(color: .black.opacity(0.04), location: 0.60),
                .init(color: .black.opacity(0.28), location: 1)
            ], startPoint: .leading, endPoint: .trailing)
        }
        return LinearGradient(stops: [
            .init(color: .black.opacity(0.24), location: 0),
            .init(color: .black.opacity(0.05), location: 0.46),
            .init(color: .black.opacity(0.88), location: 1)
        ], startPoint: .top, endPoint: .bottom)
    }

    @ViewBuilder private var commands: some View {
        if !busy {
            Button("Выбрать фото", systemImage: "photo.on.rectangle") { pickerVisible = true }
            if hasFile {
                Button("Вернуть исходное фото", systemImage: "arrow.counterclockwise") {
                    busy = true
                    Task { await reset() }
                }
            }
        }
    }

    @MainActor private func restore() async {
        guard !busy else { return }
        let stored = await TileFiles.shared.read(asset)
        guard !busy, !Task.isCancelled else { return }
        hasFile = stored.exists
        custom = stored.bytes.flatMap { UIImage(data: $0) }
    }

    @MainActor private func replace(with item: PhotosPickerItem) async {
        defer { busy = false }
        do {
            // PhotosPicker grants access to the selected item only. No library enumeration.
            guard let preview = try await item.loadTransferable(type: TilePreview.self),
                  let image = UIImage(data: preview.jpeg) else { throw ArtworkFailure.image }
            do {
                try await TileFiles.shared.write(preview.jpeg, for: asset)
                hasFile = true
                custom = image
                displayPhotos = true
            } catch {
                failure = .storage
            }
        } catch is CancellationError {
            return
        } catch {
            failure = .image
        }
    }

    @MainActor private func reset() async {
        defer { busy = false }
        do {
            try await TileFiles.shared.remove(asset)
            hasFile = false
            custom = nil
        } catch {
            failure = .storage
        }
    }
}

private enum ArtworkFailure: Error { case image, storage }

/// Consume the temporary provider file during transfer. ImageIO applies EXIF orientation and
/// decodes at thumbnail size. Only a fresh JPEG of those pixels survives, without source metadata.
private struct TilePreview: Transferable {
    let jpeg: Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { file in
            try Task.checkCancellation()
            return try TilePreview(jpeg: thumbnail(file.file))
        }
    }

    private static func thumbnail(_ url: URL) throws -> Data {
        guard let source = CGImageSourceCreateWithURL(url as CFURL,
            [kCGImageSourceShouldCache: false] as CFDictionary) else { throw ArtworkFailure.image }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1440,
            kCGImageSourceShouldCacheImmediately: true
        ]
        let buffer = NSMutableData()
        guard let pixels = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(
                buffer, UTType.jpeg.identifier as CFString, 1, nil
              ) else { throw ArtworkFailure.image }
        CGImageDestinationAddImage(destination, pixels,
            [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ArtworkFailure.image }
        return buffer as Data
    }
}

/// Isolated from profile exports, App Groups, the widget and the system backup.
private actor TileFiles {
    static let shared = TileFiles()

    private func url(_ asset: String, creating: Bool = false) throws -> URL {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: creating)
        var folder = root.appendingPathComponent("ScopeTilePhotos", isDirectory: true)
        if creating {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try folder.setResourceValues(flags)
        }
        let name = Data(asset.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
        return folder.appendingPathComponent(name + ".jpg")
    }

    func read(_ asset: String) -> (exists: Bool, bytes: Data?) {
        guard let file = try? url(asset), FileManager.default.fileExists(atPath: file.path) else {
            return (false, nil)
        }
        return (true, try? Data(contentsOf: file))
    }

    func write(_ data: Data, for asset: String) throws {
        try data.write(to: url(asset, creating: true), options: [.atomic, .completeFileProtection])
    }

    func remove(_ asset: String) throws {
        let file = try url(asset)
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }
}
#endif
