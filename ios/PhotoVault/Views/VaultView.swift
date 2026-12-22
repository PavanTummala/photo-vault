import Photos
import PhotosUI
import SwiftUI

/// The gallery wall: one giant word, arch windows floating on a color
/// field, museum captions, and navigation made only of words.
/// No tab bar, no icons, no cards, no chrome.
struct VaultView: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var lock: LockManager
    @EnvironmentObject private var importer: MediaImporter
    @State private var picked: [PhotosPickerItem] = []
    @State private var searchPicked: PhotosPickerItem?
    @State private var searchResults: [(item: VaultItem, score: Float)]?
    @State private var showImporter = false
    @State private var showSearchPicker = false

    var body: some View {
        NavigationStack {
            ZStack {
                SurrealBackground(showOrb: true)
                VStack(spacing: 0) {
                    header
                    grid(items: searchResults?.map(\.item) ?? store.items)
                    footer
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .photosPicker(isPresented: $showImporter, selection: $picked,
                          matching: .any(of: [.images, .videos]),
                          photoLibrary: .shared())
            .photosPicker(isPresented: $showSearchPicker, selection: $searchPicked,
                          matching: .images, photoLibrary: .shared())
            .onChange(of: picked) { _, newValue in
                guard !newValue.isEmpty else { return }
                let selection = newValue
                picked = []
                Task { await importer.importItems(selection) }
            }
            .onChange(of: searchPicked) { _, newValue in
                guard let newValue else { return }
                searchPicked = nil
                Task { await runSearch(with: newValue) }
            }
            .alert("Vault", isPresented: Binding(
                get: { store.lastError != nil },
                set: { if !$0 { store.lastError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(store.lastError ?? "")
            }
            .navigationDestination(for: VaultItem.self) { item in
                if item.kind == .photo {
                    PhotoDetailView(item: item)
                } else {
                    VideoDetailView(item: item)
                }
            }
        }
    }

    // One enormous lowercase word. That is the whole header.
    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            DisplayTitle(word: searchResults == nil ? "vault" : "found")
            Hairline().frame(width: 56).padding(.top, 2)
            if searchResults != nil {
                Text("these faces were inside the blob all along")
                    .font(Theme.italic(18))
                    .foregroundStyle(Theme.boneDim)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 28)
        .padding(.top, 18)
    }

    private func grid(items: [VaultItem]) -> some View {
        ScrollView(showsIndicators: false) {
            if items.isEmpty {
                VStack(spacing: 30) {
                    SoftBlobShape()
                        .fill(Theme.bone.opacity(0.9))
                        .frame(width: 58, height: 58)
                    Text(searchResults == nil
                         ? "nothing here yet.\nthe wall is waiting."
                         : "no one by that face.")
                        .font(Theme.italic(21))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.boneDim)
                        .lineSpacing(7)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 40)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 120)
            }
            // Arch windows with vast gutters — two per row, hung far apart.
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 34),
                                GridItem(.flexible(), spacing: 34)],
                      spacing: 44) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    NavigationLink(value: item) {
                        VStack(spacing: 12) {
                            ThumbView(item: item)
                            GalleryLabel(text: caption(index: index, item: item),
                                         color: item.kind == .video ? Theme.ochre : Theme.boneDim)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 34)
            .padding(.top, 36)
            .padding(.bottom, 64)
        }
        .scrollContentBackground(.hidden)
    }

    /// Museum wall label: "N° 01 — 2026", films marked only by a word.
    private func caption(index: Int, item: VaultItem) -> String {
        let year = Calendar.current.component(.year, from: item.createdAt)
        let number = String(format: "%02d", index + 1)
        return item.kind == .video
            ? "N° \(number) — film, \(year)"
            : "N° \(number) — \(year)"
    }

    // Navigation is three words and a whisper of statistics.
    private var footer: some View {
        VStack(spacing: 2) {
            if importer.isImporting {
                Text(importer.progressText.lowercased())
                    .font(Theme.italic(17))
                    .foregroundStyle(Theme.gold)
                    .padding(.bottom, 4)
            } else if !store.items.isEmpty {
                GalleryLabel(text: "\(store.items.count) works · \(bytes(store.totalOriginalBytes)) → \(bytes(store.totalVaultBytes))")
                    .padding(.bottom, 4)
            }
            HStack(spacing: 22) {
                if searchResults != nil {
                    Button("all") { searchResults = nil }
                        .buttonStyle(WordButtonStyle(color: Theme.gold))
                }
                Button("add") { showImporter = true }
                    .buttonStyle(WordButtonStyle())
                Button("people") { showSearchPicker = true }
                    .buttonStyle(WordButtonStyle())
                Button("lock") { lock.lock() }
                    .buttonStyle(WordButtonStyle(color: Theme.boneDim))
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
    }

    private func runSearch(with picked: PhotosPickerItem) async {
        guard let data = try? await picked.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else { return }
        let query = FaceSearch.embeddings(in: image)
        if query.isEmpty {
            store.lastError = "No face found in that photo."
            return
        }
        // Index-only search: no vault chunk is decrypted here.
        searchResults = FaceSearch.rank(items: store.items, query: query)
    }

    private func bytes(_ count: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
    }
}

/// Thumbnail decrypted in memory only; plaintext is never written to disk.
struct ThumbView: View {
    @EnvironmentObject private var store: VaultStore
    let item: VaultItem
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Theme.dusk.opacity(0.35)
            }
        }
        .aspectRatio(0.72, contentMode: .fill)
        .archFramed()
        .task {
            if let data = try? store.readChunk(item.thumbFile) {
                image = UIImage(data: data)
            }
        }
    }
}
