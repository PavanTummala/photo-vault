import Photos
import PhotosUI
import SwiftUI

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
                SurrealBackground()
                Group {
                if let results = searchResults {
                    grid(items: results.map(\.item), emptyText: "No matches in the vault.")
                } else {
                    grid(items: store.items,
                         emptyText: "Your vault is empty.\nImport photos or videos to encrypt them here.")
                }
                }
            }
            .navigationTitle(searchResults == nil ? "Vault" : "Matches")
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    if searchResults != nil {
                        Button("Clear search") { searchResults = nil }
                    }
                    Button { lock.lock() } label: { Image(systemName: "lock").foregroundStyle(Theme.gold) }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showSearchPicker = true } label: {
                        Image(systemName: "person.crop.circle").foregroundStyle(Theme.gold)
                    }
                    Button { showImporter = true } label: {
                        Image(systemName: "plus").foregroundStyle(Theme.gold)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if importer.isImporting {
                    ProgressView(importer.progressText)
                        .tint(Theme.gold)
                        .foregroundStyle(Theme.bone)
                        .padding()
                        .background(Theme.ink.opacity(0.85), in: Capsule())
                        .overlay(Capsule().stroke(Theme.gold.opacity(0.5), lineWidth: 0.5))
                } else if !store.items.isEmpty {
                    Text("\(store.items.count) items · \(bytes(store.totalOriginalBytes)) → \(bytes(store.totalVaultBytes)) in vault")
                        .font(Theme.label(10))
                        .tracking(2)
                        .foregroundStyle(Theme.boneDim)
                        .padding(8)
                }
            }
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
        }
    }

    private func grid(items: [VaultItem], emptyText: String) -> some View {
        ScrollView {
            if items.isEmpty {
                VStack(spacing: 22) {
                    SoftBlobShape()
                        .fill(Theme.bone.opacity(0.9))
                        .frame(width: 64, height: 64)
                    Text(emptyText)
                        .font(Theme.display(19))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.boneDim)
                        .lineSpacing(6)
                        .padding(.horizontal, 48)
                }
                .padding(.top, 110)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 20)], spacing: 26) {
                ForEach(items) { item in
                    NavigationLink(value: item) {
                        ThumbView(item: item)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 40)
        }
        .scrollContentBackground(.hidden)
        .navigationDestination(for: VaultItem.self) { item in
            if item.kind == .photo {
                PhotoDetailView(item: item)
            } else {
                VideoDetailView(item: item)
            }
        }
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
        ZStack(alignment: .bottomTrailing) {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Theme.dusk.opacity(0.5)
                    .overlay { ProgressView().tint(Theme.gold) }
            }
            if item.kind == .video {
                Image(systemName: "play.fill")
                    .font(.caption2)
                    .foregroundStyle(Theme.bone)
                    .padding(7)
                    .background(Theme.ink.opacity(0.55), in: Circle())
                    .padding(8)
            }
        }
        .aspectRatio(0.78, contentMode: .fill)
        .archFramed()
        .task {
            if let data = try? store.readChunk(item.thumbFile) {
                image = UIImage(data: data)
            }
        }
    }
}
