import Foundation
import Testing

@testable import GafasCore

// MARK: - Dobles de prueba

/// Contesta con respuestas grabadas y guarda lo que se envió.
private actor FakeTransport: AITransport {
    enum Reply { case chunks([String]), fail(AIError) }
    private var replies: [Reply]
    private(set) var bodies: [JSONValue] = []
    private(set) var models: [String] = []

    init(_ replies: [Reply]) { self.replies = replies }

    func lines(model: String, body: Data, headers: [String: String]) async throws -> AsyncThrowingStream<String, Error> {
        bodies.append(try JSONDecoder().decode(JSONValue.self, from: body))
        models.append(model)
        switch replies.removeFirst() {
        case .fail(let error): throw error
        case .chunks(let chunks):
            return AsyncThrowingStream { continuation in
                for chunk in chunks { continuation.yield("data: " + chunk); continuation.yield("") }
                continuation.finish()
            }
        }
    }
}

private actor Recorder<Item: Sendable> {
    private(set) var items: [Item] = []
    func add(_ item: Item) { items.append(item) }
}

private func chunk(_ parts: String, finish: String? = nil) -> String {
    let reason = finish.map { #","finishReason":"\#($0)""# } ?? ""
    return #"{"candidates":[{"content":{"role":"model","parts":[\#(parts)]}\#(reason)}]}"#
}

private func text(_ pieces: String..., finish: String = "STOP") -> FakeTransport.Reply {
    var chunks = pieces.map { chunk(#"{"text":"\#($0)"}"#) }
    chunks[chunks.count - 1] = chunk(#"{"text":"\#(pieces.last!)"}"#, finish: finish)
    return .chunks(chunks)
}

private func tool(_ name: String, _ args: String) -> FakeTransport.Reply {
    .chunks([
        chunk(#"{"text":"Déjame ver"}"#),
        chunk(#"{"functionCall":{"name":"\#(name)","args":\#(args),"id":"c1"},"thoughtSignature":"firma"}"#, finish: "STOP"),
    ])
}

private let mexico = TimeZone(identifier: "America/Mexico_City")!

private func makeConversation(
    _ transport: FakeTransport, runTool: @escaping @Sendable (ToolCall) async -> ToolOutput = { _ in .text("ok") }
) -> Conversation {
    Conversation(transport: transport, apiKey: "k", timeZone: mexico, retryDelay: .zero, runTool: runTool)
}

// MARK: - Conversación

@Test func speaksSentencesAsTheyArrive() async throws {
    let transport = FakeTransport([text("Hola. ¿Có", "mo estás? Bien")])
    let spoken = Recorder<String>()
    try await makeConversation(transport).send("hola", now: Date(timeIntervalSince1970: 1_766_500_000)) { await spoken.add($0) }

    #expect(await spoken.items == ["Hola.", "¿Cómo estás?", "Bien"])
    #expect(await transport.models == ["gemini-3.5-flash-lite"])
    let body = await transport.bodies[0]
    guard case .array(let contents)? = body["contents"] else { Issue.record("sin mensajes"); return }
    #expect(contents[0]["parts"] == [["text": "[Tuesday 2025-12-23T08:26 (America/Mexico_City)] hola"]])
    #expect(body["generationConfig"]?["thinkingConfig"]?["thinkingLevel"] == "MINIMAL")
}

@Test func photoGoesBackInsideTheFunctionResponse() async throws {
    let transport = FakeTransport([tool("take_photo", "{}"), text("Es un gato.")])
    let spoken = Recorder<String>()
    let conversation = makeConversation(transport) { call in
        #expect(call == .takePhoto)
        return .jpeg(Data([1, 2, 3]))
    }
    try await conversation.send("qué es esto") { await spoken.add($0) }

    #expect(await spoken.items == ["Déjame ver", "Es un gato."])
    guard case .array(let sent)? = await transport.bodies[1]["contents"] else { Issue.record("sin mensajes"); return }
    #expect(sent.count == 3)
    // La firma de la llamada vuelve intacta.
    #expect(sent[1] == [
        "role": "model",
        "parts": [
            ["text": "Déjame ver"],
            ["functionCall": ["name": "take_photo", "args": [:], "id": "c1"], "thoughtSignature": "firma"],
        ],
    ])
    guard case .array(let results)? = sent[2]["parts"], let response = results[0]["functionResponse"] else {
        Issue.record("sin resultado"); return
    }
    #expect(sent[2]["role"] == "user")
    #expect(response["id"] == "c1" && response["name"] == "take_photo")
    #expect(response["response"] == ["image": ["$ref": "foto-1.jpg"]])
    guard case .array(let images)? = response["parts"] else { Issue.record("sin foto"); return }
    #expect(images[0]["inlineData"]?["data"] == "AQID")
    #expect(images[0]["inlineData"]?["displayName"] == "foto-1.jpg")
}

@Test func laterRequestsOnlyAppendToEarlierOnes() async throws {
    let transport = FakeTransport([tool("take_photo", "{}"), text("Uno."), text("Dos.")])
    let conversation = makeConversation(transport)
    try await conversation.send("a") { _ in }
    try await conversation.send("b") { _ in }
    let bodies = await transport.bodies
    for (earlier, later) in zip(bodies, bodies.dropFirst()) {
        guard case .array(let a)? = earlier["contents"], case .array(let b)? = later["contents"] else {
            Issue.record("sin mensajes"); return
        }
        #expect(Array(b.prefix(a.count)) == a)
        #expect(earlier["tools"] == later["tools"] && earlier["systemInstruction"] == later["systemInstruction"])
    }
}

@Test func invalidToolInputIsReportedWithoutRunning() async throws {
    let transport = FakeTransport([tool("create_reminder", #"{"title":"x","due":"mañana"}"#), text("Perdón.")])
    let ran = Recorder<ToolCall>()
    let conversation = makeConversation(transport) { await ran.add($0); return .text("ok") }
    try await conversation.send("recuérdame") { _ in }
    #expect(await ran.items.isEmpty)
    guard case .array(let results)? = await conversation.history[2]["parts"] else { Issue.record("sin resultado"); return }
    #expect(results[0]["functionResponse"]?["response"]?["error"] != nil)
}

@Test func retriesTransientErrorsOnly() async throws {
    let flaky = FakeTransport([.fail(.overloaded), .fail(.overloaded), text("Listo.")])
    try await makeConversation(flaky).send("hola") { _ in }
    #expect(await flaky.bodies.count == 3)

    let badKey = FakeTransport([.fail(.invalidKey)])
    let conversation = makeConversation(badKey)
    await #expect(throws: AIError.invalidKey) { try await conversation.send("hola") { _ in } }
    #expect(await badKey.bodies.count == 1)
    #expect(await conversation.history.isEmpty)
}

@Test func exhaustedFreeLimitSwitchesModel() async throws {
    let transport = FakeTransport([.fail(.rateLimited), text("Hola."), text("Otra vez.")])
    let conversation = makeConversation(transport)
    try await conversation.send("hola") { _ in }
    try await conversation.send("hola") { _ in }
    #expect(await transport.models == ["gemini-3.5-flash-lite", "gemini-3.1-flash-lite", "gemini-3.1-flash-lite"])
}

@Test func doesNotRepeatWhatWasAlreadySpoken() async throws {
    let transport = FakeTransport([.chunks([
        chunk(#"{"text":"Hola. Esto "}"#),
        #"{"error":{"code":503,"message":"x","status":"UNAVAILABLE"}}"#,
    ])])
    let conversation = makeConversation(transport)
    await #expect(throws: AIError.overloaded) { try await conversation.send("hola") { _ in } }
    #expect(await transport.bodies.count == 1)
}

@Test func failureAfterAnActionKeepsItInHistory() async throws {
    let transport = FakeTransport([tool("create_reminder", #"{"title":"leche"}"#), .fail(.invalidKey), text("Ya está.")])
    let conversation = makeConversation(transport)
    await #expect(throws: AIError.invalidKey) { try await conversation.send("recuérdame") { _ in } }
    #expect(await conversation.history.count == 3)
    try await conversation.send("¿lo creaste?") { _ in }
}

@Test func refusalAndTruncationLeaveNoTrace() async throws {
    for (finish, error) in [("SAFETY", AIError.refused), ("MAX_TOKENS", .incomplete)] {
        let conversation = makeConversation(FakeTransport([text("Mmm", finish: finish)]))
        await #expect(throws: error) { try await conversation.send("x") { _ in } }
        #expect(await conversation.history.isEmpty)
    }
    let blocked = makeConversation(FakeTransport([.chunks([#"{"promptFeedback":{"blockReason":"SAFETY"}}"#])]))
    await #expect(throws: AIError.refused) { try await blocked.send("x") { _ in } }
}

@Test func connectionCutMidAnswerIsAnError() async throws {
    let transport = FakeTransport([.chunks([chunk(#"{"text":"Hola"}"#)])])
    await #expect(throws: AIError.incomplete) { try await makeConversation(transport).send("x") { _ in } }
}

@Test func endlessToolLoopStops() async throws {
    let transport = FakeTransport(Array(repeating: tool("take_photo", "{}"), count: 20))
    await #expect(throws: AIError.tooManySteps) { try await makeConversation(transport).send("x") { _ in } }
    #expect(await transport.bodies.count == Conversation.maxSteps)
}

@Test func splitTextKeepsItsSignature() throws {
    var response = ResponseAccumulator()
    _ = try response.consume(line: "data: " + chunk(#"{"text":"Ho"}"#))
    _ = try response.consume(line: "data: " + chunk(#"{"text":"la","thoughtSignature":"s"}"#, finish: "STOP"))
    #expect(response.parts == [["text": "Hola", "thoughtSignature": "s"]])
    #expect(response.isFinished)
}

// MARK: - Piezas sueltas

@Test func chunkerKeepsDecimalsAndStripsMarkdown() {
    var chunker = SentenceChunker()
    #expect(chunker.add("Cuesta 3.5 pesos. **Bien** hecho! ") == ["Cuesta 3.5 pesos.", "Bien hecho!"])
    #expect(chunker.add("- Ver [esto](http://x.y)\n") == ["Ver esto"])
    #expect(chunker.flush() == nil)
}

@Test func wakeWord() {
    #expect(WakeWord.command(in: "Oye Jarvis, ¿qué hora es?") == "¿qué hora es?")
    #expect(WakeWord.command(in: "Yarbis qué es esto") == "qué es esto")
    #expect(WakeWord.command(in: "Jarvis") == "")
    #expect(WakeWord.command(in: "ayer vi una película de Jarvis") == nil)
    #expect(WakeWord.command(in: "pásame la sal") == nil)
}

@Test func utteranceEndsAfterSilence() {
    var detector = UtteranceDetector(now: 0)
    #expect(detector.decide(now: 10) == .keepListening)
    #expect(detector.decide(now: 46) == .restart)
    detector.update(text: "hola", now: 47)
    detector.update(text: "hola", now: 48)
    #expect(detector.decide(now: 48) == .keepListening)
    #expect(detector.decide(now: 48.5) == .finished("hola"))
}

@Test func toolDatesAreLocal() throws {
    let call = try ToolCall(name: "create_calendar_event", input: ["title": "Cita", "start": "2026-12-24T09:00"], timeZone: mexico)
    #expect(call == .createEvent(title: "Cita", start: ISO8601DateFormatter().date(from: "2026-12-24T15:00:00Z")!, minutes: 60))
    #expect(throws: (any Error).self) { try ToolCall(name: "borrar_todo", input: [:]) }
}

@Test func httpErrorsAreExplained() {
    #expect(AIError.from(status: 400, body: #"{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT"}}"#) == .invalidKey)
    #expect(AIError.from(status: 429, body: #"{"error":{"status":"RESOURCE_EXHAUSTED"}}"#) == .rateLimited)
    #expect(AIError.from(status: 404, body: "{}") == .modelUnavailable)
    #expect(AIError.from(status: 503, body: "<html>").isRetryable)
}

// MARK: - Encargar tareas

@Test func routineOnlyAcceptsTheOfficialAddress() {
    let good = "https://api.anthropic.com/v1/claude_code/routines/trig_01/fire"
    #expect(Routine(address: good, token: "t")?.headers["authorization"] == "Bearer t")
    #expect(Routine(address: good, token: "") == nil)
    for bad in ["http://api.anthropic.com/v1/claude_code/routines/trig_01/fire",
                "https://api.anthropic.com.evil.com/v1/claude_code/routines/trig_01/fire",
                "https://api.anthropic.com/v1/messages", ""] {
        #expect(Routine(address: bad, token: "t") == nil)
    }
}

@Test func delegationIsOfferedOnlyWhenConfigured() async throws {
    for canDelegate in [true, false] {
        let transport = FakeTransport([text("Hola.")])
        let conversation = Conversation(transport: transport, apiKey: "k", canDelegate: canDelegate) { _ in .text("") }
        try await conversation.send("hola") { _ in }
        guard case .array(let groups)? = await transport.bodies[0]["tools"],
            case .array(let tools)? = groups.first?["functionDeclarations"]
        else {
            Issue.record("sin herramientas"); return
        }
        #expect(tools.contains { $0["name"] == "delegate_task" } == canDelegate)
    }
    #expect(try ToolCall(name: "delegate_task", input: ["task": "x"]) == .delegate(task: "x"))
}
