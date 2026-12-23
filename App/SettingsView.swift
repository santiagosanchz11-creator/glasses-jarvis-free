import AVFoundation
import GafasCore
import SwiftUI

struct SettingsView: View {
    let assistant: Assistant
    @Bindable var glasses: Glasses

    @Environment(\.dismiss) private var dismiss
    @AppStorage(Preferences.wakeWordKey) private var requiresWakeWord = true
    @State private var newKey = ""
    @State private var hasKey = Keychain.apiKey != nil
    @State private var keyFailed = false
    @AppStorage(Preferences.routineAddressKey) private var savedRoutineAddress = ""
    @State private var routineAddress = ""
    @State private var routineToken = ""
    @State private var routineProblem: String?
    @AppStorage(Preferences.voiceKey) private var voiceIdentifier = ""
    @State private var voices = Speaker.spanishVoices()
    @State private var preview = AVSpeechSynthesizer()

    var body: some View {
        NavigationStack {
            Form {
                claudeSection
                voiceSection
                glassesSection
                routineSection
                Section {
                    Toggle("Responder solo si digo “Jarvis”", isOn: $requiresWakeWord)
                } footer: {
                    Text("Si lo apagas, todo lo que se oiga cerca se enviará a Gemini.")
                }
                Section {
                    Button("Permitir recordatorios y calendario") {
                        Task { await PhoneActions().requestAccess() }
                    }
                }
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Listo") { dismiss() } }
            .task { await glasses.refreshCameraPermission() }
            .alert("No se pudo completar", isPresented: .init(
                get: { glasses.errorMessage != nil }, set: { if !$0 { glasses.errorMessage = nil } }
            )) {} message: {
                Text(glasses.errorMessage ?? "")
            }
        }
    }

    private var claudeSection: some View {
        Section {
            SecureField(hasKey ? "Escribe otra clave para cambiarla" : "AIza…", text: $newKey)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Guardar clave") { saveKey(newKey.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .disabled(newKey.isEmpty)
            if hasKey {
                Button("Borrar clave", role: .destructive) { saveKey("") }
            }
        } header: {
            Text("Clave de API de Gemini")
        } footer: {
            Text(keyFailed ? "No se pudo guardar la clave." : hasKey
                ? "Clave guardada en el llavero de este iPhone."
                : "Créala gratis en aistudio.google.com/apikey, sin agregar tarjeta, y no se cobra nada. En el plan gratuito Google puede usar lo que envíes para mejorar sus productos.")
        }
    }

    private var voiceSection: some View {
        Section {
            Picker("Voz", selection: $voiceIdentifier) {
                Text("Automática (la mejor instalada)").tag("")
                ForEach(voices, id: \.identifier) { voice in
                    Text("\(voice.name) · \(Self.region(of: voice)) · \(Self.quality(of: voice))").tag(voice.identifier)
                }
            }
            .pickerStyle(.navigationLink)
            .onChange(of: voiceIdentifier) { playPreview() }
            Button("Probar voz", systemImage: "play.circle") { playPreview() }
        } header: {
            Text("Voz")
        } footer: {
            Text("Para voces más naturales, descárgalas en Ajustes del iPhone > Accesibilidad > Contenido leído > Voces > Español. Las “mejoradas” y “premium” suenan mucho mejor. Después vuelve aquí y elígela.")
        }
        .onAppear { voices = Speaker.spanishVoices() }
    }

    private func playPreview() {
        preview.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: "Hola, soy Jarvis. ¿En qué te ayudo?")
        utterance.voice = Speaker.chosenVoice()
        preview.speak(utterance)
    }

    private static func region(of voice: AVSpeechSynthesisVoice) -> String {
        let code = voice.language.split(separator: "-").last.map(String.init) ?? ""
        return Locale.current.localizedString(forRegionCode: code) ?? voice.language
    }

    private static func quality(of voice: AVSpeechSynthesisVoice) -> String {
        switch voice.quality {
        case .premium: "premium"
        case .enhanced: "mejorada"
        default: "básica"
        }
    }

    private var glassesSection: some View {
        Section {
            if glasses.isRegistered {
                LabeledContent("Gafas", value: "Conectadas")
                if glasses.isCameraAllowed {
                    LabeledContent("Cámara", value: "Permitida")
                } else {
                    Button("Permitir la cámara") { Task { await glasses.requestCamera() } }
                }
                Button("Desconectar", role: .destructive) { Task { await glasses.unregister() } }
            } else {
                Button("Conectar gafas") { Task { await glasses.register() } }
            }
        } header: {
            Text("Gafas")
        } footer: {
            Text("Se abrirá la app Meta AI para que lo apruebes. Ahí debe estar activado el modo de desarrollador.")
        }
    }

    private var routineSection: some View {
        Section {
            if savedRoutineAddress.isEmpty {
                TextField("Fire URL", text: $routineAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                SecureField("Token", text: $routineToken)
                Button("Activar") { saveRoutine() }
                    .disabled(routineAddress.isEmpty || routineToken.isEmpty)
            } else {
                LabeledContent("Claude Code en la nube", value: "Activado")
                Button("Desactivar", role: .destructive) { removeRoutine() }
            }
        } header: {
            Text("Encargar tareas (opcional)")
        } footer: {
            Text(routineProblem ?? "Para decir “Jarvis, encárgate de…”. Copia los dos datos de tu tarea en claude.ai/code/routines.")
        }
    }

    private func saveRoutine() {
        let address = routineAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = routineToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Routine(address: address, token: token) != nil else {
            routineProblem = "Esa dirección no es la de una tarea de Claude Code. Debe terminar en /fire."
            return
        }
        guard Keychain.save(token, as: .routineToken) else {
            routineProblem = "No se pudo guardar el token."
            return
        }
        savedRoutineAddress = address
        routineAddress = ""
        routineToken = ""
        routineProblem = nil
        assistant.credentialsDidChange()
    }

    private func removeRoutine() {
        _ = Keychain.save("", as: .routineToken)
        savedRoutineAddress = ""
        assistant.credentialsDidChange()
    }

    private func saveKey(_ key: String) {
        keyFailed = !Keychain.save(key, as: .apiKey)
        hasKey = Keychain.apiKey != nil
        newKey = ""
        assistant.credentialsDidChange()
    }
}
