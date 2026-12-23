import Photos
import PhotosUI
import SwiftUI
import UIKit

/// Search-first, text-first: the home screen is a question, not a
/// gallery. You say what you want ("show all images on my birthday"),
/// the app parses it on-device into filter chips, and only then does a
/// clean rectangular results grid appear. No arches anywhere.
/// Tabs: Search · Add · Storage · Lock. People live in the right rail.
struct VaultView: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var lock: LockManager
    @EnvironmentObject private var importer: MediaImporter
    @State private var tab: Tab = .search
    @State private var picked: [PhotosPickerItem] = []
    @State private var searchPicked: PhotosPickerItem?
    @State private var showImporter = false
    @State private var showSearchPicker = false
    @State private var showCamera = false
    /// What the next picked/captured face photo is for.
    @State private var facePurpose: FacePurpose = .person
    /// Ephemeral person filter (upload/camera): embedding in memory
    /// only, never stored in the vault; discarded on clear/lock.
    /// Only explicit Add person / Save persists name+embedding+crop.
    @State private var personQuery: [[Float]]?
    enum FacePurpose { case person, me, newPerson, replacePerson(UUID) }
    /// Saved people selected in the right bar (intersection search).
    @State private var selectedPeople: Set<UUID> = []
    @State private var selectedMe = false
    /// Unknown face clusters selected (intersection, like people).
    @State private var selectedClusters: Set<String> = []
    @State private var namingCluster: FaceCluster?
    @State private var pendingMeCluster: FaceCluster?
    @State private var clusterNameDraft = ""
    @State private var openedItem: VaultItem?
    /// New person awaiting a name (face crop + embedding from photo).
    @State private var pendingFace: PendingFace?
    @State private var newPersonName = ""
    @State private var renaming: NamedPerson?
    @State private var renameDraft = ""
    @State private var showAddPerson = false
    struct PendingFace: Identifiable {
        let id = UUID()
        var embedding: [Float]
        var crop: UIImage
    }
    @State private var queryText = ""
    @State private var submittedQuery: String?
    @State private var birthdayDraft = Date()
    /// Session reveals: kept while searching, gone on new search/lock.
    @StateObject private var reveals = RevealSession()
    @AppStorage("seenTutorial") private var seenTutorial = false
    @State private var showTutorial = false
    @FocusState private var searchFocused: Bool
    /// Birthday month/day only, stored locally (UserDefaults) so
    /// "my birthday" queries can filter. 0 = not set yet.
    @AppStorage("birthdayMonth") private var birthdayMonth = 0
    @AppStorage("birthdayDay") private var birthdayDay = 0

    enum Tab { case search, storage }

    var body: some View {
        NavigationStack {
            // Full-bleed: background and tab bar reach the very bottom
            // edge (no dead strip under the bar); content respects the
            // top safe area, the bar pads by the home-indicator inset.
            GeometryReader { geo in
                ZStack {
                    SurrealBackground(showOrb: tab == .search)
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            Group {
                                switch tab {
                                case .search: searchTab
                                case .storage: storageTab
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        tabBar(bottomInset: geo.safeAreaInsets.bottom)
                    }
                }
            }
            .ignoresSafeArea(.container, edges: .bottom)
            .environmentObject(reveals)
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                if !seenTutorial { showTutorial = true }
                // Invisible: resume any pending indexing on unlock.
                BackgroundIndexer.shared.kick(store: store)
            }
            .sheet(isPresented: $showTutorial) {
                TutorialView {
                    seenTutorial = true
                    showTutorial = false
                }
            }
            .photosPicker(isPresented: $showImporter, selection: $picked,
                          matching: .any(of: [.images, .videos]),
                          photoLibrary: .shared())
            .photosPicker(isPresented: $showSearchPicker, selection: $searchPicked,
                          matching: .images, photoLibrary: .shared())
            .sheet(isPresented: $showCamera) {
                CameraPicker { image in
                    showCamera = false
                    if let image { handleFacePhoto(image) }
                }
            }
            .sheet(isPresented: $showAddPerson) {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Add a person").font(Theme.ui(20))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Their face is remembered on this device only.")
                        .font(Theme.italic(17)).foregroundStyle(Theme.textSecondary)
                    facePhotoButtons(purpose: .newPerson)
                    Spacer()
                }
                .padding(20)
                .presentationDetents([.medium])
            }
            .sheet(item: $pendingFace) { pending in
                VStack(spacing: 16) {
                    Image(uiImage: pending.crop).resizable().scaledToFill()
                        .frame(width: 96, height: 96).clipShape(Circle())
                    TextField("Name — Naveen, Vinu…", text: $newPersonName)
                        .font(Theme.ui(17)).multilineTextAlignment(.center)
                        .padding(.horizontal, 16).frame(minHeight: 52)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
                    Button {
                        let name = newPersonName.trimmingCharacters(in: .whitespaces)
                        guard !name.isEmpty else { return }
                        // Uploading a named photo names its whole
                        // cluster; matching a saved person merges.
                        let cluster = clusters().max {
                            FaceSearch.cosine(pending.embedding, $0.centroid)
                                < FaceSearch.cosine(pending.embedding, $1.centroid)
                        }
                        let embedding = cluster.flatMap {
                            FaceSearch.cosine(pending.embedding, $0.centroid)
                                >= FaceSearch.matchThreshold
                                ? FaceSearch.average($0.members
                                                     + [pending.embedding])
                                : nil
                        } ?? pending.embedding
                        let person = store.addPerson(
                            name: name, embedding: embedding,
                            faceJPEG: pending.crop.jpegData(compressionQuality: 0.8))
                        selectedPeople.insert(person.id)
                        newPersonName = ""
                        pendingFace = nil
                        if submittedQuery == nil { submit("photos") }
                    } label: { Label("Save person", systemImage: "checkmark") }
                    .buttonStyle(PrimaryButtonStyle())
                    Spacer()
                }
                .padding(20)
                .presentationDetents([.medium])
            }
            .alert("Rename", isPresented: Binding(
                get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $renameDraft)
                Button("Save") {
                    if let person = renaming,
                       !renameDraft.trimmingCharacters(in: .whitespaces).isEmpty {
                        store.renamePerson(person, to: renameDraft.trimmingCharacters(in: .whitespaces))
                    }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
            .alert("Name this person", isPresented: Binding(
                get: { namingCluster != nil },
                set: { if !$0 { namingCluster = nil } })) {
                TextField("Name — Naveen, Vinu…", text: $clusterNameDraft)
                Button("Save") {
                    if let cluster = namingCluster,
                       !clusterNameDraft.trimmingCharacters(in: .whitespaces).isEmpty {
                        let person = store.addPerson(
                            name: clusterNameDraft
                                .trimmingCharacters(in: .whitespaces),
                            embedding: cluster.centroid, faceJPEG: nil)
                        selectedClusters.remove(cluster.id)
                        selectedPeople.insert(person.id)
                    if submittedQuery == nil { submit("photos") }
                    }
                    namingCluster = nil
                    clusterNameDraft = ""
                }
                Button("Cancel", role: .cancel) { namingCluster = nil }
            }
            .alert("Is this you?", isPresented: Binding(
                get: { pendingMeCluster != nil },
                set: { if !$0 { pendingMeCluster = nil } })) {
                Button("Yes, that's me") {
                    if let cluster = pendingMeCluster {
                        store.adoptClusterAsMe(cluster)
                    }
                    pendingMeCluster = nil
                }
                Button("No", role: .cancel) { pendingMeCluster = nil }
            } message: {
                Text(pendingMeCluster.map {
                    "\($0.label) · \($0.photoCount) photos look like you."
                } ?? "")
            }
            .onChange(of: picked) { _, newValue in
                guard !newValue.isEmpty else { return }
                let selection = newValue
                picked = []
                Task { await importer.importItems(selection) }
            }
            .onChange(of: searchPicked) { _, newValue in
                guard let newValue else { return }
                searchPicked = nil
                Task {
                    if let data = try? await newValue.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        handleFacePhoto(image)
                    }
                }
            }
            .alert("Vault", isPresented: Binding(
                get: { store.lastError != nil },
                set: { if !$0 { store.lastError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(store.lastError ?? "")
            }
            .navigationDestination(item: $openedItem) { item in
                if item.kind == .photo {
                    PhotoDetailView(item: item)
                } else {
                    VideoDetailView(item: item)
                }
            }
        }
        .tint(Theme.accent)
    }

    // MARK: - Search tab (home)

    private var searchTab: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    DisplayTitle(word: "what are you", size: 52)
                    DisplayTitle(word: "looking for?", size: 52)
                    Hairline().frame(width: 56)
                    Text("Ask → scratch the blur to reveal → share only what you choose.")
                        .font(Theme.italic(19))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                searchField
                peopleChips
                if let submittedQuery {
                    resultsSection(for: submittedQuery)
                } else {
                    examplesSection
                }
                if store.items.isEmpty { emptyState }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 16)
        }
        .scrollContentBackground(.hidden)
    }

    private var searchField: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.accent)
            if personQuery != nil {
                HStack(spacing: 2) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 16)).foregroundStyle(Theme.accent)
                    Button { personQuery = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel("Clear person filter")
                }
                .padding(.leading, 6)
                .background(Theme.butter, in: Capsule())
            }
            TextField("", text: $queryText,
                      prompt: Text("show all images on my birthday")
                          .foregroundColor(Theme.textSecondary))
                .font(Theme.ui(16, weight: .regular))
                .foregroundStyle(Theme.textPrimary)
                .submitLabel(.search)
                .focused($searchFocused)
                .onSubmit { submit(queryText) }
            Menu {
                // Search only, not stored. Saving a person lives
                // under the People row as "Add person".
                Section("Search only · not stored") {
                    Button { facePurpose = .person; showSearchPicker = true } label: {
                        Label("Find by photo", systemImage: "person.crop.rectangle")
                    }
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { facePurpose = .person; showCamera = true } label: {
                            Label("Find by camera", systemImage: "camera")
                        }
                    }
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.paper)
                    .frame(width: 36, height: 36)
                    .background(Theme.accent, in: Circle())
            }
            .accessibilityLabel("Find by photo or camera. Search only, not stored")
            if submittedQuery != nil || !queryText.isEmpty {
                Button {
                    queryText = ""
                        submittedQuery = nil
                        selectedPeople = []
                        selectedClusters = []
                        selectedMe = false
                        personQuery = nil
                        reveals.clearAll()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .frame(minHeight: 56)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16)
            .stroke(searchFocused ? Theme.accent.opacity(0.7) : Theme.surfaceStroke,
                    lineWidth: 0.5))
    }

    private func submit(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { submit("everything"); return }
        if trimmed != submittedQuery { reveals.clearAll() }
        queryText = trimmed
        submittedQuery = trimmed
        searchFocused = false
    }

    private var examplesSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(title: "Try asking")
            ForEach(["show all images on my birthday",
                     "photos of me",
                     "golden temple",
                     "coffee",
                     "videos",
                     "screenshots",
                     "everything from this year"], id: \.self) { example in
                Button { submit(example) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "text.magnifyingglass")
                            .font(.system(size: 16))
                            .foregroundStyle(Theme.accent)
                            .frame(width: 24)
                        Text(example)
                            .font(Theme.body(21))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 8)
                        Image(systemName: "arrow.up.left")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                Divider().overlay(Theme.surfaceStroke)
            }
        }
    }

    // MARK: - Results (only after a filter)

    // Semantic queries rank by Vision-label confidence; plain
    // filter queries keep newest-first order. Kept out of the
    // ViewBuilder: control flow + one long chain timed out the
    // type checker.
    /// Unknown-person clusters from the index (named faces excluded).
    private func clusters() -> [FaceCluster] {
        var known = store.people.flatMap(\.allEmbeddings)
        known += store.selfEmbeddings
        return FaceClusters.compute(items: store.items, known: known)
    }

    private func computeResults(parsed: ParsedQuery,
                                chosen: [NamedPerson]) -> [VaultItem] {
        var filtered: [VaultItem] = store.items.filter(parsed.matches)
        if let personQuery {
            filtered = filtered.filter {
                FaceSearch.matches(item: $0, query: personQuery)
            }
        }
        // Intersection: photo must contain EVERY selected person.
        for person in chosen {
            filtered = filtered.filter {
                FaceSearch.matches(item: $0, query: person.allEmbeddings)
            }
        }
        if selectedMe, !store.selfEmbeddings.isEmpty {
            filtered = filtered.filter {
                FaceSearch.matches(item: $0, query: store.selfEmbeddings)
            }
        }
        for cluster in clusters() where selectedClusters.contains(cluster.id) {
            filtered = filtered.filter { cluster.matches($0) }
        }
        let scored: [(item: VaultItem, score: Float)] = filtered.map {
            (item: $0, score: parsed.score($0))
        }
        return scored.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.item.createdAt > b.item.createdAt
        }.map(\.item)
    }

    @ViewBuilder
    private func resultsSection(for query: String) -> some View {
        let parsed = parse(query)
        let chosen: [NamedPerson] = store.people.filter {
            selectedPeople.contains($0.id)
        }
        let results = computeResults(parsed: parsed, chosen: chosen)
        VStack(alignment: .leading, spacing: 16) {
            if !parsed.chips.isEmpty || !chosen.isEmpty || selectedMe {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(chipList(chosen: chosen, parsed: parsed), id: \.self) { chip in
                            Text(chip)
                                .font(Theme.ui(13))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 32)
                                .background(Theme.butter, in: Capsule())
                        }
                    }
                }
            }
            if parsed.needsSelf {
                mePrompt(needsBirthday: parsed.needsBirthday)
            } else if parsed.needsBirthday {
                birthdayPrompt
            } else {
                SectionHeader(title: peopleSummary(chosen: chosen,
                                                   count: results.count)
                                  ?? "Found",
                              detail: "\(store.items.count) in vault · searching all")
                if results.isEmpty {
                    closestMatches(chosen: chosen)
                    Text("No matches above the threshold.")
                        .font(Theme.italic(19))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    gallery(items: results)
                }
            }
        }
    }

    /// Ranked closest faces when nothing passes the threshold —
    /// never a silent 0. Scores shown so weak matches are honest.
    @ViewBuilder
    private func closestMatches(chosen: [NamedPerson]) -> some View {
        let query: [[Float]] = (personQuery ?? [])
            + chosen.flatMap(\.allEmbeddings)
            + (selectedMe ? store.selfEmbeddings : [])
            + clusters().filter { selectedClusters.contains($0.id) }
                .map(\.centroid)
        if !query.isEmpty {
            let ranked = store.items
                .map { (item: $0, score: FaceSearch.bestScore(item: $0, query: query)) }
                .filter { $0.score > 0.05 }
                .sorted { $0.score > $1.score }
                .prefix(6)
            if !ranked.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: "Closest matches",
                                  detail: "below threshold")
                    ForEach(Array(ranked), id: \.item.id) { entry in
                        HStack {
                            Text(entry.item.createdAt.formatted(
                                date: .abbreviated, time: .omitted))
                                .font(Theme.ui(14))
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                            Text(String(format: "%.3f", entry.score))
                                .font(Theme.ui(14))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    gallery(items: ranked.map(\.item))
                }
            }
        }
    }

    private var birthdayPrompt: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("When is your birthday?")
                .font(Theme.ui(17))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.8)
            Text("On this device only.")
                .font(Theme.italic(17))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            DatePicker("Birthday", selection: $birthdayDraft,
                       displayedComponents: .date)
                .datePickerStyle(.compact)
                .labelsHidden()
                .tint(Theme.accent)
            Button { saveBirthday(birthdayDraft) } label: {
                Label("Save birthday", systemImage: "birthday.cake")
            }
            .buttonStyle(PrimaryButtonStyle())
        }
        .vaultCard()
    }

    private func saveBirthday(_ date: Date) {
        let parts = Calendar.current.dateComponents([.month, .day], from: date)
        birthdayMonth = parts.month ?? 0
        birthdayDay = parts.day ?? 0
    }

    /// Clean results grid: small gaps, 6pt corners, natural aspect,
    /// grouped under date headers. Rectangles only.
    private func gallery(items: [VaultItem]) -> some View {
        let groups = Dictionary(grouping: items) { item in
            Calendar.current.dateComponents([.year, .month], from: item.createdAt)
        }
        let keys = groups.keys.sorted {
            ($0.year ?? 0, $0.month ?? 0) > ($1.year ?? 0, $1.month ?? 0)
        }
        return VStack(alignment: .leading, spacing: 24) {
            // Honest by design: results are frosted thumbnails. No archive
            // tile is decoded until the user draws on a photo to reveal.
            Text("Blurred · scratch here, or tap to open")
                .font(Theme.italic(16)).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(keys, id: \.self) { key in
                let group = groups[key] ?? []
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: monthTitle(key),
                                  detail: "\(group.count)")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3),
                                             count: 3),
                              spacing: 3) {
                        ForEach(group) { item in
                            ThumbView(item: item) { openedItem = item }
                                .contextMenu {
                                    ForEach(clusters().filter {
                                        selectedClusters.contains($0.id)
                                    }) { cluster in
                                        Button(role: .destructive) {
                                            store.removeFaces(
                                                itemID: item.id,
                                                matching: cluster.centroid)
                                    } label: {
                                            Label("Not \(cluster.label) here",
                                                  systemImage: "person.slash")
                                        }
                                    }
                                }
                        }
                    }
                }
            }
        }
    }

    private func monthTitle(_ parts: DateComponents) -> String {
        guard let date = Calendar.current.date(from: parts) else { return "Undated" }
        return date.formatted(.dateTime.month(.wide).year())
    }

    // MARK: - Query parsing (on-device, index only)

    private struct ParsedQuery {
        var chips: [String] = []
        var needsBirthday = false
        var needsSelf = false
        var matches: (VaultItem) -> Bool = { _ in true }
        var score: (VaultItem) -> Float = { _ in 0 }
    }

    private func parse(_ query: String) -> ParsedQuery {
        let calendar = Calendar.current
        let words = query.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        let wordSet = Set(words)
        var parsed = ParsedQuery()
        var predicates: [(VaultItem) -> Bool] = []
        var consumed = Set<String>()

        func consume(_ candidates: [String]) -> Bool {
            let hit = candidates.filter { wordSet.contains($0) }
            consumed.formUnion(hit)
            return !hit.isEmpty
        }

        let wantsMe = wordSet.contains("me") || wordSet.contains("myself")
        if consume(["birthday", "bday"]) {
            if birthdayMonth == 0 {
                parsed.needsBirthday = true
                parsed.chips.append("My birthday")
            } else {
                let month = birthdayMonth, day = birthdayDay
                predicates.append {
                    let p = calendar.dateComponents([.month, .day], from: $0.createdAt)
                    return p.month == month && p.day == day
                }
                let name = calendar.monthSymbols[max(0, min(11, month - 1))]
                parsed.chips.append("Birthday · \(day) \(name)")
            }
        }
        if consume(["screenshot", "screenshots"]) {
            predicates.append { $0.isScreenshot == true }
            parsed.chips.append("Screenshots")
        } else if consume(["video", "videos", "film", "films", "movie", "movies", "clip", "clips"]) {
            predicates.append { $0.kind == .video }
            parsed.chips.append("Videos")
        } else if consume(["photo", "photos", "image", "images", "picture", "pictures"]) {
            predicates.append { $0.kind == .photo }
            parsed.chips.append("Photos")
        }
        // "me" / "my birthday" mean a specific person: the enrolled
        // self embedding, never just "has a face". Not enrolled yet?
        // Prompt inline to upload/take a photo first.
        if wantsMe || parsed.chips.contains(where: { $0.hasPrefix("Birthday") || $0 == "My birthday" }) {
            _ = consume(["me", "myself"])
            if !store.selfEmbeddings.isEmpty {
                let mine = store.selfEmbeddings
                predicates.append { FaceSearch.matches(item: $0, query: mine) }
                parsed.chips.append("Me")
            } else {
                parsed.needsSelf = true
            }
        } else if consume(["people", "person", "face", "faces", "friend", "friends"]) {
            predicates.append { !$0.faceEmbeddings.isEmpty }
            parsed.chips.append("With people")
        }
        // Time: explicit year, this/last year, month names, today.
        let thisYear = calendar.component(.year, from: Date())
        if consume(["this"]) && consume(["year"]) {
            predicates.append { calendar.component(.year, from: $0.createdAt) == thisYear }
            parsed.chips.append("\(thisYear)")
        } else if consume(["last"]) && consume(["year"]) {
            predicates.append { calendar.component(.year, from: $0.createdAt) == thisYear - 1 }
            parsed.chips.append("\(thisYear - 1)")
        }
        for word in words where word.count == 4 {
            if let year = Int(word), (1990...2100).contains(year) {
                consumed.insert(word)
                predicates.append { calendar.component(.year, from: $0.createdAt) == year }
                parsed.chips.append(word)
            }
        }
        for (index, symbol) in calendar.monthSymbols.enumerated() {
            let name = symbol.lowercased()
            if wordSet.contains(name) || wordSet.contains(String(name.prefix(3))) {
                consumed.insert(name)
                consumed.insert(String(name.prefix(3)))
                predicates.append { calendar.component(.month, from: $0.createdAt) == index + 1 }
                parsed.chips.append(symbol)
            }
        }
        if consume(["today"]) {
            predicates.append { calendar.isDateInToday($0.createdAt) }
            parsed.chips.append("Today")
        }
        // Saved names: "me and Naveen" = intersection of both faces.
        for person in store.people {
            let nameWords = person.name.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
            if !nameWords.isEmpty, nameWords.allSatisfy({ wordSet.contains($0) }) {
                consumed.formUnion(nameWords)
                let embeddings = person.allEmbeddings
                predicates.append { FaceSearch.matches(item: $0, query: embeddings) }
                parsed.chips.append(person.name)
            }
        }
        _ = consume(["everything", "all", "show", "find", "get", "give",
                     "the", "a", "an", "of", "on", "in", "from", "my",
                     "with", "and", "please", "vault", "items", "item"])
        // Whatever is left is a semantic query: matched against Vision
        // labels + OCR + name/place in the index, with synonym
        // expansion ("temple" also matches building/structure), ranked
        // by confidence. Never by decoding media.
        let leftover = words.filter { !consumed.contains($0) && $0.count >= 3 }
        if !leftover.isEmpty {
            predicates.append { SemanticSearch.score(item: $0, terms: leftover) > 0 }
            parsed.score = { SemanticSearch.score(item: $0, terms: leftover) }
            parsed.chips.append("meaning: \(leftover.joined(separator: " "))")
        }
        if parsed.chips.isEmpty { parsed.chips.append("Everything") }
        parsed.matches = { item in predicates.allSatisfy { $0(item) } }
        return parsed
    }

    // MARK: - Storage tab

    private var storageTab: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                header(title: "storage", subtitle: "One sealed blob.")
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
                SectionHeader(title: "About you")
                selfSetting
                birthdaySetting
                SectionHeader(title: "Index")
                diagnostics
                SectionHeader(title: "Security")
                VStack(spacing: 0) {
                    infoRow(icon: "lock.fill", title: "Biometric lock",
                            detail: "Auto-locks")
                    Divider().overlay(Theme.surfaceStroke)
                    infoRow(icon: "lock.shield", title: "AES-256-GCM encryption",
                            detail: "Key in Keychain")
                    Divider().overlay(Theme.surfaceStroke)
                    infoRow(icon: "iphone", title: "On this device only",
                            detail: "No cloud, no network")
                }
                .vaultCard(padding: 16)
                Button { lock.lock() } label: {
                    Label("Lock vault", systemImage: "lock.fill")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 16)
        }
        .scrollContentBackground(.hidden)
    }

    /// Diagnostics live here only — indexing is otherwise invisible.
    private var diagnostics: some View {
        let indexed = store.items.filter {
            $0.indexVersion == BackgroundIndexer.currentVersion
        }
        let faces = store.items.reduce(0) { $0 + $1.faceEmbeddings.count }
        let times = indexed.compactMap(\.indexMs).filter { $0 > 0 }.sorted()
        let median = times.isEmpty ? nil : times[times.count / 2]
        let meEmbeddings = store.selfEmbeddings
        let nearestMe: Float? = meEmbeddings.isEmpty ? nil
            : store.items.map { FaceSearch.bestScore(item: $0, query: meEmbeddings) }
                .max()
        return VStack(spacing: 0) {
            statRow("Face model", "SFace · 128-d · on-device")
            Divider().overlay(Theme.surfaceStroke)
            statRow("Match threshold",
                    String(format: "cosine ≥ %.3f", FaceSearch.matchThreshold))
            Divider().overlay(Theme.surfaceStroke)
            statRow("Faces found", "\(faces)")
            Divider().overlay(Theme.surfaceStroke)
            statRow("Indexed", "\(indexed.count) of \(store.items.count)")
            Divider().overlay(Theme.surfaceStroke)
            statRow("Index time / photo",
                    median.map { String(format: "%.0f ms median", $0) } ?? "—")
            Divider().overlay(Theme.surfaceStroke)
            statRow("Me", meEmbeddings.isEmpty
                    ? "needs re-enroll"
                    : nearestMe.map {
                        String(format: "nearest %.3f · %d photo(s) enrolled",
                               $0, meEmbeddings.count)
                      } ?? "enrolled")
        }
        .vaultCard(padding: 16)
    }

    private var birthdaySetting: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "birthday.cake")
                    .font(.system(size: 20))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("My birthday")
                        .font(Theme.ui(15))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(birthdayMonth == 0
                         ? "Not set"
                         : "For “my birthday” search")
                        .font(Theme.ui(13, weight: .regular))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            DatePicker("Birthday", selection: $birthdayDraft,
                       displayedComponents: .date)
                .datePickerStyle(.compact)
                .labelsHidden()
                .tint(Theme.accent)
                .onChange(of: birthdayDraft) { _, newValue in
                    if birthdayMonth != 0 { saveBirthday(newValue) }
                }
            if birthdayMonth == 0 {
                Button { saveBirthday(birthdayDraft) } label: {
                    Label("Save birthday", systemImage: "checkmark")
                }
                .buttonStyle(PrimaryButtonStyle())
            } else {
                Button {
                    birthdayMonth = 0
                    birthdayDay = 0
                } label: {
                    Label("Clear birthday", systemImage: "xmark")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
        .vaultCard(padding: 16)
        .onAppear {
            if birthdayMonth != 0 {
                var parts = DateComponents()
                parts.month = birthdayMonth
                parts.day = birthdayDay
                parts.year = Calendar.current.component(.year, from: Date())
                if let date = Calendar.current.date(from: parts) {
                    birthdayDraft = date
                }
            }
        }
    }

    // MARK: - Pieces

    private func header(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            DisplayTitle(word: title, size: 56)
            Hairline().frame(width: 56)
            Text(subtitle)
                .font(Theme.italic(19))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Storage hero: original → vault, % saved, slim sage meter.
    private var storageHero: some View {
        let original = max(store.totalOriginalBytes, 1)
        let saved = max(0, store.totalOriginalBytes - store.totalVaultBytes)
        let percent = store.items.isEmpty ? 0 : Int((Double(saved) / Double(original) * 100).rounded())
        let fraction = store.items.isEmpty ? 0 : min(1, Double(store.totalVaultBytes) / Double(original))
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                GalleryLabel(text: "Storage saved", color: Theme.accent)
                Spacer(minLength: 8)
                Text("\(percent)%")
                    .font(Theme.display(40))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            Text(store.items.isEmpty
                 ? "Add photos to begin."
                 : "\(bytes(store.totalOriginalBytes)) → \(bytes(store.totalVaultBytes)) · \(bytes(saved)) back")
                .font(Theme.ui(15, weight: .regular))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.75)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.textPrimary.opacity(0.14))
                    Capsule().fill(Theme.accent)
                        .frame(width: max(6, geo.size.width * fraction))
                }
            }
            .frame(height: 6)
            GalleryLabel(text: "One blob · sealed · on this device")
        }
        .vaultCard()
    }

    private var emptyState: some View {
        VStack(spacing: 20) {
            SoftBlobShape()
                .fill(Theme.accentSoft.opacity(0.8))
                .frame(width: 58, height: 58)
            Text("Nothing sealed yet.")
                .font(Theme.italic(21))
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textSecondary)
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

    private func statRow(_ title: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Text(title).font(Theme.ui(15, weight: .regular))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            Text(value).font(Theme.ui(15))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.vertical, 12)
    }

    private func infoRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundStyle(Theme.accent)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.ui(15))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Text(detail).font(Theme.ui(13, weight: .regular))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
    }

    private var importBanner: some View {
        HStack(spacing: 12) {
            ProgressView().tint(Theme.accent)
            Text(importer.progressText)
                .font(Theme.ui(14, weight: .regular))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Theme.paperDeep.opacity(0.85))
    }

    // MARK: - Tab bar (Search · Add · Storage · Lock)

    /// Minimal, perfectly aligned: four equal-width items, identical
    /// icon/label baseline and height, flush to the bottom edge.
    private func tabBar(bottomInset: CGFloat) -> some View {
        HStack(spacing: 0) {
            tabButton(.search, "Search", "magnifyingglass")
            Button { showImporter = true } label: {
                tabLabel("Add photos", "plus", selected: false)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Add photos and films")
            .frame(maxWidth: .infinity)
            tabButton(.storage, "Storage", "internaldrive")
            Button {
                personQuery = nil  // ephemeral face: discarded on lock
                lock.lock()
            } label: {
                tabLabel("Lock", "lock", selected: false)
            }
            .buttonStyle(PressableStyle())
            .frame(maxWidth: .infinity)
        }
        .padding(.top, 6)
        .padding(.bottom, max(4, bottomInset - 2))
        .background(Theme.paper.opacity(0.92))
        .overlay(alignment: .top) { Hairline().opacity(0.5) }
    }

    private func tabButton(_ target: Tab, _ title: String, _ icon: String) -> some View {
        Button { tab = target } label: {
            tabLabel(title, icon, selected: tab == target)
        }
        .buttonStyle(PressableStyle())
        .frame(maxWidth: .infinity)
    }

    private func tabLabel(_ title: String, _ icon: String, selected: Bool) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: selected ? .semibold : .regular))
                .frame(height: 24)
            Text(title)
                .font(Theme.ui(10, weight: selected ? .semibold : .regular))
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(height: 12)
        }
        .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
        .frame(maxWidth: .infinity, minHeight: 48)
        .contentShape(Rectangle())
    }

    /// One path for uploaded and camera face photos. Embeddings are
    /// computed on-device; the photo itself is never stored. Search
    /// use (.person) is ephemeral; only .newPerson/.me/.replacePerson
    /// persist, and only after the user's explicit Save.
    private func handleFacePhoto(_ image: UIImage) {
        let query = FaceSearch.embeddings(in: image)
        guard let first = query.first else {
            store.lastError = "No face found in that photo."
            return
        }
        switch facePurpose {
        case .newPerson:
            showAddPerson = false
            if let face = FaceSearch.largestFace(in: image) {
                pendingFace = PendingFace(embedding: face.embedding, crop: face.crop)
            } else { store.lastError = "No face found in that photo." }
        case .replacePerson(let id):
            if let person = store.people.first(where: { $0.id == id }),
               let face = FaceSearch.largestFace(in: image) {
                store.replacePersonPhoto(person, embedding: face.embedding,
                                         faceJPEG: face.crop.jpegData(compressionQuality: 0.8))
            } else { store.lastError = "No face found in that photo." }
        case .me:
            store.setSelfEmbedding(first)
            if let hint = FaceSearch.enrollmentHint(in: image) {
                store.lastError = hint
            }
            // Cluster-first: if an unknown cluster is close, ask
            // "is this you?" instead of silently matching nothing.
            if let nearest = clusters().max(by: {
                FaceSearch.cosine(first, $0.centroid)
                    < FaceSearch.cosine(first, $1.centroid)
            }), FaceSearch.cosine(first, nearest.centroid) >= 0.20 {
                pendingMeCluster = nearest
            }
        case .person:
            personQuery = query
            if submittedQuery == nil { submit(queryText.isEmpty ? "photos" : queryText) }
        }
    }

    /// Upload / take-photo buttons; camera hidden where unavailable
    /// (e.g. Mac Catalyst without a camera).
    private func facePhotoButtons(purpose: FacePurpose) -> some View {
        HStack(spacing: 12) {
            Button {
                facePurpose = purpose
                showAddPerson = false
                showSearchPicker = true
            } label: {
                Label("Upload photo", systemImage: "person.crop.rectangle")
            }
            .buttonStyle(PrimaryButtonStyle())
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button {
                    facePurpose = purpose
                    showAddPerson = false
                    showCamera = true
                } label: {
                    Label("Take photo", systemImage: "camera")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    /// Inline "who is me?" enrollment, shown right after a me/birthday
    /// question when no self face is enrolled yet.
    private func mePrompt(needsBirthday: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Who is “me”?")
                .font(Theme.ui(17))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.8)
            Text("Upload or take your photo. On this device only.")
                .font(Theme.italic(17))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            facePhotoButtons(purpose: .me)
            if needsBirthday {
                Text("When is your birthday?")
                    .font(Theme.ui(17))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                DatePicker("Birthday", selection: $birthdayDraft,
                           displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .labelsHidden()
                    .tint(Theme.accent)
                Button { saveBirthday(birthdayDraft) } label: {
                    Label("Save birthday", systemImage: "birthday.cake")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
        .vaultCard()
    }

    private var selfSetting: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 20))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("My photo")
                        .font(Theme.ui(15))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(store.selfEmbedding == nil
                         ? "Not set — “photos of me” will ask"
                         : "For “photos of me” search")
                        .font(Theme.ui(13, weight: .regular))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            facePhotoButtons(purpose: .me)
            if store.selfEmbedding != nil {
                Button { store.setSelfEmbedding(nil) } label: {
                    Label("Remove my photo", systemImage: "xmark")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
        .vaultCard(padding: 16)
    }

    /// People suggestions below the search bar: face+name chips,
    /// tap to multi-select (intersection). Long-press: rename / new
    /// photo / remove. Primary people UI; no side rail.
    private var peopleChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if store.selfEmbedding != nil {
                    personChip(name: "Me", image: nil, selected: selectedMe) {
                        selectedMe.toggle()
                        if submittedQuery == nil { submit("photos") }
                    }
                }
                ForEach(store.people) { person in
                    personChip(name: person.name,
                               image: store.faceThumbData(person).flatMap { UIImage(data: $0) },
                               selected: selectedPeople.contains(person.id)) {
                        if selectedPeople.contains(person.id) {
                            selectedPeople.remove(person.id)
                        } else {
                            selectedPeople.insert(person.id)
                            if submittedQuery == nil { submit("photos") }
                        }
                    }
                    .contextMenu {
                        Button { renameDraft = person.name; renaming = person } label: {
                            Label("Rename", systemImage: "pencil")
                        }
                        Button {
                            facePurpose = .replacePerson(person.id)
                            showSearchPicker = true
                        } label: { Label("New photo", systemImage: "camera") }
                        Button(role: .destructive) {
                            selectedPeople.remove(person.id)
                            store.removePerson(person)
                        } label: { Label("Remove", systemImage: "trash") }
                    }
                }
                ForEach(clusters()) { cluster in
                    personChip(name: "\(cluster.label) · \(cluster.photoCount)",
                               image: nil,
                               selected: selectedClusters.contains(cluster.id)) {
                        if selectedClusters.contains(cluster.id) {
                            selectedClusters.remove(cluster.id)
                        } else {
                            selectedClusters.insert(cluster.id)
                        if submittedQuery == nil { submit("photos") }
                        }
                    }
                    .contextMenu {
                        Button {
                            clusterNameDraft = ""
                            namingCluster = cluster
                    } label: { Label("Name this person", systemImage: "pencil") }
                        if !store.people.isEmpty {
                            Menu("Merge into") {
                                ForEach(store.people) { person in
                                    Button(person.name) {
                                        store.mergeIntoPerson(
                                            person, embedding: cluster.centroid)
                                        selectedClusters.remove(cluster.id)
                                    }
                                }
                            }
                        }
                    }
                }
                Button { submit("everything") } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.grid.3x3")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Show all · \(store.items.count) in vault")
                            .font(Theme.ui(13))
                    }
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 12).frame(minHeight: 40)
                    .background(Theme.surface, in: Capsule())
                    .overlay(Capsule().stroke(Theme.surfaceStroke, lineWidth: 0.5))
                }
                .buttonStyle(PressableStyle())
                Button { showAddPerson = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus").font(.system(size: 13, weight: .semibold))
                        Text("Add person").font(Theme.ui(13))
                    }
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 12).frame(minHeight: 40)
                    .background(Theme.surface, in: Capsule())
                    .overlay(Capsule().stroke(Theme.surfaceStroke, lineWidth: 0.5))
                }
                .buttonStyle(PressableStyle())
            }
            .padding(.vertical, 2)
        }
    }

    private func personChip(name: String, image: UIImage?, selected: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Group {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 26)).foregroundStyle(Theme.accent)
                    }
                }
                .frame(width: 28, height: 28).clipShape(Circle())
                Text(name).font(Theme.ui(13, weight: selected ? .semibold : .regular))
                    .lineLimit(1).minimumScaleFactor(0.8)
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                }
            }
            .foregroundStyle(selected ? Theme.paper : Theme.textPrimary)
            .padding(.leading, 6).padding(.trailing, 12).frame(minHeight: 40)
            .background(selected ? Theme.accent : Theme.surface, in: Capsule())
            .overlay(Capsule().stroke(Theme.surfaceStroke, lineWidth: 0.5))
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("\(name)\(selected ? ", selected" : "")")
    }

    /// "Naveen · 12 photos" / "Naveen and Vinu · 2 photos".
    /// Single tap = that person alone; multiple = photos with all.
    private func peopleSummary(chosen: [NamedPerson], count: Int) -> String? {
        let names = (selectedMe ? ["Me"] : []) + chosen.map(\.name)
            + clusters().filter { selectedClusters.contains($0.id) }
                .map(\.label)
        guard !names.isEmpty else { return nil }
        let joined = names.count == 1 ? names[0]
            : names.dropLast().joined(separator: ", ") + " and " + names.last!
        return "\(joined) · \(count) photo\(count == 1 ? "" : "s")"
    }

    private func chipList(chosen: [NamedPerson], parsed: ParsedQuery) -> [String] {
        var seen = Set<String>()
        return ((selectedMe ? ["Me"] : []) + chosen.map(\.name)
            + clusters().filter { selectedClusters.contains($0.id) }
                .map(\.label) + parsed.chips)
            .filter { seen.insert($0).inserted }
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

/// Blurred thumbnail decrypted in memory only; plaintext never on disk.
/// Clean rectangle: natural aspect (clamped), 6pt corners, hairline edge.
struct ThumbView: View {
    @EnvironmentObject private var store: VaultStore
    @EnvironmentObject private var reveals: RevealSession
    let item: VaultItem
    var onOpen: () -> Void = {}
    @State private var image: UIImage?
    @State private var lastPoint: CGPoint?
    @State private var scratching = false
    @State private var rejectedVertical = false
    @State private var scratchPoint: CGPoint?

    private var aspect: CGFloat {
        guard item.height > 0 else { return 1 }
        return min(1.6, max(0.6, CGFloat(item.width) / CGFloat(item.height)))
    }

    var body: some View {
        ZStack {
            if let image {
                // Frosted: the thumbnail upscaled + blurred. Recognizable
                // as a memory, useless as a photograph — decoding is a
                // deliberate act inside the photo, not a browsing effect.
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 14)
                    .scaleEffect(1.18)   // hide blur edge fade
            } else {
                Theme.dusk.opacity(0.35)
            }
            // What you already scratched this session stays sharp here,
            // so picking from the gallery is easy. Rest stays blurred.
            if let reveal = reveals.reveal(for: item), !reveal.tiles.isEmpty {
                GeometryReader { geo in
                    let size = geo.size
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(reveal.tiles.keys), id: \.self) { tile in
                            if let tileImage = reveal.tiles[tile] {
                                Image(uiImage: tileImage).resizable()
                                    .frame(width: tileImage.size.width / CGFloat(item.width) * size.width,
                                           height: tileImage.size.height / CGFloat(item.height) * size.height)
                                    .offset(x: CGFloat(tile.col * item.tileSize) / CGFloat(item.width) * size.width,
                                            y: CGFloat(tile.row * item.tileSize) / CGFloat(item.height) * size.height)
                            }
                        }
                    }
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .mask {
                        Canvas { context, canvasSize in
                            let brush = canvasSize.width * RevealSession.brushFraction
                            for stroke in reveal.strokes where stroke.count > 1 {
                                var path = Path()
                                path.move(to: CGPoint(x: stroke[0].x * canvasSize.width,
                                                      y: stroke[0].y * canvasSize.height))
                                for point in stroke.dropFirst() {
                                    path.addLine(to: CGPoint(x: point.x * canvasSize.width,
                                                             y: point.y * canvasSize.height))
                                }
                                context.stroke(path, with: .color(.white),
                                               style: StrokeStyle(lineWidth: brush,
                                                                  lineCap: .round,
                                                                  lineJoin: .round))
                            }
                            for stroke in reveal.strokes where stroke.count == 1 {
                                let c = CGPoint(x: stroke[0].x * canvasSize.width,
                                                y: stroke[0].y * canvasSize.height)
                                context.fill(Path(ellipseIn: CGRect(
                                    x: c.x - brush / 2, y: c.y - brush / 2,
                                    width: brush, height: brush)), with: .color(.white))
                            }
                        }
                    }
                    VStack {
                        Spacer()
                        HStack {
                            Text("\(Int(reveals.fraction(for: item) * 100))% revealed")
                                .font(Theme.ui(11))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .frame(minHeight: 22)
                                .background(Theme.butter, in: Capsule())
                            Spacer()
                        }
                    }
                    .padding(6)
                }
            }
            if item.kind == .video {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(Color.white.opacity(0.95))
                    .shadow(radius: 4)
            }
        }
        .aspectRatio(aspect, contentMode: .fill)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6)
            .stroke(Theme.surfaceStroke, lineWidth: 0.5))
        .contentShape(RoundedRectangle(cornerRadius: 6))
        // Tap opens full; drag scratches right here in the gallery.
        // Simultaneous with scroll: a vertical-dominant drag scrolls
        // the page instead of scratching.
        .onTapGesture { if !scratching { onOpen() } }
        .simultaneousGesture(
            DragGesture(minimumDistance: 10)
                .onChanged { value in
                    guard item.kind == .photo, !rejectedVertical else { return }
                    let size = value.startLocation
                    _ = size
                    if lastPoint == nil {
                        let t = value.translation
                        if abs(t.height) > abs(t.width) * 1.5 {
                            rejectedVertical = true
                            return
                        }
                        scratching = true
                    }
                    // Normalized via tile frame stored in startLocation
                    // space: use location / (location - translation +
                    // start offset) is unavailable, so geometry below.
                    scratchPoint = value.location
                }
                .onEnded { _ in
                    lastPoint = nil
                    rejectedVertical = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        scratching = false
                    }
                }
        )
        .background(GeometryReader { geo in
            Color.clear.onChange(of: scratchPoint) { _, point in
                guard scratching, let point, geo.size.width > 0 else { return }
                let p = CGPoint(
                    x: min(1, max(0, point.x / geo.size.width)),
                    y: min(1, max(0, point.y / geo.size.height)))
                reveals.scratch(item: item, store: store,
                                from: lastPoint ?? p, to: p,
                                newStroke: lastPoint == nil)
                lastPoint = p
            }
        })
        .task {
            if let data = try? store.readChunk(item.thumbFile) {
                image = UIImage(data: data)
            }
        }
    }
}

