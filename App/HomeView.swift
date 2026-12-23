import SwiftUI

struct HomeView: View {
    let assistant: Assistant
    @Bindable var glasses: Glasses
    @State private var showsSettings = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                transcript
                controls
            }
            .navigationTitle("Gafas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Nueva conversación", systemImage: "square.and.pencil") { assistant.startNewConversation() }
                        .disabled(assistant.lines.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Ajustes", systemImage: "gearshape") { showsSettings = true }
                }
            }
            .sheet(isPresented: $showsSettings) { SettingsView(assistant: assistant, glasses: glasses) }
        }
        .alert(
            "Vincular las gafas por Wi-Fi",
            isPresented: .init(get: { glasses.pairing != nil }, set: { _ in }),
            presenting: glasses.pairing
        ) { pairing in
            Button("Continuar") { pairing.confirm() }
            Button("Cancelar", role: .cancel) { pairing.cancel() }
        } message: { pairing in
            Text("Cuando el iPhone lo pida, escribe este código: \(pairing.pairingCode). Solo se hace una vez.")
        }
    }

    private var transcript: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if assistant.lines.isEmpty {
                    ContentUnavailableView(
                        "Habla con Gemini",
                        systemImage: "eyeglasses",
                        description: Text("Toca Empezar y di, por ejemplo: “Jarvis, ¿qué estoy viendo?”")
                    )
                    .padding(.top, 60)
                }
                ForEach(assistant.lines) { LineView(line: $0) }
                if !assistant.partialText.isEmpty {
                    Text(assistant.partialText).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .defaultScrollAnchor(.bottom)
    }

    private var controls: some View {
        VStack(spacing: 12) {
            Text(status)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            if assistant.phase == .thinking || assistant.phase == .speaking {
                Button("Interrumpir", systemImage: "hand.raised") { assistant.interrupt() }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            }

            Button {
                if assistant.phase == .off { assistant.start() } else { assistant.stop() }
            } label: {
                Label(
                    assistant.phase == .off ? "Empezar" : "Terminar",
                    systemImage: assistant.phase == .off ? "mic.fill" : "stop.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.extraLarge)
            .tint(assistant.phase == .off ? Color.accentColor : Color.red)
        }
        .padding()
        .background(.bar)
    }

    private var status: String {
        switch assistant.phase {
        case .off: glasses.isRegistered ? "Listo" : "Conecta tus gafas en Ajustes para usar la cámara"
        case .starting: "Preparando el micrófono…"
        case .listening: "Escuchando por \(assistant.audioRoute)"
        case .thinking: "Pensando…"
        case .speaking: "Respondiendo…"
        }
    }
}

private struct LineView: View {
    let line: Assistant.Line

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if line.author != .notice {
                Text(line.author == .person ? "Tú" : "Gemini")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Text(line.text)
                .foregroundStyle(line.author == .notice ? Color.orange : Color.primary)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}
