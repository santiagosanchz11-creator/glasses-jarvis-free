import Foundation

/// Lanza una sesión de Claude Code en la nube a través de una tarea programada
/// con activador de API (claude.ai/code/routines). La función está en vista
/// previa: si Anthropic la cambia, lo que hay que tocar está aquí.
public struct Routine: Sendable, Equatable {
    public let url: URL
    let token: String

    /// Solo acepta la dirección oficial, para no mandar el token a otro sitio.
    public init?(address: String, token: String) {
        guard let url = URL(string: address), url.scheme == "https", url.host == "api.anthropic.com",
            url.path.hasPrefix("/v1/claude_code/routines/"), url.path.hasSuffix("/fire"), !token.isEmpty
        else { return nil }
        self.url = url
        self.token = token
    }

    public var headers: [String: String] {
        [
            "authorization": "Bearer \(token)",
            "content-type": "application/json",
            "anthropic-version": "2023-06-01",
            "anthropic-beta": "experimental-cc-routine-2026-04-01",
        ]
    }

    public static func body(for task: String) throws -> Data {
        try JSONValue.object(["text": .string(task)]).encoded()
    }
}

#if canImport(Darwin)
extension Routine {
    public func fire(task: String) async throws {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.httpBody = try Self.body(for: task)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw RoutineError(status: status, body: String(decoding: data, as: UTF8.self))
        }
    }
}
#endif

public struct RoutineError: LocalizedError, Equatable {
    let status: Int
    let message: String

    init(status: Int, body: String) {
        self.status = status
        message = (try? JSONValue.parse(body))?["error"]?["message"]?.stringValue ?? "sin detalles"
    }

    public var errorDescription: String? {
        switch status {
        case 401: "La dirección o el token para encargar tareas no es válido. Se revisa en Ajustes."
        case 429: "Se alcanzó el límite de tareas por ahora."
        default: "No se pudo enviar la tarea (error \(status)): \(message)"
        }
    }
}