/// First-launch navigation tutorial: three cards, few words, once.
/// Ask -> Scratch -> Share. Skip anytime.
struct TutorialView: View {
    var onDone: () -> Void
    @State private var page = 0

    private let cards: [(icon: String, word: String, line: String)] = [
        ("text.magnifyingglass", "Ask", "Type what you want.\n+ finds by photo · search only, not stored."),
        ("scribble", "Scratch", "Results stay blurred.\nScratch a photo to reveal it."),
        ("square.and.arrow.up", "Share", "Share only what you revealed.\nThe rest stays sealed."),
    ]

    var body: some View {
        ZStack {
            SurrealBackground(showOrb: true)
            VStack(spacing: 20) {
                HStack {
                    Spacer()
                    Button("Skip") { onDone() }
                        .font(Theme.ui(15))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(minWidth: 64, minHeight: 48)
                }
                TabView(selection: $page) {
                    ForEach(Array(cards.enumerated()), id: \.offset) { index, card in
                        VStack(spacing: 18) {
                            Image(systemName: card.icon)
                                .font(.system(size: 44, weight: .light))
                                .foregroundStyle(Theme.accent)
                            DisplayTitle(word: card.word.lowercased(), size: 56)
                            Text(card.line)
                                .font(Theme.italic(19))
                                .foregroundStyle(Theme.textSecondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 32)
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .indexViewStyle(.page(backgroundDisplayMode: .always))
                Button {
                    if page < cards.count - 1 { page += 1 } else { onDone() }
                } label: {
                    Label(page < cards.count - 1 ? "Next" : "Begin",
                          systemImage: "arrow.right")
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .padding(.horizontal, 20)
        }
    }
}


/// Realtime camera capture for person/me search. The captured photo is
/// turned into a face embedding on-device and never stored.
struct CameraPicker: UIViewControllerRepresentable {
    var onDone: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraDevice = .front
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController,
                                context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate,
                             UINavigationControllerDelegate {
        let onDone: (UIImage?) -> Void
        init(onDone: @escaping (UIImage?) -> Void) { self.onDone = onDone }
        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            onDone(info[.originalImage] as? UIImage)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onDone(nil)
        }
    }
}
