import Foundation

/// Decide si una frase iba dirigida al asistente, que se llama "Jarvis".
public enum WakeWord {
    /// Formas en que el reconocimiento de voz en español puede escribir "Jarvis".
    private static let variants: Set<String> = [
        "jarvis", "jarvi", "jarbis", "jarbi", "yarvis", "yarbis", "harvis", "harbis", "charvis", "charbis",
        "jervis", "garvis", "jarvys", "llarvis",
    ]

    /// Devuelve lo que sigue a la palabra "Jarvis" si aparece entre las tres primeras
    /// palabras ("oye Jarvis, ..."), o `nil` si la frase no era para el asistente.
    /// Un resultado vacío significa que solo dijeron el nombre.
    public static func command(in utterance: String) -> String? {
        let words = utterance.split(whereSeparator: \.isWhitespace)
        guard let position = words.prefix(3).firstIndex(where: { variants.contains(normalize($0)) }) else {
            return nil
        }
        return words[(position + 1)...].joined(separator: " ")
    }

    private static func normalize(_ word: Substring) -> String {
        word.lowercased()
            .folding(options: .diacriticInsensitive, locale: nil)
            .filter(\.isLetter)
    }
}
