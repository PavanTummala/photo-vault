import AVKit
import Photos
import SwiftUI
import UIKit

// MARK: - Photo: blurred preview, draw to reveal (explicit decoding)
//
// Decoding is a decision the user makes with a finger, never a side
// effect of browsing: the photo opens fully blurred (thumbnail only),
// drawing a zigzag decrypts/decodes ONLY the tiles under the stroke and
// reveals sharp pixels through a brush mask, and a live meter shows how
// much was decoded. Then the user chooses: share the revealed region,
// decode fully and share, or reset the blur and decode nothing more.

/// Reveals kept for the current search session only: strokes + decoded
/// tiles per photo, in memory, never on disk. Going back to the gallery
/// and re-opening a photo restores exactly what was scratched; gallery
/// thumbnails show the revealed part sharp with a "% revealed" badge,
/// so choosing is easy. Cleared on a new search, Reset blur, or lock
/// (the session object lives in VaultView, which lock removes).
final class RevealSession: ObservableObject {
    struct Reveal {
        var strokes: [[CGPoint]] = []
        var tiles: [TileRef: UIImage] = [:]
        var bytes = 0
    }
    @Published private(set) var reveals: [UUID: Reveal] = [:]

    func reveal(for item: VaultItem) -> Reveal? { reveals[item.id] }
    func store(_ reveal: Reveal, for item: VaultItem) {
        if reveal.tiles.isEmpty { reveals[item.id] = nil }
        else { reveals[item.id] = reveal }
    }
    func reset(_ item: VaultItem) { reveals[item.id] = nil }
    func clearAll() { reveals = [:] }
    func fraction(for item: VaultItem) -> Double {
        guard !item.tiles.isEmpty, let reveal = reveals[item.id] else { return 0 }
        return Double(reveal.tiles.count) / Double(item.tiles.count)
    }
}

