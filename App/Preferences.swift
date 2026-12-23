import Foundation
import GafasCore
import Security

enum Preferences {
    static let wakeWordKey = "requiresWakeWord"
    static let routineAddressKey = "routineAddress"
    static let voiceKey = "voiceIdentifier"

    static var requiresWakeWord: Bool {
        UserDefaults.standard.object(forKey: wakeWordKey) as? Bool ?? true
    }

    /// La voz elegida en Ajustes, o `nil` para usar la mejor instalada.
    static var voiceIdentifier: String? {
        UserDefaults.standard.string(forKey: voiceKey).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// La tarea de Claude Code en la nube a la que se mandan los encargos, si está configurada.
    static var routine: Routine? {
        Routine(
            address: UserDefaults.standard.string(forKey: routineAddressKey) ?? "",
            token: Keychain.read(.routineToken) ?? "")
    }

    /// El español de la región del teléfono, si el teléfono está en español; si no, el de México.
    static var speechLocale: Locale {
        let preferred = Locale.preferredLanguages.first ?? ""
        return Locale(identifier: preferred.hasPrefix("es-") && preferred.count == 5 ? preferred : "es-MX")
    }
}

/// Las claves viven en el llavero de iOS, nunca en el código ni en copias de seguridad.
enum Keychain {
    enum Item: String {
        case apiKey = "gemini-api-key"
        case routineToken = "routine-token"
    }

    static var apiKey: String? { read(.apiKey) }

    static func read(_ item: Item) -> String? {
        var found: CFTypeRef?
        let lookup = query(item).merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(lookup as CFDictionary, &found) == errSecSuccess, let data = found as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// Guarda el valor, o lo borra si llega vacío. Devuelve si funcionó.
    static func save(_ value: String, as item: Item) -> Bool {
        SecItemDelete(query(item) as CFDictionary)
        guard !value.isEmpty else { return true }
        let attributes = query(item).merging([
            kSecValueData: Data(value.utf8),
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 }
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    private static func query(_ item: Item) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "gafas-claude", kSecAttrAccount: item.rawValue]
    }
}
