import Foundation
import GafasCore
import Observation
import UIKit

/// Une las piezas: escucha, consulta a Gemini, habla y vuelve a escuchar.
@MainActor
@Observable
final class Assistant {
    enum Phase {
        case off, starting, listening, thinking, speaking
    }

    struct Line: Identifiable {
        enum Author { case person, claude, notice }
        let id = UUID()
        let author: Author
        var text: String
    }

    private(set) var phase = Phase.off
    private(set) var lines: [Line] = []
    /// Lo que se va reconociendo mientras la persona habla.
    var partialText: String { microphone.partialText }
    var audioRoute: String { microphone.routeName }

    /// Tras una respuesta se puede seguir hablando este tiempo sin repetir "Jarvis".
    private static let followUpWindow: TimeInterval = 12
    /// Después de este rato se empieza de cero: cada turno reenvía todo lo anterior,
    /// fotos incluidas, y eso cuesta dinero.
    private static let conversationLifetime: TimeInterval = 15 * 60

    private let glasses: Glasses
    private let microphone = Microphone()
    private let speaker = Speaker()
    private let phone = PhoneActions()

    @ObservationIgnored private var conversation: Conversation?
    @ObservationIgnored private var lastTurn = Date.distantPast
    @ObservationIgnored private var mainTask: Task<Void, Never>?
    @ObservationIgnored private var turnTask: Task<Void, Error>?

    init(glasses: Glasses) {
        self.glasses = glasses
        microphone.onInterruption = { [weak self] in
            self?.stop()
            self?.show("Se detuvo porque otra app o una llamada tomó el audio.", from: .notice)
        }
    }

    // MARK: - Controles

    func start() {
        guard phase == .off else { return }
        guard Keychain.apiKey != nil else {
            show("Falta la clave de API de Gemini. Agrégala en Ajustes.", from: .notice)
            return
        }
        phase = .starting
        mainTask = Task {
            do {
                try await microphone.start()
                try await listenAndAnswer()
            } catch is CancellationError {
                // Lo detuvo la persona.
            } catch {
                show(error.localizedDescription, from: .notice)
            }
            // Si se canceló, `stop()` ya limpió y puede haber otra sesión en marcha.
            if !Task.isCancelled { shutDown() }
        }
    }

    func stop() {
        mainTask?.cancel()
        turnTask?.cancel()
        shutDown()
    }

    /// Corta la respuesta actual y vuelve a escuchar.
    func interrupt() {
        turnTask?.cancel()
        speaker.stop()
    }

    func startNewConversation() {
        interrupt()
        conversation = nil
        lines = []
    }

    private func shutDown() {
        speaker.stop()
        microphone.stop()
        glasses.closeSession()
        phase = .off
    }

    // MARK: - Ciclo principal

    private func listenAndAnswer() async throws {
        while true {
            phase = .listening
            let utterance = try await microphone.nextUtterance()
            guard let request = request(from: utterance) else { continue }

            if request.isEmpty {
                say("¿Sí?")
                await speaker.waitUntilDone()
                lastTurn = Date()
                continue
            }

            show(request, from: .person)
            phase = .thinking
            let turn = Task { try await answer(request) }
            turnTask = turn
            do {
                try await turn.value
            } catch is CancellationError {
                try Task.checkCancellation()
            } catch {
                try Task.checkCancellation()
                show(error.localizedDescription, from: .notice)
                speaker.speak(error.localizedDescription)
                await speaker.waitUntilDone()
            }
            try Task.checkCancellation()
            lastTurn = Date()
        }
    }

    /// Devuelve lo que se le pide al asistente, o `nil` si la frase no era para él.
    private func request(from utterance: String) -> String? {
        if let command = WakeWord.command(in: utterance) { return command }
        let inFollowUp = Date().timeIntervalSince(lastTurn) < Self.followUpWindow
        return inFollowUp || !Preferences.requiresWakeWord ? utterance : nil
    }

    private func answer(_ request: String) async throws {
        try await currentConversation().send(request) { [weak self] sentence in
            await self?.say(sentence)
        }
        await speaker.waitUntilDone()
    }

    private func say(_ sentence: String) {
        guard !Task.isCancelled else { return }
        phase = .speaking
        show(sentence, from: .claude)
        speaker.speak(sentence)
    }

    private func currentConversation() -> Conversation {
        if let conversation, Date().timeIntervalSince(lastTurn) < Self.conversationLifetime {
            return conversation
        }
        let new = Conversation(
            transport: HTTPTransport(), apiKey: Keychain.apiKey ?? "", canDelegate: Preferences.routine != nil
        ) { [weak self] call in
            await self?.perform(call) ?? .failure("La app se cerró.")
        }
        conversation = new
        return new
    }

    /// Cambió una clave: la conversación en curso todavía usa la anterior.
    func credentialsDidChange() {
        conversation = nil
    }

    // MARK: - Acciones

    private func perform(_ call: ToolCall) async -> ToolOutput {
        do {
            switch call {
            case .takePhoto:
                let photo = try await glasses.takePhoto()
                guard let jpeg = Self.resizedJPEG(photo) else { return .failure("La foto llegó dañada.") }
                return .jpeg(jpeg)
            case .createReminder(let title, let due):
                return .text(try await phone.createReminder(title: title, due: due))
            case .createEvent(let title, let start, let minutes):
                return .text(try await phone.createEvent(title: title, start: start, minutes: minutes))
            case .listEvents(let from, let days):
                return .text(try await phone.listEvents(from: from, days: days))
            case .delegate(let task):
                guard let routine = Preferences.routine else { return .failure("No está configurado en Ajustes.") }
                try await routine.fire(task: task)
                return .text("Tarea encargada. El avance se ve en la app de Claude.")
            }
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    /// Una foto más grande tarda más en subir y cuesta más.
    private static func resizedJPEG(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let scale = min(1, 1568 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private func show(_ text: String, from author: Line.Author) {
        if author == .claude, let last = lines.last, last.author == .claude {
            lines[lines.count - 1].text += " " + text
        } else {
            lines.append(Line(author: author, text: text))
        }
    }
}
