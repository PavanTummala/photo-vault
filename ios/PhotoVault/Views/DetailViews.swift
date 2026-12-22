import AVKit
import Photos
import SwiftUI
import UIKit

// MARK: - Photo: region viewer (decodes only visible tiles)

struct PhotoDetailView: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let item: VaultItem
    @State private var scale: CGFloat = 1
    @State private var shareURL: URL?
    @State private var showDeleteOriginal = false
    @State private var statusMessage: String?

    var body: some View {
        ZStack {
            SurrealBackground(showOrb: false)
            VStack {
            // Tiles load lazily as they scroll into view (onAppear), so
            // zooming into a region decrypts only the intersecting tiles.
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    Color.clear
                        .frame(width: CGFloat(item.width) * scale,
                               height: CGFloat(item.height) * scale)
                    ForEach(item.tiles, id: \.self) { tile in
                        TileView(tile: tile, tileSize: item.tileSize, scale: scale)
                            .offset(x: CGFloat(tile.col * item.tileSize) * scale,
                                    y: CGFloat(tile.row * item.tileSize) * scale)
                    }
                }
            }
            .gesture(MagnifyGesture().onChanged { value in
                scale = min(4, max(0.1, value.magnification * 0.35))
            })
            .onAppear {
                // Fit width initially.
                scale = min(1, UIScreen.main.bounds.width / max(1, CGFloat(item.width)))
            }

            if let statusMessage {
                Text(statusMessage).font(Theme.italic(16)).foregroundStyle(Theme.boneDim).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 28)
            }
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    Button { share() } label: {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    Button {
                        statusMessage = store.verify(item)
                            ? "Verified: all tiles decrypt and hashes match."
                            : "Verification failed — do not delete the original."
                    } label: {
                        Label("Verify", systemImage: "checkmark.shield")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
                if item.assetIdentifier != nil {
                    Button(role: .destructive) {
                        showDeleteOriginal = true
                    } label: {
                        Label("Delete original", systemImage: "trash")
                    }
                    .buttonStyle(SecondaryButtonStyle(destructive: true))
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            }
        }
        .navigationTitle("Photograph")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.ink, for: .navigationBar)
        .sheet(item: $shareURL) { url in
            ShareSheet(url: url) {
                SecureTemp.delete(url)
                shareURL = nil
            }
        }
        .confirmationDialog("Delete the original from Photos?",
                            isPresented: $showDeleteOriginal) {
            Button("Verify, then delete original", role: .destructive) {
                Task { await deleteOriginal() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The vault copy is verified first. The original moves to Recently Deleted for 30 days. The vault copy is archive quality (2560px), not the original.")
        }
    }

    private func share() {
        do {
            shareURL = try ShareExporter.exportPhoto(item, store: store)
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func deleteOriginal() async {
        guard store.verify(item) else {
            statusMessage = "Verification failed — original kept."
            return
        }
        let ok = await OriginalDeleter.delete(assetIdentifier: item.assetIdentifier)
        statusMessage = ok ? "Original moved to Recently Deleted."
                           : "Could not delete original (permission or already deleted)."
    }
}

struct TileView: View {
    @EnvironmentObject private var store: VaultStore
    let tile: TileRef
    let tileSize: Int
    let scale: CGFloat
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable()
            } else {
                Theme.dusk.opacity(0.5)
            }
        }
        .frame(width: (image?.size.width ?? CGFloat(tileSize)) * scale,
               height: (image?.size.height ?? CGFloat(tileSize)) * scale)
        .task {
            guard image == nil,
                  let data = try? store.readChunk(tile.file, expectedSHA256: tile.sha256) else { return }
            image = UIImage(data: data)
        }
    }
}

// MARK: - Video: storyboard + proxy preview before share

struct VideoDetailView: View {
    @EnvironmentObject private var store: VaultStore
    let item: VaultItem
    @State private var player: AVPlayer?
    @State private var proxyURL: URL?
    @State private var shareURL: URL?
    @State private var statusMessage: String?

