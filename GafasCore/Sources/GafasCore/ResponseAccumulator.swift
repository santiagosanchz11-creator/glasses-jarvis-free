import Foundation

/// Reconstruye la respuesta completa de Gemini a partir de los trozos del stream.
struct ResponseAccumulator {
    /// Las partes del modelo tal como llegaron (los textos seguidos se juntan). Se devuelven
    /// intactas en la siguiente petición, con sus `thoughtSignature`, que la API exige.
    private(set) var parts: [JSONValue] = []
    private(set) var finishReason: String?
    private(set) var blockReason: String?

    enum Output: Equatable {
        case text(String)
        /// Llegó algo que no es texto: lo dicho hasta aquí ya es una frase completa.
        case textEnded
    }

    var isFinished: Bool { finishReason != nil || blockReason != nil }

    var functionCalls: [JSONValue] { parts.compactMap { $0["functionCall"] } }

    /// Recibe una línea SSE. Cada trozo es un `GenerateContentResponse` en una línea `data:`.
    mutating func consume(line: String) throws -> [Output] {
        guard line.hasPrefix("data:") else { return [] }
        let chunk = try JSONValue.parse(String(line.dropFirst(5)))
        if let error = chunk["error"] { throw AIError.from(streamError: error) }
        if let reason = chunk["promptFeedback"]?["blockReason"]?.stringValue { blockReason = reason }

        guard case .array(let candidates)? = chunk["candidates"], let candidate = candidates.first else { return [] }
        var outputs: [Output] = []
        if case .array(let newParts)? = candidate["content"]?["parts"] {
            for part in newParts {
                if let output = add(part) { outputs.append(output) }
            }
        }
        if let reason = candidate["finishReason"]?.stringValue { finishReason = reason }
        return outputs
    }

    private mutating func add(_ part: JSONValue) -> Output? {
        let isThought = part["thought"] == true
        guard let text = part["text"]?.stringValue, !isThought else {
            parts.append(part)
            return part["functionCall"] != nil ? .textEnded : nil
        }
        // Un texto que sigue a otro texto se junta con él, conservando la firma si la trae.
        if case .object(var last)? = parts.last, last["text"] != nil, last["thought"] == nil,
            last.keys.allSatisfy({ $0 == "text" || $0 == "thoughtSignature" })
        {
            last["text"] = .string((last["text"]?.stringValue ?? "") + text)
            if let signature = part["thoughtSignature"] { last["thoughtSignature"] = signature }
            parts[parts.count - 1] = .object(last)
        } else {
            parts.append(part)
        }
        return text.isEmpty ? nil : .text(text)
    }
}
