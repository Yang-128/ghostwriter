import Foundation
import Testing
@testable import Proofing

private struct StubProofreadingTransport: ProofreadingHTTPTransport {
    let body: Data
    let status: Int

    func data(for request: URLRequest) async throws -> (Data, Int) {
        #expect(request.httpMethod == "POST")
        #expect(request.url?.host == "generativelanguage.googleapis.com")
        #expect(request.url?.path.hasSuffix(":generateContent") == true)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "test-secret")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any]
        let config = body?["generationConfig"] as? [String: Any]
        #expect(config?["responseMimeType"] as? String == "application/json")
        let thinking = config?["thinkingConfig"] as? [String: String]
        #expect(thinking?["thinkingLevel"] == "MINIMAL")
        let systemInstruction = body?["systemInstruction"] as? [String: Any]
        let systemParts = systemInstruction?["parts"] as? [[String: String]]
        #expect(systemParts?.first?["text"] != nil)
        #expect(body?["system_instruction"] == nil)
        let contents = body?["contents"] as? [[String: Any]]
        let parts = contents?.first?["parts"] as? [[String: String]]
        #expect(parts?.first?["text"] != nil)
        return (self.body, status)
    }
}

private actor FlakyProofreadingTransport: ProofreadingHTTPTransport {
    let body: Data
    private var attempts = 0
    init(body: Data) { self.body = body }
    func data(for request: URLRequest) async throws -> (Data, Int) {
        attempts += 1
        if attempts == 1 { throw URLError(.timedOut) }
        return (body, 200)
    }
}

private struct BlockingProofreadingTransport: ProofreadingHTTPTransport {
    func data(for request: URLRequest) async throws -> (Data, Int) {
        try await Task.sleep(for: .seconds(30))
        return (Data(), 200)
    }
}

@Suite struct CloudProofreaderTests {
    private func response(_ text: String) throws -> Data {
        let payload = try JSONSerialization.data(withJSONObject: ["corrected_text": text])
        return try JSONSerialization.data(withJSONObject: [
            "candidates": [[
                "content": ["parts": [["text": String(data: payload, encoding: .utf8)!]]]
            ]]
        ])
    }

    @Test func keychainCredentialCanBeSavedReplacedAndDeleted() throws {
        let store = KeychainProofreadingCredentialStore(service: "com.mshl.ghostwriter.tests.\(UUID().uuidString)")
        defer { try? store.delete() }
        #expect(try store.key() == nil)
        try store.save("first-secret")
        #expect(store.hasCredential)
        #expect(try store.key() == "first-secret")
        try store.save("replacement-secret")
        #expect(try store.key() == "replacement-secret")
        try store.delete()
        #expect(try store.key() == nil)
    }

    @Test func sendsGeminiRequestAndReturnsCorrection() async throws {
        let transport = StubProofreadingTransport(body: try response("I will be there tomorrow."), status: 200)
        let provider = GeminiProofreader(model: "gemini-3.5-flash-lite", credential: { "test-secret" }, transport: transport)
        let corrected = try await provider.proofread("  I will be there tomorow.  ", language: "en")
        #expect(corrected == "  I will be there tomorrow.  ")
    }

    @Test func retriesOneTransientNetworkFailure() async throws {
        let transport = FlakyProofreadingTransport(body: try response("A corrected sentence."))
        let provider = GeminiProofreader(credential: { "test-secret" }, transport: transport)
        #expect(try await provider.proofread("A corrected sentnce.", language: "en") == "A corrected sentence.")
    }

    @Test func propagatesTaskCancellation() async {
        let provider = GeminiProofreader(credential: { "test-secret" }, transport: BlockingProofreadingTransport())
        let task = Task { try await provider.proofread("A sentence.", language: "en") }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func rejectsInsecureOrNonGeminiEndpoints() async {
        let provider = GeminiProofreader(
            endpoint: URL(string: "http://example.com/v1beta/models/test:generateContent")!,
            model: "test-model", credential: { "test-secret" },
            transport: StubProofreadingTransport(body: Data(), status: 200)
        )
        await #expect(throws: ProofreadingProviderError.invalidConfiguration) {
            try await provider.proofread("A sentence.", language: "en")
        }
    }

