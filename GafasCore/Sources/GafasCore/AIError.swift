import Foundation

/// Errores de la API de Gemini, explicados para decirlos en voz alta.
public enum AIError: LocalizedError, Equatable {
    case invalidKey
    case rateLimited
    case overloaded
    case modelUnavailable
    case refused
    case incomplete
    case tooManySteps
    case api(status: Int, message: String)

    public var errorDescription: String? {
        switch self {
        case .invalidKey: "La clave de API de Gemini no es válida. Revísala en Ajustes."
        case .rateLimited: "Llegaste al límite gratuito de Gemini. Espera un minuto; si sigue, se renueva mañana."
        case .overloaded: "Gemini está saturado ahora mismo. Inténtalo de nuevo."
        case .modelUnavailable: "El modelo de Gemini no está disponible para esta clave."
        case .refused: "Gemini no puede ayudar con eso."
        case .incomplete: "La respuesta de Gemini se cortó."
        case .tooManySteps: "La petición necesitó demasiados pasos y la detuve."
        case .api(let status, let message): "Error \(status) de la API: \(message)"
        }
    }

    public var isRetryable: Bool {
        switch self {
        case .rateLimited, .overloaded: true
        case .api(let status, _): status >= 500
        default: false
        }
    }

    /// Con otro modelo la petición puede salir bien: cada uno tiene su propio límite y su propia demanda.
    var triesAnotherModel: Bool {
        self == .rateLimited || self == .modelUnavailable || self == .overloaded
    }

    public static func from(status: Int, body: String) -> AIError {
        let error = (try? JSONValue.parse(body))?["error"]
        let message = error?["message"]?.stringValue ?? "sin detalles"
        let reason = error?["status"]?.stringValue ?? ""
        switch status {
        case 400 where message.localizedCaseInsensitiveContains("API key"): return .invalidKey
        case 401: return .invalidKey
        case 403 where reason == "PERMISSION_DENIED" && message.localizedCaseInsensitiveContains("key"): return .invalidKey
        case 404: return .modelUnavailable
        case 429: return .rateLimited
        case 503: return .overloaded
        default: return .api(status: status, message: message)
        }
    }

    /// Errores que llegan dentro del stream, cuando el estado HTTP ya fue 200.
    static func from(streamError: JSONValue) -> AIError {
        let message = streamError["message"]?.stringValue ?? "sin detalles"
        switch streamError["status"]?.stringValue {
        case "RESOURCE_EXHAUSTED": return .rateLimited
        case "UNAVAILABLE": return .overloaded
        default: return .api(status: streamError["code"]?.intValue ?? 500, message: message)
        }
    }
}
