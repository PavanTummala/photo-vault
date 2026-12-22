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
                        SoftBlobShape()
                            .fill(Theme.gold.opacity(0.85))
                            .frame(width: 72, height: 72)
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

struct LockView: View {
    @EnvironmentObject private var lock: LockManager
    @EnvironmentObject private var store: VaultStore

    var body: some View {
        ZStack {
            SurrealBackground()
            VStack(spacing: 0) {
                Spacer()
                // The arch doorway: what is sealed, and what opens.
                ZStack {
                    ArchShape()
                        .stroke(Theme.gold.opacity(0.7), lineWidth: 0.75)
                        .frame(width: 150, height: 230)
                    SoftBlobShape()
                        .fill(Theme.bone.opacity(0.92))
                        .frame(width: 54, height: 54)
                        .offset(y: 34)
                }
                Spacer().frame(height: 44)
                GalleryLabel(text: "An encrypted gallery")
                Text("Photo Vault")
                    .font(Theme.display(42))
                    .foregroundStyle(Theme.bone)
                    .padding(.top, 10)
                Text("Your photographs, sealed on this iPhone.\nNothing leaves the device.")
                    .font(.system(size: 14, weight: .light))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.boneDim)
                    .lineSpacing(5)
                    .padding(.top, 14)
                    .padding(.horizontal, 44)
                if let error = lock.errorMessage {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(Theme.gold)
                        .padding(.top, 16)
                        .padding(.horizontal, 44)
                }
                Spacer().frame(height: 40)
                Button("Unlock") {
                    Task { await lock.unlock(store: store) }
                }
                .buttonStyle(PillButtonStyle(filled: true))
                Spacer()
                GalleryLabel(text: "Face ID · AES-256 · No network",
                             color: Theme.boneDim)
                    .padding(.bottom, 28)
            }
        }
        .task { await lock.unlock(store: store) }
    }
}
