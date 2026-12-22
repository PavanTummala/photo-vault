import Photos
import PhotosUI
import SwiftUI

/// Product-grade structure, surreal-minimal skin: a bottom tab bar
/// (Vault · People · Add · Storage · Lock), a storage hero card, section
/// headers, and arch-masonry photographs on the Rothko field.
struct VaultView: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var lock: LockManager
    @EnvironmentObject private var importer: MediaImporter
    @State private var tab: Tab = .vault
    @State private var picked: [PhotosPickerItem] = []
    @State private var searchPicked: PhotosPickerItem?
    @State private var searchResults: [(item: VaultItem, score: Float)]?
    @State private var showImporter = false
    @State private var showSearchPicker = false

    enum Tab { case vault, people, storage }

    var body: some View {
        NavigationStack {
            ZStack {
                SurrealBackground(showOrb: tab == .vault)
                VStack(spacing: 0) {
                    Group {
                        switch tab {
                        case .vault: vaultTab
                        case .people: peopleTab
                        case .storage: storageTab
                        }
                    }
                    .frame(maxHeight: .infinity)
                    if importer.isImporting { importBanner }
                    tabBar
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
        .tint(Theme.gold)
    }

    // MARK: - Vault tab

    private var vaultTab: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                header(title: "vault",
                       subtitle: "Your photographs, sealed in one blob.")
                storageHero
                SectionHeader(title: "Library",
                              detail: "\(store.items.count) items")
                if store.items.isEmpty {
                    emptyState
                } else {
                    masonry(items: store.items)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .scrollContentBackground(.hidden)
    }

    // MARK: - People tab

    private var peopleTab: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                header(title: "people",
                       subtitle: "Find every photo of a person — searched inside the sealed blob, nothing decoded.")
                Button { showSearchPicker = true } label: {
                    Label("Choose a photo", systemImage: "person.crop.rectangle")
                }
                .buttonStyle(PrimaryButtonStyle())
                if let searchResults {
                    SectionHeader(title: "Found",
                                  detail: "\(searchResults.count) matches")
                    if searchResults.isEmpty {
                        Text("No one by that face in the vault yet.")
                            .font(Theme.italic(19))
                            .foregroundStyle(Theme.boneDim)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        masonry(items: searchResults.map(\.item))
                    }
                } else {
                    Text("Pick any photo of a friend. Their face fingerprint is matched against the vault index only — no photo is opened to search.")
                        .font(Theme.italic(19))
                        .foregroundStyle(Theme.boneDim)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .scrollContentBackground(.hidden)
    }

    // MARK: - Storage tab

    private var storageTab: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                header(title: "storage",
                       subtitle: "One blob. Sealed. On this iPhone.")
                storageHero
                SectionHeader(title: "Archive")
                VStack(spacing: 0) {
                    statRow("Photos", "\(store.items.filter { $0.kind == .photo }.count)")
                    Divider().overlay(Theme.surfaceStroke)
                    statRow("Films", "\(store.items.filter { $0.kind == .video }.count)")
                    Divider().overlay(Theme.surfaceStroke)
                    statRow("Original size", bytes(store.totalOriginalBytes))
                    Divider().overlay(Theme.surfaceStroke)
                    statRow("Vault size", bytes(store.totalVaultBytes))
                    Divider().overlay(Theme.surfaceStroke)
                    statRow("Space saved", bytes(max(0, store.totalOriginalBytes - store.totalVaultBytes)))
                }
                .vaultCard(padding: 16)
                SectionHeader(title: "Security")
                VStack(spacing: 0) {
                    infoRow(icon: "faceid", title: "Face ID lock",
                            detail: "Auto-locks when you leave the app")
                    Divider().overlay(Theme.surfaceStroke)
                    infoRow(icon: "lock.shield", title: "AES-256-GCM encryption",
                            detail: "Every chunk sealed; key in the Keychain")
                    Divider().overlay(Theme.surfaceStroke)
                    infoRow(icon: "iphone", title: "On this iPhone only",
                            detail: "No cloud, no account, no network code")
                }
                .vaultCard(padding: 16)
                Button { lock.lock() } label: {
                    Label("Lock vault", systemImage: "lock.fill")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .scrollContentBackground(.hidden)
    }

    // MARK: - Pieces

    private func header(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            DisplayTitle(word: title, size: 56)
            Hairline().frame(width: 56)
            Text(subtitle)
                .font(Theme.italic(19))
                .foregroundStyle(Theme.boneDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Storage hero: original → vault, % saved, slim gold meter.
    private var storageHero: some View {
        let original = max(store.totalOriginalBytes, 1)
        let saved = max(0, store.totalOriginalBytes - store.totalVaultBytes)
        let percent = store.items.isEmpty ? 0 : Int((Double(saved) / Double(original) * 100).rounded())
        let fraction = store.items.isEmpty ? 0 : min(1, Double(store.totalVaultBytes) / Double(original))
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                GalleryLabel(text: "Storage saved", color: Theme.gold)
                Spacer(minLength: 8)
                Text("\(percent)%")
                    .font(Theme.display(40))
                    .foregroundStyle(Theme.bone)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            Text(store.items.isEmpty
                 ? "Add photos and films to seal them into the blob."
                 : "\(bytes(store.totalOriginalBytes)) → \(bytes(store.totalVaultBytes)) · \(bytes(saved)) back")
                .font(Theme.ui(15, weight: .regular))
                .foregroundStyle(Theme.boneDim)
                .lineLimit(1).minimumScaleFactor(0.75)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.bone.opacity(0.14))
                    Capsule().fill(Theme.gold)
                        .frame(width: max(6, geo.size.width * fraction))
                }
            }
            .frame(height: 6)
            GalleryLabel(text: "One blob · sealed · on this iPhone")
        }
        .vaultCard()
    }

    private var emptyState: some View {
        VStack(spacing: 20) {
            SoftBlobShape()
                .fill(Theme.bone.opacity(0.9))
                .frame(width: 58, height: 58)
            Text("Nothing here yet.\nThe wall is waiting.")
                .font(Theme.italic(21))
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.boneDim)
                .lineSpacing(7)
                .fixedSize(horizontal: false, vertical: true)
            Button { showImporter = true } label: {
                Label("Add photos & films", systemImage: "plus")
            }
            .buttonStyle(PrimaryButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    /// Arch masonry: two offset columns, alternating arch heights.
    private func masonry(items: [VaultItem]) -> some View {
        HStack(alignment: .top, spacing: 16) {
            column(items: items.enumerated().filter { $0.offset % 2 == 0 }.map { ($0.offset, $0.element) })
            column(items: items.enumerated().filter { $0.offset % 2 == 1 }.map { ($0.offset, $0.element) })
                .padding(.top, 32)
        }
    }

    private func column(items: [(Int, VaultItem)]) -> some View {
        VStack(spacing: 24) {
            ForEach(items, id: \.1.id) { index, item in
                NavigationLink(value: item) {
                    VStack(alignment: .leading, spacing: 8) {
                        ThumbView(item: item, aspect: index % 4 < 2 ? 0.72 : 0.95)
                        GalleryLabel(text: caption(index: index, item: item),
                                     color: item.kind == .video ? Theme.ochre : Theme.boneDim)
                    }
                }
                .buttonStyle(PressableStyle())
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Museum wall label: "N° 01 — 2026", films marked only by a word.
    private func caption(index: Int, item: VaultItem) -> String {
        let year = Calendar.current.component(.year, from: item.createdAt)
        let number = String(format: "%02d", index + 1)
        return item.kind == .video
            ? "N° \(number) — film, \(year)"
            : "N° \(number) — \(year)"
    }

    private func statRow(_ title: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Text(title).font(Theme.ui(15, weight: .regular))
                .foregroundStyle(Theme.bone)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            Text(value).font(Theme.ui(15))
                .foregroundStyle(Theme.boneDim)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.vertical, 12)
    }

    private func infoRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundStyle(Theme.gold)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.ui(15))
                    .foregroundStyle(Theme.bone)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Text(detail).font(Theme.ui(13, weight: .regular))
                    .foregroundStyle(Theme.boneDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
    }

    private var importBanner: some View {
        HStack(spacing: 12) {
            ProgressView().tint(Theme.gold)
            Text(importer.progressText)
                .font(Theme.ui(14, weight: .regular))
                .foregroundStyle(Theme.bone)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Theme.inkDeep.opacity(0.85))
    }

    // MARK: - Tab bar (Vault · People · Add · Storage · Lock)

    private var tabBar: some View {
        HStack(spacing: 0) {
            tabButton(.vault, "Vault", "square.grid.2x2")
            tabButton(.people, "People", "person.2")
            Button { showImporter = true } label: {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 52, height: 52)
                    .background(Theme.gold, in: Circle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Add photos and films")
            .frame(maxWidth: .infinity)
            tabButton(.storage, "Storage", "internaldrive")
            Button { lock.lock() } label: {
                tabLabel("Lock", "lock", selected: false)
            }
            .buttonStyle(PressableStyle())
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 8)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Hairline().opacity(0.6) }
    }

    private func tabButton(_ target: Tab, _ title: String, _ icon: String) -> some View {
        Button { tab = target } label: {
            tabLabel(title, icon, selected: tab == target)
        }
        .buttonStyle(PressableStyle())
        .frame(maxWidth: .infinity)
    }

    private func tabLabel(_ title: String, _ icon: String, selected: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 21, weight: selected ? .semibold : .regular))
            Text(title)
                .font(Theme.ui(11, weight: selected ? .semibold : .regular))
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(selected ? Theme.gold : Theme.boneDim)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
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
        tab = .people
    }

    private func bytes(_ count: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
    }
}

/// Press feedback for tiles and tabs: gentle scale, nothing bouncy.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Thumbnail decrypted in memory only; plaintext is never written to disk.
struct ThumbView: View {
    @EnvironmentObject private var store: VaultStore
    let item: VaultItem
    var aspect: CGFloat = 0.72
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
            if item.kind == .video {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(Theme.bone.opacity(0.9))
            }
        }
        .aspectRatio(aspect, contentMode: .fill)
        .archFramed()
        .task {
            if let data = try? store.readChunk(item.thumbFile) {
                image = UIImage(data: data)
            }
        }
    }
}
