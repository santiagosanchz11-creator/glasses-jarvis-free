import MWDATCore
import SwiftUI

@main
struct GafasApp: App {
    @State private var glasses: Glasses
    @State private var assistant: Assistant

    init() {
        do {
            try Wearables.configure()
        } catch {
            assertionFailure("No se pudo iniciar el SDK de Meta: \(error)")
        }
        let glasses = Glasses()
        _glasses = State(initialValue: glasses)
        _assistant = State(initialValue: Assistant(glasses: glasses))
    }

    var body: some Scene {
        WindowGroup {
            HomeView(assistant: assistant, glasses: glasses)
                .task { await glasses.observeRegistration() }
                .task { await glasses.observePairing() }
                // Meta AI vuelve a abrir esta app al terminar el registro o un permiso.
                .onOpenURL { url in Task { await glasses.handle(url) } }
        }
    }
}
