import AVFoundation
import GafasCore
import Observation
import Speech

/// Escucha por el micrófono de las gafas (o el del iPhone si no están) y devuelve frases completas.
@MainActor
@Observable
final class Microphone {
    enum Failure: LocalizedError {
        case notAllowed, noInput, recognizerUnavailable

        var errorDescription: String? {
            switch self {
            case .notAllowed: "Falta permiso de micrófono o de reconocimiento de voz. Actívalo en Ajustes del iPhone."
            case .noInput: "No hay ningún micrófono disponible."
            case .recognizerUnavailable: "El reconocimiento de voz no está disponible ahora mismo."
            }
        }
    }

    private(set) var partialText = ""
    private(set) var routeName = ""
    @ObservationIgnored var onInterruption: () -> Void = {}

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let sink = AudioSink()
    @ObservationIgnored private let recognizer = SFSpeechRecognizer(locale: Preferences.speechLocale)
    @ObservationIgnored private var hasTap = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    func start() async throws {
        guard await Self.requestPermissions() else { throw Failure.notAllowed }
        try Task.checkCancellation()

        let session = AVAudioSession.sharedInstance()
        // HFP es el perfil Bluetooth que da acceso al micrófono de las gafas.
        try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothHFP, .defaultToSpeaker])
        try session.setActive(true)
        preferGlasses()
        try startEngine()
        observeAudioChanges()
    }

    func stop() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        sink.set(nil)
        if hasTap { engine.inputNode.removeTap(onBus: 0) }
        hasTap = false
        engine.stop()
        partialText = ""
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Espera a que alguien diga algo y se quede callado.
    func nextUtterance() async throws -> String {
        var failures = 0
        while true {
            try Task.checkCancellation()
            let startedAt = ProcessInfo.processInfo.systemUptime
            if let text = try await recognizeOnce() { return text }
            // Reiniciar es normal cuando nadie habla; hacerlo sin parar indica una avería.
            let wasInstant = ProcessInfo.processInfo.systemUptime - startedAt < 1
            failures = wasInstant ? failures + 1 : 0
            if failures >= 8 { throw Failure.recognizerUnavailable }
            if wasInstant { try await Task.sleep(for: .milliseconds(400)) }
        }
    }

    // MARK: - Reconocimiento

    private enum Event: Sendable {
        case text(String)
        case ended
        case tick
    }

    private func recognizeOnce() async throws -> String? {
        guard let recognizer, recognizer.isAvailable else { throw Failure.recognizerUnavailable }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.contextualStrings = ["Jarvis", "Oye Jarvis"]
        // Si el iPhone puede, el audio no sale del teléfono.
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition

        let (events, continuation) = AsyncStream.makeStream(of: Event.self)
        let recognition = Self.recognize(request, with: recognizer, into: continuation)
        let ticker = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(150))
                continuation.yield(.tick)
            }
        }
        sink.set(request)
        partialText = ""
        defer {
            ticker.cancel()
            sink.set(nil)
            request.endAudio()
            recognition.cancel()
            continuation.finish()
            partialText = ""
        }

        var detector = UtteranceDetector(now: ProcessInfo.processInfo.systemUptime)
        for await event in events {
            let now = ProcessInfo.processInfo.systemUptime
            let decision: UtteranceDetector.Decision
            switch event {
            case .text(let text):
                detector.update(text: text, now: now)
                partialText = text
                decision = .keepListening
            case .tick:
                decision = detector.decide(now: now)
            case .ended:
                decision = detector.end()
            }
            switch decision {
            case .keepListening: continue
            case .finished(let text): return text
            case .restart: return nil
            }
        }
        return nil
    }

    /// Fuera del actor principal a propósito: el sistema llama a este bloque desde otro hilo.
    private nonisolated static func recognize(
        _ request: SFSpeechAudioBufferRecognitionRequest,
        with recognizer: SFSpeechRecognizer,
        into continuation: AsyncStream<Event>.Continuation
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            if let result { continuation.yield(.text(result.bestTranscription.formattedString)) }
            if error != nil || result?.isFinal == true { continuation.yield(.ended) }
        }
    }

    // MARK: - Audio

    /// El motor sigue encendido mientras el asistente piensa y habla. Es lo que permite
    /// que iOS no suspenda la app con la pantalla bloqueada.
    private func startEngine() throws {
        let input = engine.inputNode
        if hasTap { input.removeTap(onBus: 0) }
        hasTap = false
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noInput }
        Self.installTap(on: input, format: format, sink: sink)
        hasTap = true
        engine.prepare()
        try engine.start()
        routeName = AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? "sin micrófono"
    }

    private nonisolated static func installTap(on input: AVAudioInputNode, format: AVAudioFormat, sink: AudioSink) {
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in sink.append(buffer) }
    }

    private func preferGlasses() {
        let session = AVAudioSession.sharedInstance()
        if let bluetooth = session.availableInputs?.first(where: { $0.portType == .bluetoothHFP }) {
            try? session.setPreferredInput(bluetooth)
        }
    }

    private func observeAudioChanges() {
        let center = NotificationCenter.default
        observers = [
            // Las gafas se conectaron o desconectaron: el formato del micrófono cambió.
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.restartEngine() }
            },
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
                let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                guard reason == AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue else { return }
                MainActor.assumeIsolated { self?.preferGlasses() }
            },
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                guard type == AVAudioSession.InterruptionType.began.rawValue else { return }
                MainActor.assumeIsolated { self?.onInterruption() }
            },
        ]
    }

    private func restartEngine() {
        // Cierra el reconocimiento en curso, que esperaba el formato anterior.
        sink.finish()
        do {
            try startEngine()
        } catch {
            onInterruption()
        }
    }

    private nonisolated static func requestPermissions() async -> Bool {
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard speech == .authorized else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }
}

/// Entrega el audio, que llega en el hilo de sonido, a la petición de reconocimiento actual.
private final class AudioSink: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func set(_ request: SFSpeechAudioBufferRecognitionRequest?) {
        lock.withLock { self.request = request }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.withLock { request?.append(buffer) }
    }

    func finish() {
        lock.withLock {
            request?.endAudio()
            request = nil
        }
    }
}
