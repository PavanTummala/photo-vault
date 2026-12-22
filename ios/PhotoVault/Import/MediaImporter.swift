import AVFoundation
import Foundation
import ImageIO
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Imports picked photos/videos into the encrypted vault.
///
/// Photos: capped at 2560px, stored as 640px HEIC tiles (the tiles are the
/// archive — region viewing decodes only intersecting tiles), encrypted
/// thumbnail, face embeddings extracted before compression.
/// Videos: HEVC 1080p archive chunk + 360p proxy + storyboard frames,
/// all encrypted. Temporary plaintext files use complete file protection
/// and are deleted immediately after encryption.
@MainActor
final class MediaImporter: ObservableObject {
    @Published var isImporting = false
    @Published var progressText = ""

    private let store: VaultStore
    init(store: VaultStore) { self.store = store }

    func importItems(_ picked: [PhotosPickerItem]) async {
        isImporting = true
        defer { isImporting = false; progressText = "" }
        for (index, item) in picked.enumerated() {
            progressText = "Importing \(index + 1) of \(picked.count)…"
            do {
                if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                    try await importVideo(item)
                } else {
                    try await importPhoto(item)
                }
            } catch {
                store.lastError = error.localizedDescription
            }
        }
    }

    // MARK: - Photos

    private func importPhoto(_ picked: PhotosPickerItem) async throws {
        guard let data = try await picked.loadTransferable(type: Data.self),
              data.count <= 100_000_000, // input hardening: reject absurd files
              let image = UIImage(data: data) else {
            throw VaultError.importFailed("could not load photo")
        }
        let capped = image.resized(maxEdge: 2560)
        guard let cgImage = capped.cgImage else { throw VaultError.importFailed("decode") }

        let tileSize = 640
        let cols = Int(ceil(Double(cgImage.width) / Double(tileSize)))
        let rows = Int(ceil(Double(cgImage.height) / Double(tileSize)))
        var tiles: [TileRef] = []
        var vaultBytes = 0
        for row in 0..<rows {
            for col in 0..<cols {
                let rect = CGRect(x: col * tileSize, y: row * tileSize,
                                  width: min(tileSize, cgImage.width - col * tileSize),
                                  height: min(tileSize, cgImage.height - row * tileSize))
                guard let tileImage = cgImage.cropping(to: rect),
                      let heic = Self.encodeHEIC(tileImage, quality: 0.8) else { continue }
                let stored = try store.storeChunk(heic)
                tiles.append(TileRef(row: row, col: col, file: stored.file, sha256: stored.sha256))
                vaultBytes += heic.count
            }
        }
        guard !tiles.isEmpty else { throw VaultError.importFailed("tiling") }

        let thumb = capped.resized(maxEdge: 320)
        let thumbData = thumb.jpegData(compressionQuality: 0.7) ?? Data()
        let thumbStored = try store.storeChunk(thumbData)

        let semantic = SemanticIndexer.index(capped.resized(maxEdge: 1024))
        let asset = Self.asset(for: picked)
        let item = VaultItem(
            id: UUID(), kind: .photo,
            name: picked.itemIdentifier ?? "Photo",
            createdAt: asset?.creationDate ?? Date(),
            width: cgImage.width, height: cgImage.height,
            originalBytes: data.count, vaultBytes: vaultBytes,
            thumbFile: thumbStored.file,
            tiles: tiles, tileSize: tileSize,
            faceEmbeddings: FaceSearch.embeddings(in: capped),
            assetIdentifier: picked.itemIdentifier,
            isScreenshot: asset?.mediaSubtypes.contains(.photoScreenshot),
            semanticLabels: semantic.labels, ocrText: semantic.ocrText
        )
        store.add(item)
    }

    /// Source asset metadata (creation date, screenshot subtype) for
    /// search filters. Read-only; no location is stored.
    private static func asset(for picked: PhotosPickerItem) -> PHAsset? {
        guard let id = picked.itemIdentifier else { return nil }
        return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    static func encodeHEIC(_ image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.heic.identifier as CFString, 1, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    // MARK: - Videos

    private func importVideo(_ picked: PhotosPickerItem) async throws {
        guard let data = try await picked.loadTransferable(type: Data.self),
              data.count <= 2_000_000_000 else {
            throw VaultError.importFailed("could not load video")
        }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sourceURL = tempDir.appendingPathComponent("source.mov")
        #if targetEnvironment(macCatalyst)
        try data.write(to: sourceURL, options: [.atomic])
        #else
        try data.write(to: sourceURL, options: [.completeFileProtection])
        #endif
        let asset = AVURLAsset(url: sourceURL)
        let duration = try await asset.load(.duration).seconds
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let naturalSize = try await tracks.first?.load(.naturalSize) ?? .zero

        // Archive: HEVC 1080p. Proxy: 360p for preview before sending.
        let mainURL = tempDir.appendingPathComponent("main.mp4")
        try await export(asset, preset: AVAssetExportPresetHEVC1920x1080, to: mainURL)
        let proxyURL = tempDir.appendingPathComponent("proxy.mp4")
        try await export(asset, preset: AVAssetExportPreset640x480, to: proxyURL)

        let mainData = try Data(contentsOf: mainURL)
        let mediaStored = try store.storeChunk(mainData)
        let proxyStored = try store.storeChunk(try Data(contentsOf: proxyURL))

        // Storyboard: one frame per second (max 30), encrypted.
        var storyboard: [String] = []
        var faceEmbeddings: [[Float]] = []
        var semanticFrames: [SemanticIndexer.Result] = []
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 320, height: 320)
        let frameCount = max(1, min(30, Int(duration)))
        for second in 0..<frameCount {
            let time = CMTime(seconds: Double(second), preferredTimescale: 600)
            guard let frame = try? generator.copyCGImage(at: time, actualTime: nil) else { continue }
            let image = UIImage(cgImage: frame)
            if let jpeg = image.jpegData(compressionQuality: 0.6) {
                storyboard.append(try store.storeChunk(jpeg).file)
            }
            faceEmbeddings.append(contentsOf: FaceSearch.embeddings(in: image))
            if semanticFrames.count < 6 { semanticFrames.append(SemanticIndexer.index(image)) }
        }

        let semantic = SemanticIndexer.merge(semanticFrames)
        let poster = storyboard.first ?? ""
        let item = VaultItem(
            id: UUID(), kind: .video,
            name: picked.itemIdentifier ?? "Video",
            createdAt: Self.asset(for: picked)?.creationDate ?? Date(),
            width: Int(naturalSize.width), height: Int(naturalSize.height),
            originalBytes: data.count, vaultBytes: mainData.count,
            thumbFile: poster,
            mediaFile: mediaStored.file, mediaSHA256: mediaStored.sha256,
            proxyFile: proxyStored.file, storyboardFiles: storyboard,
            duration: duration,
            faceEmbeddings: faceEmbeddings,
            assetIdentifier: picked.itemIdentifier,
            semanticLabels: semantic.labels, ocrText: semantic.ocrText
        )
        store.add(item)
    }

    private func export(_ asset: AVAsset, preset: String, to url: URL) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw VaultError.importFailed("export session")
        }
        session.outputURL = url
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = false
        await withCheckedContinuation { continuation in
            session.exportAsynchronously { continuation.resume() }
        }
        if session.status != .completed {
            throw VaultError.importFailed(session.error?.localizedDescription ?? "export")
        }
        #if !targetEnvironment(macCatalyst)
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        #endif
    }
}

extension UIImage {
    func resized(maxEdge: CGFloat) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > maxEdge else { return self }
        let scale = maxEdge / longest
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: newSize)
        return renderer.image { _ in draw(in: CGRect(origin: .zero, size: newSize)) }
    }
}
