#if canImport(Darwin)
import Foundation

public struct HTTPTransport: AITransport {
    public init() {}

    public func lines(model: String, body: Data, headers: [String: String]) async throws -> AsyncThrowingStream<String, Error> {
        let address = "https://generativelanguage.googleapis.com/v1beta/models/\(model):streamGenerateContent?alt=sse"
        guard let endpoint = URL(string: address) else { throw AIError.modelUnavailable }
        var request = URLRequest(url: endpoint, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.httpBody = body
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            var errorBody = ""
            for try await line in bytes.lines { errorBody += line }
            throw AIError.from(status: status, body: errorBody)
        }

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await line in bytes.lines { continuation.yield(line) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
#endif
