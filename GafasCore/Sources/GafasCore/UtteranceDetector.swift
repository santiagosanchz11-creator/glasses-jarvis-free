import Foundation

/// Decide cuándo terminó de hablar la persona: cuando el texto deja de cambiar.
public struct UtteranceDetector {
    public enum Decision: Equatable {
        case keepListening
        case finished(String)
        /// Nadie habló en un buen rato; conviene reiniciar el reconocedor, que
        /// tiene un límite de cerca de un minuto por sesión.
        case restart
    }

    private let silence: TimeInterval
    private let idleLimit: TimeInterval
    private let startedAt: TimeInterval
    private var text = ""
    private var changedAt: TimeInterval

    public init(now: TimeInterval, silence: TimeInterval = 1.4, idleLimit: TimeInterval = 45) {
        self.silence = silence
        self.idleLimit = idleLimit
        startedAt = now
        changedAt = now
    }

    public mutating func update(text newText: String, now: TimeInterval) {
        guard !newText.isEmpty, newText != text else { return }
        text = newText
        changedAt = now
    }

    public func decide(now: TimeInterval) -> Decision {
        if !text.isEmpty { return now - changedAt >= silence ? .finished(text) : .keepListening }
        return now - startedAt >= idleLimit ? .restart : .keepListening
    }

    /// El reconocedor cerró la sesión por su cuenta.
    public func end() -> Decision {
        text.isEmpty ? .restart : .finished(text)
    }
}