struct PhotoDetailView: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var reveals: RevealSession
    let item: VaultItem
    @State private var thumb: UIImage?
    /// Strokes in normalized image coordinates (0...1), so the mask and
    /// tile math survive any display size.
    @State private var strokes: [[CGPoint]] = []
    @State private var currentStroke: [CGPoint] = []
    /// Tiles actually decrypted+decoded so far, and their plaintext bytes.
    @State private var decodedTiles: [TileRef: UIImage] = [:]
    @State private var decodedBytes = 0
    @State private var shareItem: ShareItem?
    @State private var showDeleteOriginal = false
    @State private var statusMessage: String?

    private let brush: CGFloat = 72   // reveal brush diameter, points

    private var allStrokes: [[CGPoint]] {
        currentStroke.isEmpty ? strokes : strokes + [currentStroke]
    }
    private var revealedFraction: Double {
        guard !item.tiles.isEmpty else { return 0 }
        return Double(decodedTiles.count) / Double(item.tiles.count)
    }
    private var hasReveal: Bool { !decodedTiles.isEmpty }

    var body: some View {
        ZStack {
            SurrealBackground(showOrb: false)
            VStack(spacing: 14) {
                Text(hasReveal ? "Scratch more, or share." : "Scratch the blur to reveal.")
                    .font(Theme.italic(17)).foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 28)

                revealCanvas
                    .padding(.horizontal, 20)

                meter

                if let statusMessage {
                    Text(statusMessage).font(Theme.italic(16))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 28)
                }

                VStack(spacing: 12) {
                    HStack(spacing: 12) {
                        Button { shareRegion() } label: {
                            Label("Share revealed region", systemImage: "scribble")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(!hasReveal)
                        .opacity(hasReveal ? 1 : 0.45)
                        Button { resetBlur() } label: {
                            Label("Reset blur", systemImage: "eye.slash")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(!hasReveal)
                        .opacity(hasReveal ? 1 : 0.45)
                    }
                    Button { shareFull() } label: {
                        Label("Decode fully & share", systemImage: "lock.open")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    HStack(spacing: 12) {
                        Button {
                            statusMessage = store.verify(item)
                                ? "Verified: all tiles decrypt and hashes match."
                                : "Verification failed — do not delete the original."
                        } label: {
                            Label("Verify", systemImage: "checkmark.shield")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        if item.assetIdentifier != nil {
                            Button(role: .destructive) {
                                showDeleteOriginal = true
                            } label: {
                                Label("Delete original", systemImage: "trash")
                            }
                            .buttonStyle(SecondaryButtonStyle(destructive: true))
                        }
                    }
                }
                .padding(.horizontal, 20)
                Spacer(minLength: 0)
            }
            .padding(.top, 12)
        }
        .navigationTitle("Photograph")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.paper, for: .navigationBar)
        .task {
            if let data = try? store.readChunk(item.thumbFile) {
                thumb = UIImage(data: data)
            }
            // Restore this session's earlier scratch on this photo.
            if strokes.isEmpty, let saved = reveals.reveal(for: item) {
                strokes = saved.strokes
                decodedTiles = saved.tiles
                decodedBytes = saved.bytes
            }
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(url: item.url) {
                SecureTemp.delete(item.url)
                shareItem = nil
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

    // MARK: Canvas: blurred base, sharp tiles masked by the brush strokes

    private var revealCanvas: some View {
        // Color.clear pins the aspect ratio; GeometryReader overlays it so
        // the canvas gets exact points without over-expanding in the VStack.
        Color.clear
            .aspectRatio(CGFloat(item.width) / max(1, CGFloat(item.height)),
                         contentMode: .fit)
            .overlay {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                // Blurred base: the small thumbnail, frosted. No archive
                // tile has been touched to show this.
                if let thumb {
                    Image(uiImage: thumb).resizable().scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .blur(radius: 26)
                        .scaleEffect(1.12)   // hide blur edge fade
                } else {
                    Theme.dusk.opacity(0.5)
                }
                // Sharp layer: only decoded tiles, visible only where the
                // brush has passed (stroke mask).
                ZStack(alignment: .topLeading) {
                    ForEach(Array(decodedTiles.keys), id: \.self) { tile in
                        if let image = decodedTiles[tile] {
                            Image(uiImage: image).resizable()
                                .frame(width: image.size.width / CGFloat(item.width) * size.width,
                                       height: image.size.height / CGFloat(item.height) * size.height)
                                .offset(x: CGFloat(tile.col * item.tileSize) / CGFloat(item.width) * size.width,
                                        y: CGFloat(tile.row * item.tileSize) / CGFloat(item.height) * size.height)
                        }
                    }
                }
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .mask {
                    Canvas { context, canvasSize in
                        for stroke in allStrokes where stroke.count > 1 {
                            var path = Path()
                            path.move(to: point(stroke[0], in: canvasSize))
                            for p in stroke.dropFirst() {
                                path.addLine(to: point(p, in: canvasSize))
                            }
                            context.stroke(path, with: .color(.white),
                                           style: StrokeStyle(lineWidth: brush,
                                                              lineCap: .round,
                                                              lineJoin: .round))
                        }
                        // A tap (single point) still reveals a brush dot.
                        for stroke in allStrokes where stroke.count == 1 {
                            let c = point(stroke[0], in: canvasSize)
                            context.fill(Path(ellipseIn: CGRect(
                                x: c.x - brush / 2, y: c.y - brush / 2,
                                width: brush, height: brush)), with: .color(.white))
                        }
                    }
                }
                // Sage brush trail so the gesture itself is visible.
                Canvas { context, canvasSize in
                    for stroke in allStrokes where stroke.count > 1 {
                        var path = Path()
                        path.move(to: point(stroke[0], in: canvasSize))
                        for p in stroke.dropFirst() {
                            path.addLine(to: point(p, in: canvasSize))
                        }
                        context.stroke(path, with: .color(Theme.accent.opacity(0.35)),
                                       style: StrokeStyle(lineWidth: 2,
                                                          lineCap: .round,
                                                          lineJoin: .round))
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .stroke(Theme.surfaceStroke, lineWidth: 0.5))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let p = CGPoint(
                            x: min(1, max(0, value.location.x / size.width)),
                            y: min(1, max(0, value.location.y / size.height)))
                        if currentStroke.last.map({ hypot($0.x - p.x, $0.y - p.y) > 0.004 }) ?? true {
                            currentStroke.append(p)
                        }
                        decodeTiles(under: p, canvas: size)
                    }
                    .onEnded { _ in
                        if !currentStroke.isEmpty { strokes.append(currentStroke) }
                        currentStroke = []
                        saveReveal()
                    }
            )
        }
            }
    }

    private func point(_ p: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: p.x * size.width, y: p.y * size.height)
    }

    /// Decrypt+decode only tiles intersecting the brush circle at `p`.
    private func decodeTiles(under p: CGPoint, canvas: CGSize) {
        let rx = (brush / 2) / canvas.width    // brush radius, normalized
        let ry = (brush / 2) / canvas.height
        for tile in item.tiles where decodedTiles[tile] == nil {
            let x0 = CGFloat(tile.col * item.tileSize) / CGFloat(item.width)
            let x1 = CGFloat(min(item.width, (tile.col + 1) * item.tileSize)) / CGFloat(item.width)
            let y0 = CGFloat(tile.row * item.tileSize) / CGFloat(item.height)
            let y1 = CGFloat(min(item.height, (tile.row + 1) * item.tileSize)) / CGFloat(item.height)
            guard p.x + rx >= x0, p.x - rx <= x1,
                  p.y + ry >= y0, p.y - ry <= y1 else { continue }
            guard let data = try? store.readChunk(tile.file, expectedSHA256: tile.sha256),
                  let image = UIImage(data: data) else { continue }
            decodedTiles[tile] = image
            decodedBytes += data.count
        }
    }

    private var meter: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.textPrimary.opacity(0.15))
                    Capsule().fill(Theme.accent)
                        .frame(width: geo.size.width * revealedFraction)
                }
            }
            .frame(height: 4)
            Text("\(Int(revealedFraction * 100))% revealed · \(kb(decodedBytes)) decoded of \(kb(item.vaultBytes))")
                .font(Theme.ui(13)).foregroundStyle(Theme.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 28)
    }

    private func kb(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func saveReveal() {
        reveals.store(RevealSession.Reveal(strokes: strokes,
                                           tiles: decodedTiles,
                                           bytes: decodedBytes), for: item)
    }

    private func resetBlur() {
        strokes = []
        currentStroke = []
        decodedTiles = [:]
        decodedBytes = 0
        reveals.reset(item)
        statusMessage = "Blur restored."
    }

    /// Bounding box of everything drawn, in normalized coordinates.
    private var revealedBounds: CGRect? {
        let pts = allStrokes.flatMap { $0 }
        guard let first = pts.first else { return nil }
        var rect = CGRect(x: first.x, y: first.y, width: 0, height: 0)
        for p in pts { rect = rect.union(CGRect(x: p.x, y: p.y, width: 0, height: 0)) }
        // Grow by half a brush so the shared crop matches what was seen
        // (approximate: brush is in points, image scale varies).
        return rect.insetBy(dx: -0.06, dy: -0.06)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    private func shareRegion() {
        guard let bounds = revealedBounds else { return }
        do {
            shareItem = ShareItem(url: try ShareExporter.exportRegion(
                item, store: store, tiles: Set(decodedTiles.keys), bounds: bounds))
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func shareFull() {
        do {
            shareItem = ShareItem(url: try ShareExporter.exportPhoto(item, store: store))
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

// MARK: - Video: storyboard + proxy preview before share

struct VideoDetailView: View {
    @EnvironmentObject private var store: VaultStore
    let item: VaultItem
    @State private var player: AVPlayer?
    @State private var proxyURL: URL?
    @State private var shareItem: ShareItem?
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

            Text("360p preview · share sends 1080p")
                .font(Theme.italic(17))
                .foregroundStyle(Theme.textSecondary)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 28)

            if let statusMessage {
                Text(statusMessage).font(Theme.italic(16)).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 28)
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
        .toolbarBackground(Theme.paper, for: .navigationBar)
        .task { startProxy() }
        .onDisappear {
            player?.pause()
            if let proxyURL { SecureTemp.delete(proxyURL) }
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(url: item.url) {
                SecureTemp.delete(item.url)
                shareItem = nil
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
            shareItem = ShareItem(url: try SecureTemp.write(data, name: "video.mp4"))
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

    /// Share only the revealed region: stitch ONLY the already-decoded
    /// tiles, cropped to the drawn bounding box (normalized coords).
    /// No other tile is decrypted. Temp JPEG deleted after sharing.
    static func exportRegion(_ item: VaultItem, store: VaultStore,
                             tiles: Set<TileRef>, bounds: CGRect) throws -> URL {
        let crop = CGRect(x: bounds.minX * CGFloat(item.width),
                          y: bounds.minY * CGFloat(item.height),
                          width: max(1, bounds.width * CGFloat(item.width)),
                          height: max(1, bounds.height * CGFloat(item.height)))
        let renderer = UIGraphicsImageRenderer(size: crop.size)
        let image = renderer.image { _ in
            for tile in tiles {
                guard let data = try? store.readChunk(tile.file, expectedSHA256: tile.sha256),
                      let tileImage = UIImage(data: data) else { continue }
                tileImage.draw(at: CGPoint(
                    x: CGFloat(tile.col * item.tileSize) - crop.minX,
                    y: CGFloat(tile.row * item.tileSize) - crop.minY))
            }
        }
        guard let jpeg = image.jpegData(compressionQuality: 0.92) else {
            throw VaultError.importFailed("region share encode")
        }
        return try SecureTemp.write(jpeg, name: "region.jpg")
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
        #if targetEnvironment(macCatalyst)
        try data.write(to: url, options: [.atomic])
        #else
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #endif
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

/// Identifiable wrapper for sheet(item:) — no retroactive conformance
/// on URL (a Swift 6 warning/error risk).
struct ShareItem: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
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
