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
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .overlay {
                            Image(systemName: "lock.shield.fill")
                                .font(.largeTitle)
                        }
                        .ignoresSafeArea()
                }
            }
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

struct LockView: View {
    @EnvironmentObject private var lock: LockManager
    @EnvironmentObject private var store: VaultStore

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 64))
            Text("Photo Vault").font(.title.bold())
            Text("Your photos and videos, encrypted on this iPhone. Nothing leaves the device.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
            if let error = lock.errorMessage {
                Text(error).foregroundStyle(.red).font(.footnote)
            }
            Button("Unlock with Face ID") {
                Task { await lock.unlock(store: store) }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .task { await lock.unlock(store: store) }
    }
}
