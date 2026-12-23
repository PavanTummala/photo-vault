import Foundation

/// One Vision scene/object label with confidence, stored in the index
/// for semantic search (optional in the manifest: older items decode).
struct SemanticLabel: Codable, Hashable {
    var label: String
    var confidence: Float
}

struct TileRef: Codable, Hashable {
    var row: Int
    var col: Int
    var file: String      // encrypted chunk filename inside the vault
    var sha256: String    // hash of the *ciphertext* chunk
}

struct VaultItem: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case photo, video }
    var id: UUID
    var kind: Kind
    var name: String
    var createdAt: Date
    var width: Int
    var height: Int
    var originalBytes: Int
    var vaultBytes: Int
    var thumbFile: String
    /// Photos: HEIC tiles are the archive. Videos: single HEVC chunk in `mediaFile`.
    var tiles: [TileRef] = []
    var tileSize: Int = 640
    var mediaFile: String?
    var mediaSHA256: String?
    var proxyFile: String?
    var storyboardFiles: [String] = []
    var duration: Double?
    /// Vision feature-print embeddings (one per detected face), for search.
    var faceEmbeddings: [[Float]] = []
    /// PHAsset local identifier, kept only to offer verified delete-originals.
    var assetIdentifier: String?
    /// Screenshot subtype captured at import (nil for older items).
    var isScreenshot: Bool?
    /// Place label if known at import; matched by text search.
    var placeName: String?
    /// Vision classification labels (semantic search index; nil = older item).
    var semanticLabels: [SemanticLabel]?
    /// OCR text found at import (screenshots/documents; nil = older item).
    var ocrText: String?
    /// SHA-256 of source bytes: identical photos copy the index.
    var contentHash: String?
    /// Index pipeline version; nil/older = background (re)index pending.
    /// A failed/0-face attempt never sets this, so it retries on unlock.
    var indexVersion: Int?
    /// Last indexing time for this item (Storage diagnostics only).
    var indexMs: Double?
}

/// A person the user saved by name (Naveen, Vinu…): face embedding +
/// encrypted face-crop thumbnail chunk. Only inside the encrypted
/// manifest/vault, on this device, remembered across launches.
struct NamedPerson: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var embedding: [Float]
    /// Every enrollment/member embedding; matching uses the closest.
    var memberEmbeddings: [[Float]]?
    var faceThumbFile: String?
    var allEmbeddings: [[Float]] { memberEmbeddings ?? [embedding] }
}

struct VaultManifest: Codable {
    var version: Int = 1
    var items: [VaultItem] = []
    /// Enrolled "me" face embedding (optional: older manifests decode).
    /// Lives only inside this encrypted manifest, on this device.
    var selfEmbedding: [Float]?
    /// Multiple Me enrollments (camera + uploads); closest wins.
    var selfEmbeddings: [[Float]]?
    /// Saved named people (optional: older manifests decode).
    var people: [NamedPerson]?
}

/// Encrypted on-disk vault in Application Support.
///
/// - Every file (manifest included) is AES-GCM ciphertext written with
///   `NSFileProtectionComplete`: unreadable while the device is locked,
///   even to someone with filesystem access.
/// - The vault directory is excluded from iCloud/device backup by default,
///   so encrypted photos don't silently leave the device via backup.
///   (Trade-off documented in SECURITY.md: deleting the app deletes the
///   vault; export a backup yourself if you want one.)
/// - No network code exists anywhere in this app.
@MainActor
final class VaultStore: ObservableObject {
    @Published private(set) var items: [VaultItem] = []
    /// "Me" embedding for photos-of-me / my-birthday search.
    @Published private(set) var selfEmbedding: [Float]?
    @Published private(set) var selfEmbeddings: [[Float]] = []
    @Published private(set) var people: [NamedPerson] = []
    @Published var lastError: String?

