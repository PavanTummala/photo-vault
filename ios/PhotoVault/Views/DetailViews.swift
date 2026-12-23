import AVKit
import CoreImage
import Photos
import SwiftUI
import UIKit

// MARK: - Photo: blurred preview, draw to reveal (explicit decoding)
// Reveal % = exact scratched area (stroke-mask coverage), as in the prototype.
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
@MainActor
final class RevealSession: ObservableObject {
    struct Reveal {
        var strokes: [[CGPoint]] = []
        var tiles: [TileRef: UIImage] = [:]
        var bytes = 0
        /// Exact scratched-area fraction (stroke-mask coverage), 0...1.
        var coverage = 0.0
        var coveredCells: Set<Int> = []
    }
    static let brushFraction: CGFloat = 0.20

    /// Inline gallery scratch and full-viewer scratch are the same
    /// strokes: dragging on a blurred tile decodes only tiles under
    /// the brush and updates the exact % badge live; opening the
    /// photo continues from exactly here (and vice versa).
    func scratch(item: VaultItem, store: VaultStore,
                 from a: CGPoint, to b: CGPoint, newStroke: Bool) {
        var reveal = reveals[item.id] ?? Reveal()
        if newStroke || reveal.strokes.isEmpty { reveal.strokes.append([b]) }
        else { reveal.strokes[reveal.strokes.count - 1].append(b) }
        Self.markSegment(item: item, from: a, to: b,
                         cells: &reveal.coveredCells)
        let gridH = max(1, Int((256.0 * Double(item.height)
                                / Double(max(1, item.width))).rounded()))
        reveal.coverage = Double(reveal.coveredCells.count)
            / Double(256 * gridH)
        let aspect = CGFloat(item.width) / max(1, CGFloat(item.height))
        let rx = Self.brushFraction / 2
        let ry = rx * aspect
        for tile in item.tiles where reveal.tiles[tile] == nil {
            let x0 = CGFloat(tile.col * item.tileSize) / CGFloat(item.width)
            let x1 = CGFloat(min(item.width, (tile.col + 1) * item.tileSize))
                / CGFloat(item.width)
            let y0 = CGFloat(tile.row * item.tileSize) / CGFloat(item.height)
            let y1 = CGFloat(min(item.height, (tile.row + 1) * item.tileSize))
                / CGFloat(item.height)
            guard b.x + rx >= x0, b.x - rx <= x1,
                  b.y + ry >= y0, b.y - ry <= y1,
                  let data = try? store.readChunk(tile.file,
                                                  expectedSHA256: tile.sha256),
                  let image = UIImage(data: data) else { continue }
            reveal.tiles[tile] = image
            reveal.bytes += data.count
        }
        reveals[item.id] = reveal.tiles.isEmpty ? nil : reveal
    }

