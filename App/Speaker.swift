import AVFoundation

/// Dice frases en cola por las gafas.
@MainActor
final class Speaker: NSObject {
    private let synthesizer = AVSpeechSynthesizer()
    private var pending: [ObjectIdentifier: AVSpeechUtterance] = [:]
    private var waiters: [CheckedContinuation<Void, Never>] = []

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.chosenVoice()
        pending[ObjectIdentifier(utterance)] = utterance
        synthesizer.speak(utterance)
    }

    func waitUntilDone() async {
        guard !pending.isEmpty else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        pending = [:]
        resumeWaiters()
    }

    private func finished(_ id: ObjectIdentifier) {
        pending[id] = nil
        if pending.isEmpty { resumeWaiters() }
    }

    private func resumeWaiters() {
        let current = waiters
        waiters = []
        current.forEach { $0.resume() }
    }

    /// La voz elegida en Ajustes de la app, si sigue instalada; si no, la mejor disponible.
    static func chosenVoice() -> AVSpeechSynthesisVoice? {
        Preferences.voiceIdentifier.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? bestVoice()
    }

    /// Voces en español instaladas, primero las de mejor calidad.
    static func spanishVoices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("es") }
            .sorted { ($0.quality.rawValue, $0.name) > ($1.quality.rawValue, $1.name) }
    }

    /// La mejor voz instalada; las de calidad alta se descargan en Ajustes del iPhone.
    private static func bestVoice() -> AVSpeechSynthesisVoice? {
        let locale = Preferences.speechLocale.identifier.replacingOccurrences(of: "_", with: "-")
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == locale }
            .max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: locale)
    }
}

extension Speaker: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.finished(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.finished(id) }
    }
}
