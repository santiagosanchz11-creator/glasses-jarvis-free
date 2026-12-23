import Foundation

/// Junta el texto que va llegando y lo suelta frase por frase, para empezar a
/// hablar sin esperar a que el modelo termine.
public struct SentenceChunker {
    private var buffer = ""

    public init() {}

    public mutating func add(_ text: String) -> [String] {
        buffer += text
        var sentences: [String] = []
        while let end = sentenceEnd() {
            sentences.append(contentsOf: Self.speakable(String(buffer[..<end])))
            buffer = String(buffer[end...])
        }
        return sentences
    }

    public mutating func flush() -> String? {
        defer { buffer = "" }
        return Self.speakable(buffer).first
    }

    /// Un punto solo cierra la frase si detrás viene un espacio; así "3.5" no se parte.
    private func sentenceEnd() -> String.Index? {
        var index = buffer.startIndex
        while index < buffer.endIndex {
            let next = buffer.index(after: index)
            let character = buffer[index]
            if character.isNewline { return next }
            if ".!?…".contains(character), next < buffer.endIndex, buffer[next].isWhitespace {
                return next
            }
            index = next
        }
        return nil
    }

    /// Quita marcas de formato que la voz leería en alto ("asterisco asterisco").
    private static func speakable(_ text: String) -> [String] {
        let clean = text
            .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"[*`#]+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^\s*[-•]\s+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.contains(where: { $0.isLetter || $0.isNumber }) ? [clean] : []
    }
}