    @Test func rejectsOversizedInputBeforeSendingRequest() async {
        let provider = GeminiProofreader(
            credential: { "test-secret" },
            transport: StubProofreadingTransport(body: Data(), status: 200), maximumInputCharacters: 12
        )
        await #expect(throws: ProofreadingProviderError.inputTooLong) {
            try await provider.proofread("This passage is too long.", language: "en")
        }
    }

    @Test func rejectsMissingCredentialsBeforeSendingRequest() async {
        let provider = GeminiProofreader(
            credential: { nil }, transport: StubProofreadingTransport(body: Data(), status: 200)
        )
        await #expect(throws: ProofreadingProviderError.missingCredential) {
            try await provider.proofread("A sentence.", language: "en")
        }
    }

    @Test func mapsHTTPFailuresWithoutIncludingResponseBody() async throws {
        let provider = GeminiProofreader(
            credential: { "test-secret" },
            transport: StubProofreadingTransport(body: Data("private response".utf8), status: 429)
        )
        await #expect(throws: ProofreadingProviderError.httpStatus(429)) {
            try await provider.proofread("A sentence.", language: "en")
        }
    }

    @Test func rejectsMalformedProviderResponses() async {
        let provider = GeminiProofreader(
            credential: { "test-secret" },
            transport: StubProofreadingTransport(body: Data("not json".utf8), status: 200)
        )
        await #expect(throws: ProofreadingProviderError.invalidResponse) {
            try await provider.proofread("A sentence.", language: "en")
        }
    }

    @Test func rejectsEmptyCorrections() async throws {
        let provider = GeminiProofreader(
            credential: { "test-secret" },
            transport: StubProofreadingTransport(body: try response("  "), status: 200)
        )
        await #expect(throws: ProofreadingProviderError.emptyCorrection) {
            try await provider.proofread("A sentence.", language: "en")
        }
    }

    @Test func rejectsLargeRewrites() async throws {
        let rewrite = String(repeating: "A completely different response. ", count: 8)
        let provider = GeminiProofreader(
            credential: { "test-secret" },
            transport: StubProofreadingTransport(body: try response(rewrite), status: 200)
        )
        await #expect(throws: ProofreadingProviderError.rewriteRejected) {
            try await provider.proofread("A short sentence.", language: "en")
        }
    }

    @Test func skipsThoughtPartsInGeminiResponse() async throws {
        let payload = try JSONSerialization.data(withJSONObject: ["corrected_text": "I need to fix this sentence."])
        let body = try JSONSerialization.data(withJSONObject: [
            "candidates": [[
                "content": ["parts": [
                    ["thought": true, "text": "thinking notes not json"],
                    ["text": String(data: payload, encoding: .utf8)!]
                ]]
            ]]
        ])
        let provider = GeminiProofreader(
            credential: { "test-secret" },
            transport: StubProofreadingTransport(body: body, status: 200)
        )
        #expect(try await provider.proofread("I need to fi this sentence.", language: "en") == "I need to fix this sentence.")
    }

    @Test func retriesHTTP429And503Once() async throws {
        let retry429 = FlakyHTTPTransport(firstStatus: 429, body: try response("Fixed."))
        let p429 = GeminiProofreader(credential: { "test-secret" }, transport: retry429)
        #expect(try await p429.proofread("Fixd.", language: "en") == "Fixed.")
        #expect(await retry429.attempts == 2)

        let retry503 = FlakyHTTPTransport(firstStatus: 503, body: try response("Fixed."))
        let p503 = GeminiProofreader(credential: { "test-secret" }, transport: retry503)
        #expect(try await p503.proofread("Fixd.", language: "en") == "Fixed.")
        #expect(await retry503.attempts == 2)
    }

    @Test func doesNotRetryHTTP400() async throws {
        let transport = FlakyHTTPTransport(firstStatus: 400, body: Data())
        let provider = GeminiProofreader(credential: { "test-secret" }, transport: transport)
        await #expect(throws: ProofreadingProviderError.httpStatus(400)) {
            try await provider.proofread("A sentence.", language: "en")
        }
        #expect(await transport.attempts == 1)
    }

    @Test func validatesCloudModelIdentifiers() async {
        #expect(CloudProofreadingConfiguration(provider: .gemini, model: "gemini-3.5-flash-lite").isValid)
        #expect(CloudProofreadingConfiguration(provider: .gemini, model: "  gemini-2.5-flash  ").validatedModel == "gemini-2.5-flash")
        #expect(!CloudProofreadingConfiguration(provider: .gemini, model: "").isValid)
        #expect(!CloudProofreadingConfiguration(provider: .gemini, model: "   ").isValid)
        #expect(!CloudProofreadingConfiguration(provider: .gemini, model: "model/../../secret").isValid)
        #expect(!CloudProofreadingConfiguration(provider: .gemini, model: "model?key=abc").isValid)
        #expect(!CloudProofreadingConfiguration(provider: .gemini, model: String(repeating: "a", count: 129)).isValid)

        let invalid = GeminiProofreader(
            model: "bad/model", credential: { "test-secret" },
            transport: StubProofreadingTransport(body: Data(), status: 200)
        )
        await #expect(throws: ProofreadingProviderError.invalidConfiguration) {
            try await invalid.proofread("A sentence.", language: "en")
        }
    }

    @Test func usesProviderScopedKeychainCredentials() throws {
        let store = KeychainProofreadingCredentialStore(
            provider: .gemini,
            service: "com.mshl.ghostwriter.tests.\(UUID().uuidString)"
        )
        defer { try? store.delete() }
        try store.save("provider-secret")
        #expect(try store.key() == "provider-secret")
    }
}

private actor FlakyHTTPTransport: ProofreadingHTTPTransport {
    let firstStatus: Int
    let body: Data
    private(set) var attempts = 0

    init(firstStatus: Int, body: Data) {
        self.firstStatus = firstStatus
        self.body = body
    }

    func data(for request: URLRequest) async throws -> (Data, Int) {
        attempts += 1
        if attempts == 1 { return (Data(), firstStatus) }
        return (body, 200)
    }
}