    let rootURL: URL
    private var manifestURL: URL { rootURL.appendingPathComponent("manifest.enc") }

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        rootURL = support.appendingPathComponent("Vault", isDirectory: true)
        try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        protect(rootURL)
        excludeFromBackup(rootURL)
    }

    // MARK: - Manifest (encrypted)

    func load() {
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            items = []
            return
        }
        do {
            let cipher = try Data(contentsOf: manifestURL)
            let plain = try CryptoBox.open(cipher)
            let manifest = try JSONDecoder().decode(VaultManifest.self, from: plain)
            // Strict version check: refuse unknown future formats rather
            // than guessing at untrusted/corrupt data.
            guard manifest.version == 1 else {
                throw VaultError.integrityFailure("manifest version \(manifest.version)")
            }
            items = manifest.items.sorted { $0.createdAt > $1.createdAt }
            selfEmbedding = manifest.selfEmbedding
            selfEmbeddings = manifest.selfEmbeddings
                ?? manifest.selfEmbedding.map { [$0] } ?? []
            people = manifest.people ?? []
        } catch {
            lastError = error.localizedDescription
        }
    }

    func save() {
        do {
            let manifest = VaultManifest(items: items, selfEmbedding: selfEmbedding,
                                         selfEmbeddings: selfEmbeddings,
                                         people: people)
            let plain = try JSONEncoder().encode(manifest)
            try writeProtected(try CryptoBox.seal(plain), to: manifestURL)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func setSelfEmbedding(_ embedding: [Float]?) {
        if let embedding {
            // Keep up to 5 distinct enrollments; closest one matches.
            if !selfEmbeddings.contains(where: {
                FaceSearch.cosine($0, embedding) > 0.95
            }) {
                selfEmbeddings.append(embedding)
                if selfEmbeddings.count > 5 { selfEmbeddings.removeFirst() }
            }
            selfEmbedding = FaceSearch.average(selfEmbeddings)
        } else {
            selfEmbedding = nil
            selfEmbeddings = []
        }
        save()
    }

    /// Confirm "is this you?": adopt a whole cluster as Me.
    func adoptClusterAsMe(_ cluster: FaceCluster) {
        for member in cluster.members.prefix(5) {
            if !selfEmbeddings.contains(where: {
                FaceSearch.cosine($0, member) > 0.95
            }) { selfEmbeddings.append(member) }
        }
        if selfEmbeddings.count > 8 {
            selfEmbeddings = Array(selfEmbeddings.suffix(8))
        }
        selfEmbedding = FaceSearch.average(selfEmbeddings)
        save()
    }

    // MARK: - Named people

    @discardableResult
    func addPerson(name: String, embedding: [Float], faceJPEG: Data?) -> NamedPerson {
        // Naming a cluster/photo that matches a saved person merges
        // into them instead of creating a duplicate.
        if let i = people.firstIndex(where: {
            $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
                || FaceSearch.cosine($0.embedding, embedding) >= FaceSearch.matchThreshold
        }) {
            people[i].memberEmbeddings =
                Array((people[i].allEmbeddings + [embedding]).suffix(8))
            people[i].embedding = FaceSearch.average(people[i].allEmbeddings)
            save()
            return people[i]
        }
        var thumb: String?
        if let faceJPEG, let stored = try? storeChunk(faceJPEG) { thumb = stored.file }
        let person = NamedPerson(id: UUID(), name: name, embedding: embedding,
                                 faceThumbFile: thumb)
        people.append(person)
        people.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        save()
        return person
    }

    func renamePerson(_ person: NamedPerson, to name: String) {
        guard let i = people.firstIndex(where: { $0.id == person.id }) else { return }
        people[i].name = name
        save()
    }

    func replacePersonPhoto(_ person: NamedPerson, embedding: [Float], faceJPEG: Data?) {
        guard let i = people.firstIndex(where: { $0.id == person.id }) else { return }
        if let old = people[i].faceThumbFile, let url = try? chunkURL(old) {
            try? FileManager.default.removeItem(at: url)
        }
        people[i].embedding = embedding
        people[i].faceThumbFile = faceJPEG.flatMap { (try? storeChunk($0))?.file }
        save()
    }

    func removePerson(_ person: NamedPerson) {
        if let file = person.faceThumbFile, let url = try? chunkURL(file) {
            try? FileManager.default.removeItem(at: url)
        }
        people.removeAll { $0.id == person.id }
        save()
    }

    func faceThumbData(_ person: NamedPerson) -> Data? {
        person.faceThumbFile.flatMap { try? readChunk($0) }
    }

    /// Apply one finished background-index result; published items
    /// update counts/results progressively. Never called for failures.
    func applyIndex(id: UUID, embeddings: [[Float]],
                    labels: [SemanticLabel], ocr: String?, ms: Double) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].faceEmbeddings = embeddings
        items[i].semanticLabels = labels
        items[i].ocrText = ocr
        items[i].indexMs = ms
        items[i].indexVersion = BackgroundIndexer.currentVersion
        save()
    }

    /// Remove-wrong-face: drop this item's embeddings matching a
    /// cluster/person centroid. Index stays current (not re-added).
    func removeFaces(itemID: UUID, matching centroid: [Float]) {
        guard let i = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[i].faceEmbeddings.removeAll {
            FaceSearch.cosine($0, centroid) >= FaceSearch.matchThreshold
        }
        save()
    }

    func mergeIntoPerson(_ person: NamedPerson, embedding: [Float]) {
        guard let i = people.firstIndex(where: { $0.id == person.id }) else { return }
        people[i].memberEmbeddings =
            Array((people[i].allEmbeddings + [embedding]).suffix(8))
        people[i].embedding = FaceSearch.average(people[i].allEmbeddings)
        save()
    }

    func add(_ item: VaultItem) {
        items.insert(item, at: 0)
        save()
    }

    func remove(_ item: VaultItem) {
        for file in allFiles(of: item) {
            if let url = try? chunkURL(file) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        items.removeAll { $0.id == item.id }
        save()
    }

    private func allFiles(of item: VaultItem) -> [String] {
        var files = [item.thumbFile] + item.tiles.map(\.file) + item.storyboardFiles
        if let media = item.mediaFile { files.append(media) }
        if let proxy = item.proxyFile { files.append(proxy) }
        return files
    }

    // MARK: - Encrypted chunks

    /// Encrypt and store a chunk; returns (filename, ciphertext SHA-256).
    @discardableResult
    func storeChunk(_ plaintext: Data, ext: String = "enc") throws -> (file: String, sha256: String) {
        let cipher = try CryptoBox.seal(plaintext)
        let name = "\(UUID().uuidString).\(ext)"
        try writeProtected(cipher, to: rootURL.appendingPathComponent(name))
        return (name, CryptoBox.sha256Hex(cipher))
    }

    /// Chunk names come from the manifest; never let one escape the vault
    /// directory (path-traversal hardening).
    private func chunkURL(_ file: String) throws -> URL {
        let name = (file as NSString).lastPathComponent
        guard name == file, !name.isEmpty, !name.contains("..") else {
            throw VaultError.integrityFailure(file)
        }
        return rootURL.appendingPathComponent(name)
    }

    func readChunk(_ file: String, expectedSHA256: String? = nil) throws -> Data {
        let cipher = try Data(contentsOf: chunkURL(file))
        if let expected = expectedSHA256, CryptoBox.sha256Hex(cipher) != expected {
            throw VaultError.integrityFailure(file)
        }
        return try CryptoBox.open(cipher)
    }

    /// Verify every chunk of an item decrypts and matches its hash.
    /// Must pass before the app offers to delete the original from Photos.
    func verify(_ item: VaultItem) -> Bool {
        do {
            _ = try readChunk(item.thumbFile)
            for tile in item.tiles { _ = try readChunk(tile.file, expectedSHA256: tile.sha256) }
            if let media = item.mediaFile { _ = try readChunk(media, expectedSHA256: item.mediaSHA256) }
            if let proxy = item.proxyFile { _ = try readChunk(proxy) }
            for frame in item.storyboardFiles { _ = try readChunk(frame) }
            return true
        } catch {
            return false
        }
    }

    var totalVaultBytes: Int { items.reduce(0) { $0 + $1.vaultBytes } }
    var totalOriginalBytes: Int { items.reduce(0) { $0 + $1.originalBytes } }

    // MARK: - File protection helpers

    func writeProtected(_ data: Data, to url: URL) throws {
        #if targetEnvironment(macCatalyst)
        // Complete file protection is an iOS concept; on macOS the
        // AES-GCM encryption + FileVault carry the guarantee.
        try data.write(to: url, options: [.atomic])
        #else
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        protect(url)
        #endif
    }

    private func protect(_ url: URL) {
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
    }

    private func excludeFromBackup(_ url: URL) {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}