    /// Exact coverage: mark 256-grid cells within the brush of a-b.
    static func markSegment(item: VaultItem, from a: CGPoint,
                            to b: CGPoint, cells: inout Set<Int>) {
        let gridW = 256
        let gridH = max(1, Int((256.0 * Double(item.height)
                                / Double(max(1, item.width))).rounded()))
        let aspect = CGFloat(item.width) / max(1, CGFloat(item.height))
        let r = brushFraction / 2
        let a2 = CGPoint(x: a.x, y: a.y / aspect)
        let b2 = CGPoint(x: b.x, y: b.y / aspect)
        let minGX = max(0, Int((min(a2.x, b2.x) - r) * CGFloat(gridW)))
        let maxGX = min(gridW - 1, Int((max(a2.x, b2.x) + r) * CGFloat(gridW)))
        let minGY = max(0, Int((min(a.y, b.y) - r * aspect) * CGFloat(gridH)))
        let maxGY = min(gridH - 1, Int((max(a.y, b.y) + r * aspect) * CGFloat(gridH)))
        guard minGX <= maxGX, minGY <= maxGY else { return }
        let dx = b2.x - a2.x, dy = b2.y - a2.y
        let len2 = dx * dx + dy * dy
        for gy in minGY...maxGY {
            for gx in minGX...maxGX {
                let c = CGPoint(x: (CGFloat(gx) + 0.5) / CGFloat(gridW),
                                y: (CGFloat(gy) + 0.5) / CGFloat(gridH) / aspect)
                var t: CGFloat = 0
                if len2 > 0 {
                    t = min(1, max(0, ((c.x - a2.x) * dx + (c.y - a2.y) * dy) / len2))
                }
                let px = a2.x + t * dx - c.x, py = a2.y + t * dy - c.y
                if px * px + py * py <= r * r { cells.insert(gy * gridW + gx) }
            }
        }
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
        reveals[item.id]?.coverage ?? 0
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

    /// Reveal brush diameter as a fraction of image width, so the mask,
    /// coverage math, and shared region agree at any display size.
    private let brushFraction: CGFloat = 0.20
    /// Cells of a 256-wide grid the brush has actually covered: the
    /// exact scratched area, like the prototype's canvas mask.
    @State private var coveredCells: Set<Int> = []
    private var gridW: Int { 256 }
    private var gridH: Int { max(1, Int((256.0 * Double(item.height) / Double(max(1, item.width))).rounded())) }

    private var allStrokes: [[CGPoint]] {
        currentStroke.isEmpty ? strokes : strokes + [currentStroke]
    }
    /// Exact % of the photo scratched clear (stroke-mask coverage),
    /// NOT decoded-tile count. Decoded bytes stay a separate meter.
    private var revealedFraction: Double {
        Double(coveredCells.count) / Double(gridW * gridH)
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
                coveredCells = saved.coveredCells
                if coveredCells.isEmpty {
                    for stroke in saved.strokes { markStroke(stroke) }
                }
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
                                           style: StrokeStyle(lineWidth: canvasSize.width * brushFraction,
                                                              lineCap: .round,
                                                              lineJoin: .round))
                        }
                        // A tap (single point) still reveals a brush dot.
                        for stroke in allStrokes where stroke.count == 1 {
                            let c = point(stroke[0], in: canvasSize)
                            let d = canvasSize.width * brushFraction
                            context.fill(Path(ellipseIn: CGRect(
                                x: c.x - d / 2, y: c.y - d / 2,
                                width: d, height: d)), with: .color(.white))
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
                        if let last = currentStroke.last {
                            if hypot(last.x - p.x, last.y - p.y) > 0.004 {
                                currentStroke.append(p)
                                markSegment(from: last, to: p)
                            }
                        } else {
                            currentStroke.append(p)
                            markSegment(from: p, to: p)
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
        let rx = brushFraction / 2             // brush radius, normalized
        let ry = brushFraction / 2 * canvas.width / max(1, canvas.height)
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

    // MARK: Exact coverage: rasterize strokes on a 256-wide grid

    private func markStroke(_ stroke: [CGPoint]) {
        guard let first = stroke.first else { return }
        if stroke.count == 1 { markSegment(from: first, to: first); return }
        for i in 1..<stroke.count { markSegment(from: stroke[i - 1], to: stroke[i]) }
    }

    /// Mark every grid cell whose center lies within the brush radius of
    /// segment a-b. Work in scaled coords (x, y/aspect) where the brush
    /// is a circle of radius brushFraction/2. Only the segment's
    /// bounding box of cells is tested, so this stays cheap per move.
    private func markSegment(from a: CGPoint, to b: CGPoint) {
        let aspect = CGFloat(item.width) / max(1, CGFloat(item.height))
        let r = brushFraction / 2
        let a2 = CGPoint(x: a.x, y: a.y / aspect)
        let b2 = CGPoint(x: b.x, y: b.y / aspect)
        let minGX = max(0, Int((min(a2.x, b2.x) - r) * CGFloat(gridW)))
        let maxGX = min(gridW - 1, Int((max(a2.x, b2.x) + r) * CGFloat(gridW)))
        let minGY = max(0, Int((min(a.y, b.y) - r * aspect) * CGFloat(gridH)))
        let maxGY = min(gridH - 1, Int((max(a.y, b.y) + r * aspect) * CGFloat(gridH)))
        guard minGX <= maxGX, minGY <= maxGY else { return }
        let dx = b2.x - a2.x, dy = b2.y - a2.y
        let len2 = dx * dx + dy * dy
        for gy in minGY...maxGY {
            for gx in minGX...maxGX {
                let c = CGPoint(x: (CGFloat(gx) + 0.5) / CGFloat(gridW),
                                y: (CGFloat(gy) + 0.5) / CGFloat(gridH) / aspect)
                var t: CGFloat = 0
                if len2 > 0 { t = min(1, max(0, ((c.x - a2.x) * dx + (c.y - a2.y) * dy) / len2)) }
                let px = a2.x + t * dx - c.x, py = a2.y + t * dy - c.y
                if px * px + py * py <= r * r { coveredCells.insert(gy * gridW + gx) }
            }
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
                                           bytes: decodedBytes,
                                           coverage: revealedFraction,
                                           coveredCells: coveredCells),
                      for: item)
    }

    private func resetBlur() {
        strokes = []
        currentStroke = []
        decodedTiles = [:]
        decodedBytes = 0
        coveredCells = []
        reveals.reset(item)
        statusMessage = "Blur restored."
    }

    /// Bounding box of everything drawn, in normalized coordinates.
    private var revealedBounds: CGRect? {
        let pts = allStrokes.flatMap { $0 }
        guard let first = pts.first else { return nil }
        var rect = CGRect(x: first.x, y: first.y, width: 0, height: 0)
        for p in pts { rect = rect.union(CGRect(x: p.x, y: p.y, width: 0, height: 0)) }
        // Grow by half a brush so the crop contains the full stroke.
        let aspect = CGFloat(item.width) / max(1, CGFloat(item.height))
        return rect.insetBy(dx: -brushFraction / 2, dy: -brushFraction / 2 * aspect)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    private func shareRegion() {
        guard let bounds = revealedBounds else { return }
        do {
            shareItem = ShareItem(url: try ShareExporter.exportRegion(
                item, store: store, tiles: decodedTiles, bounds: bounds,
                strokes: allStrokes, brushFraction: brushFraction))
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

    /// Share exactly what was scratched: sharp decoded tiles visible
    /// ONLY inside the stroke mask, frosted blur everywhere else in the
    /// crop — never the full bounding box. Uses already-decoded tiles;
    /// no other tile is decrypted. Temp JPEG deleted after sharing.
    static func exportRegion(_ item: VaultItem, store: VaultStore,
                             tiles: [TileRef: UIImage], bounds: CGRect,
                             strokes: [[CGPoint]],
                             brushFraction: CGFloat) throws -> URL {
        let crop = CGRect(x: bounds.minX * CGFloat(item.width),
                          y: bounds.minY * CGFloat(item.height),
                          width: max(1, bounds.width * CGFloat(item.width)),
                          height: max(1, bounds.height * CGFloat(item.height)))
        let renderer = UIGraphicsImageRenderer(size: crop.size)
        let image = renderer.image { rendererContext in
            let ctx = rendererContext.cgContext
            // Frosted base: blurred thumbnail across the whole crop.
            if let data = try? store.readChunk(item.thumbFile),
               let thumb = UIImage(data: data),
               let blurred = blurred(thumb, radius: max(8, crop.width / 40)) {
                blurred.draw(in: CGRect(x: -crop.minX, y: -crop.minY,
                                        width: CGFloat(item.width),
                                        height: CGFloat(item.height)))
            } else {
                UIColor(white: 0.85, alpha: 1).setFill()
                ctx.fill(CGRect(origin: .zero, size: crop.size))
            }
            // Clip to the exact scratched strokes, then draw sharp tiles.
            ctx.saveGState()
            let path = CGMutablePath()
            for stroke in strokes where !stroke.isEmpty {
                let pts = stroke.map {
                    CGPoint(x: $0.x * CGFloat(item.width) - crop.minX,
                            y: $0.y * CGFloat(item.height) - crop.minY)
                }
                path.move(to: pts[0])
                if pts.count == 1 { path.addLine(to: pts[0]) }
                for pt in pts.dropFirst() { path.addLine(to: pt) }
            }
            ctx.addPath(path)
            ctx.setLineWidth(brushFraction * CGFloat(item.width))
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.replacePathWithStrokedPath()
            ctx.clip()
            for (tile, tileImage) in tiles {
                tileImage.draw(at: CGPoint(
                    x: CGFloat(tile.col * item.tileSize) - crop.minX,
                    y: CGFloat(tile.row * item.tileSize) - crop.minY))
            }
            ctx.restoreGState()
        }
        guard let jpeg = image.jpegData(compressionQuality: 0.92) else {
            throw VaultError.importFailed("region share encode")
        }
        return try SecureTemp.write(jpeg, name: "region.jpg")
    }

    private static func blurred(_ image: UIImage, radius: CGFloat) -> UIImage? {
        guard let input = CIImage(image: image),
              let filter = CIFilter(name: "CIGaussianBlur") else { return image }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: input.extent),
              let cg = CIContext().createCGImage(output, from: input.extent)
        else { return image }
        return UIImage(cgImage: cg)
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
