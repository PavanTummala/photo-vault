import SwiftUI

@main
struct PhotoVaultApp: App {
    @StateObject private var store: VaultStore
    @StateObject private var importer: MediaImporter
    @StateObject private var lock = LockManager()

    init() {
        let store = VaultStore()
        _store = StateObject(wrappedValue: store)
        _importer = StateObject(wrappedValue: MediaImporter(store: store))
    }
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ZStack {
                if lock.isUnlocked {
                    VaultView()
                        .environmentObject(store)
                        .environmentObject(importer)
                        .environmentObject(lock)
                } else {
                    LockView()
                        .environmentObject(lock)
                        .environmentObject(store)
                }
                // Privacy shield: never show vault content in the app
                // switcher or when the scene is not active.
                if scenePhase != .active {
                    ZStack {
                        SurrealBackground()
                        FloatingOrb(diameter: 64)
                    }
                }
            }
            .preferredColorScheme(.dark)
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    lock.lock() // auto-lock + drop key from memory
                }
            }
        }
    }
}

@MainActor
final class LockManager: ObservableObject {
    @Published private(set) var isUnlocked = false
    @Published var errorMessage: String?

    func unlock(store: VaultStore) async {
        do {
            try await KeyManager.shared.unlock()
            store.load()
            isUnlocked = true
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func lock() {
        KeyManager.shared.lock()
        isUnlocked = false
    }
}

/// Almost empty, product-clear: floating orb, one enormous word, one
/// hairline, and one unmistakable gold button to enter.
struct LockView: View {
    @EnvironmentObject private var lock: LockManager
    @EnvironmentObject private var store: VaultStore

    var body: some View {
        ZStack {
            SurrealBackground()
            VStack(spacing: 0) {
                Spacer()
                FloatingOrb(diameter: 84)
                Spacer().frame(height: 64)
                DisplayTitle(word: "vault", size: 88)
                    .padding(.horizontal, 24)
                Hairline().frame(width: 56).padding(.top, 10)
                Text("your photographs, sealed")
                    .font(Theme.italic(20))
                    .foregroundStyle(Theme.boneDim)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 32)
                    .padding(.top, 18)
                if let error = lock.errorMessage {
                    Text(error)
                        .font(Theme.italic(16))
                        .foregroundStyle(Theme.gold)
                        .multilineTextAlignment(.center)
                        .padding(.top, 18)
                        .padding(.horizontal, 48)
                }
                Spacer()
                Button {
                    Task { await lock.unlock(store: store) }
                } label: {
                    #if targetEnvironment(macCatalyst)
                    Label("Enter with Touch ID", systemImage: "touchid")
                    #else
                    Label("Enter with Face ID", systemImage: "faceid")
                    #endif
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, 32)
                GalleryLabel(text: "AES-256-GCM · on this device · no cloud")
                    .padding(.top, 16)
                    .padding(.horizontal, 24)
                Spacer().frame(height: 34)
            }
        }
        .task { await lock.unlock(store: store) }
    }
}