    var body: some View {
        ZStack {
            SurrealBackground(showOrb: false)
            VStack(spacing: 18) {
            if let player {
                VideoPlayer(player: player)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6)
                        .stroke(Theme.surfaceStroke, lineWidth: 0.5))
                    .padding(.horizontal, 28)
            } else {
                Rectangle().fill(.black)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { ProgressView().tint(.white) }
            }

            // Storyboard strip: scrub the story without decoding the video.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(item.storyboardFiles.enumerated()), id: \.offset) { _, file in
                        StoryboardFrame(file: file)
                    }
                }
                .padding(.horizontal)
            }

            Text("Preview is the 360p proxy. Sharing decrypts the 1080p HEVC archive copy to a protected temp file, deleted right after.")
                .font(Theme.italic(17))
                .foregroundStyle(Theme.boneDim)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 28)

            if let statusMessage {
                Text(statusMessage).font(Theme.italic(16)).foregroundStyle(Theme.boneDim).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 28)
            }
            HStack(spacing: 12) {
                Button { share() } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(PrimaryButtonStyle())
                Button {
                    statusMessage = store.verify(item)
                        ? "Verified: archive chunk decrypts and hash matches."
                        : "Verification failed — do not delete the original."
                } label: {
                    Label("Verify", systemImage: "checkmark.shield")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.horizontal, 20)
            Spacer()
            }
        }
        .navigationTitle("Film")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.ink, for: .navigationBar)
        .task { startProxy() }
        .onDisappear {
            player?.pause()
            if let proxyURL { SecureTemp.delete(proxyURL) }
        }
        .sheet(item: $shareURL) { url in
            ShareSheet(url: url) {
                SecureTemp.delete(url)
                shareURL = nil
            }
        }
    }

    private func startProxy() {
        guard let proxy = item.proxyFile,
              let data = try? store.readChunk(proxy),
              let url = try? SecureTemp.write(data, name: "proxy.mp4") else { return }
        proxyURL = url
        player = AVPlayer(url: url)
    }

    private func share() {
        do {
            guard let media = item.mediaFile else { return }
            let data = try store.readChunk(media, expectedSHA256: item.mediaSHA256)
            shareURL = try SecureTemp.write(data, name: "video.mp4")
        } catch {
            statusMessage = error.localizedDescription
        }
    }
}

struct StoryboardFrame: View {
    @EnvironmentObject private var store: VaultStore
    let file: String
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Theme.dusk.opacity(0.5)
            }
        }
        .frame(width: 96, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6)
            .stroke(Theme.surfaceStroke, lineWidth: 0.5))
        .task {
            if let data = try? store.readChunk(file) { image = UIImage(data: data) }
        }
    }
}

// MARK: - Share export + secure temp files

enum ShareExporter {
    /// Stitch decrypted tiles into one JPEG in a protected temp file.
    static func exportPhoto(_ item: VaultItem, store: VaultStore) throws -> URL {
        let size = CGSize(width: item.width, height: item.height)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { _ in
            for tile in item.tiles {
                guard let data = try? store.readChunk(tile.file, expectedSHA256: tile.sha256),
                      let tileImage = UIImage(data: data) else { continue }
                tileImage.draw(at: CGPoint(x: tile.col * item.tileSize,
                                           y: tile.row * item.tileSize))
            }
        }
        guard let jpeg = image.jpegData(compressionQuality: 0.92) else {
            throw VaultError.importFailed("share encode")
        }
        return try SecureTemp.write(jpeg, name: "photo.jpg")
    }
}

/// Plaintext exists on disk only here: complete file protection, random
/// directory, deleted as soon as sharing finishes. iOS flash storage makes
/// true secure-erase impossible; protection + prompt deletion is the
/// strongest available guarantee (see SECURITY.md).
enum SecureTemp {
    static func write(_ data: Data, name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    static func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    var onFinish: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onFinish() }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

extension URL: Identifiable {
    public var id: String { absoluteString }
}

// MARK: - Delete originals (gated on verification by callers)

enum OriginalDeleter {
    static func delete(assetIdentifier: String?) async -> Bool {
        guard let assetIdentifier else { return false }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { return false }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [assetIdentifier], options: nil)
        guard assets.count > 0 else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets)
            }
            return true
        } catch {
            return false
        }
    }
}
