import Foundation
import MWDATCamera
import MWDATCore
import Observation

/// Todo lo que pasa por el SDK de Meta: registro, permisos y cámara.
@MainActor
@Observable
final class Glasses {
    enum Failure: LocalizedError {
        case notRegistered, cameraNotAllowed, notConnected, timedOut, closed

        var errorDescription: String? {
            switch self {
            case .notRegistered: "Las gafas no están conectadas a esta app. Hay que conectarlas en Ajustes."
            case .cameraNotAllowed: "Falta el permiso de cámara de las gafas. Se da en Ajustes."
            case .notConnected: "No encuentro las gafas. Deben estar encendidas, abiertas y puestas."
            case .timedOut: "Las gafas tardaron demasiado en mandar la foto."
            case .closed: "Las gafas cerraron la cámara."
            }
        }
    }

    private(set) var isRegistered = false
    private(set) var isCameraAllowed = false
    /// Emparejamiento por Wi-Fi pendiente de confirmar; el SDK decide cuándo empieza y termina.
    private(set) var pairing: WiFiAwarePairingHandle?
    var errorMessage: String?

    @ObservationIgnored private let wearables = Wearables.shared
    @ObservationIgnored private let selector: AutoDeviceSelector
    @ObservationIgnored private var session: DeviceSession?

    init() {
        selector = AutoDeviceSelector(wearables: Wearables.shared)
    }

    // MARK: - Registro y permisos

    func observeRegistration() async {
        for await state in wearables.registrationStateStream() {
            isRegistered = state == .registered
            await refreshCameraPermission()
        }
    }

    func observePairing() async {
        for await state in wearables.wiFiAwarePairingUpdates {
            if case .awaitingConfirmation(let handle) = state { pairing = handle } else { pairing = nil }
        }
    }

    func register() async {
        do {
            try await wearables.startRegistration()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func unregister() async {
        do {
            try await wearables.startUnregistration()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func requestCamera() async {
        do {
            isCameraAllowed = try await wearables.requestPermission(.camera) == .granted
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refreshCameraPermission() async {
        guard isRegistered else {
            isCameraAllowed = false
            return
        }
        isCameraAllowed = (try? await wearables.checkPermissionStatus(.camera)) == .granted
    }

    func handle(_ url: URL) async {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard items.contains(where: { $0.name == "metaWearablesAction" }) else { return }
        do {
            _ = try await wearables.handleUrl(url)
            await refreshCameraPermission()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Foto

    func takePhoto() async throws -> Data {
        guard isRegistered else { throw Failure.notRegistered }
        guard try await wearables.checkPermissionStatus(.camera) == .granted else { throw Failure.cameraNotAllowed }

        let session = try await startedSession()
        guard let camera = try session.addCamera(config: StreamConfiguration()) else { throw Failure.notConnected }
        let result: Result<Data, Error>
        do {
            result = .success(try await capture(with: camera.photo))
        } catch {
            result = .failure(error)
        }
        camera.stop()
        // La sesión solo admite una cámara: se espera a que esta se cierre antes de otra foto.
        for _ in 0..<20 where camera.state != .stopped {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return try result.get()
    }

    func closeSession() {
        session?.stop()
        session = nil
    }

    private enum PhotoEvent: Sendable {
        case state(PhotoState)
        case data(Data)
    }

    private func capture(with photo: Photo) async throws -> Data {
        let (events, continuation) = AsyncThrowingStream.makeStream(of: PhotoEvent.self)
        let tokens = ListenerTokenBag()
        photo.statePublisher.listen { continuation.yield(.state($0)) }.store(in: tokens)
        photo.photoDataPublisher.listen { continuation.yield(.data($0.imageData)) }.store(in: tokens)
        photo.errorPublisher.listen { continuation.finish(throwing: $0) }.store(in: tokens)
        let timeout = Self.fail(continuation, after: .seconds(30))
        defer {
            timeout.cancel()
            tokens.clear()
            photo.stop()
        }

        photo.start()
        var requested = false
        for try await event in events {
            switch event {
            case .state(.started) where !requested:
                requested = true
                photo.capturePhoto(resolution: .medium, quality: .medium)
            case .state(.stopped) where requested:
                throw Failure.closed
            case .state:
                break
            case .data(let data):
                return data
            }
        }
        throw CancellationError()
    }

    /// Reutiliza la sesión abierta con las gafas o abre una nueva.
    private func startedSession() async throws -> DeviceSession {
        if let session {
            if session.state == .started { return session }
            closeSession()
        }

        // Recién abierta la app, el SDK tarda un poco en encontrar las gafas.
        for _ in 0..<30 where selector.activeDevice == nil {
            try await Task.sleep(for: .milliseconds(200))
        }
        guard selector.activeDevice != nil else { throw Failure.notConnected }

        let new = try wearables.createSession(deviceSelector: selector)
        let (states, continuation) = AsyncThrowingStream.makeStream(of: DeviceSessionState.self)
        let tokens = ListenerTokenBag()
        new.statePublisher.listen { continuation.yield($0) }.store(in: tokens)
        new.errorPublisher.listen { error in
            // Es solo un aviso de versión; la sesión sigue funcionando.
            if error != .dwaOutOfStuRange { continuation.finish(throwing: error) }
        }.store(in: tokens)
        let timeout = Self.fail(continuation, after: .seconds(15))
        defer {
            timeout.cancel()
            tokens.clear()
        }

        do {
            try new.start()
            for try await state in states {
                if state == .started {
                    session = new
                    return new
                }
                if state == .stopped { throw Failure.closed }
            }
            throw CancellationError()
        } catch {
            new.stop()
            throw error
        }
    }

    private nonisolated static func fail<Element: Sendable>(
        _ continuation: AsyncThrowingStream<Element, Error>.Continuation, after delay: Duration
    ) -> Task<Void, Never> {
        Task {
            guard (try? await Task.sleep(for: delay)) != nil else { return }
            continuation.finish(throwing: Failure.timedOut)
        }
    }
}
