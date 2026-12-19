import Foundation
import Testing
@testable import Proofing

private struct StubProofreadingTransport: ProofreadingHTTPTransport {
    let body: Data
    let status: Int

    func data(for request: URLRequest) async throws -> (Data, Int) {
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/v1/responses")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-secret")
        let requestBody = try JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any]
        #expect(requestBody?["store"] as? Bool == false)
        return (body, status)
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
        let content = try JSONSerialization.data(withJSONObject: ["corrected_text": text])
        let contentString = String(data: content, encoding: .utf8)!
        return try JSONSerialization.data(withJSONObject: [
            "output": [["type": "message", "content": [["type": "output_text", "text": contentString]]]]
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

    @Test func returnsCorrectionAndPreservesSurroundingWhitespace() async throws {
        let transport = StubProofreadingTransport(body: try response("I will be there tomorrow."), status: 200)
        let provider = OpenAIResponsesProofreader(
            model: "test-model", credential: { "test-secret" }, transport: transport
        )
        let corrected = try await provider.proofread("  I will be there tomorow.  ", language: "en")
        #expect(corrected == "  I will be there tomorrow.  ")
    }


    @Test func retriesOneTransientNetworkFailure() async throws {
        let transport = FlakyProofreadingTransport(body: try response("A corrected sentence."))
        let provider = OpenAIResponsesProofreader(
            model: "test-model", credential: { "test-secret" }, transport: transport
        )
        #expect(try await provider.proofread("A corrected sentnce.", language: "en") == "A corrected sentence.")
    }



    @Test func propagatesTaskCancellation() async {
        let provider = OpenAIResponsesProofreader(
            model: "test-model", credential: { "test-secret" },
            transport: BlockingProofreadingTransport()
        )
        let task = Task { try await provider.proofread("A sentence.", language: "en") }
        task.cancel()
        await #expect(throws: CancellationError.self) {
            try await task.value
        }
    }

    @Test func rejectsInsecureEndpoints() async {
        let provider = OpenAIResponsesProofreader(
            endpoint: URL(string: "http://example.com/v1/responses")!,
            model: "test-model", credential: { "test-secret" },
            transport: StubProofreadingTransport(body: Data(), status: 200)
        )
        await #expect(throws: ProofreadingProviderError.invalidConfiguration) {
            try await provider.proofread("A sentence.", language: "en")
        }
    }

    @Test func rejectsOversizedInputBeforeSendingRequest() async {
        let provider = OpenAIResponsesProofreader(
            model: "test-model", credential: { "test-secret" },
            transport: StubProofreadingTransport(body: Data(), status: 200),
            maximumInputCharacters: 12
        )
        await #expect(throws: ProofreadingProviderError.inputTooLong) {
            try await provider.proofread("This passage is too long.", language: "en")
        }
    }

    @Test func rejectsMissingCredentialsBeforeSendingRequest() async {
        let provider = OpenAIResponsesProofreader(
            model: "test-model", credential: { nil },
            transport: StubProofreadingTransport(body: Data(), status: 200)
        )
        await #expect(throws: ProofreadingProviderError.missingCredential) {
            try await provider.proofread("A sentence.", language: "en")
        }
    }

    @Test func mapsHTTPFailuresWithoutIncludingResponseBody() async throws {
        let transport = StubProofreadingTransport(body: Data("private response".utf8), status: 429)
        let provider = OpenAIResponsesProofreader(
            model: "test-model", credential: { "test-secret" }, transport: transport
        )
        await #expect(throws: ProofreadingProviderError.httpStatus(429)) {
            try await provider.proofread("A sentence.", language: "en")
        }
    }

    @Test func acceptsReasoningItemsWithoutMessageContent() async throws {
        let message = try JSONSerialization.jsonObject(with: response("A corrected sentence.")) as! [String: Any]
        var output = message["output"] as! [[String: Any]]
        output.insert(["type": "reasoning", "id": "reasoning-test"], at: 0)
        let body = try JSONSerialization.data(withJSONObject: ["output": output])
        let provider = OpenAIResponsesProofreader(
            model: "test-model", credential: { "test-secret" },
            transport: StubProofreadingTransport(body: body, status: 200)
        )
        #expect(try await provider.proofread("A corrected sentnce.", language: "en") == "A corrected sentence.")
    }

    @Test func rejectsMalformedProviderResponses() async {
        let provider = OpenAIResponsesProofreader(
            model: "test-model", credential: { "test-secret" },
            transport: StubProofreadingTransport(body: Data("not json".utf8), status: 200)
        )
        await #expect(throws: ProofreadingProviderError.invalidResponse) {
            try await provider.proofread("A sentence.", language: "en")
        }
    }

    @Test func rejectsEmptyCorrections() async throws {
        let provider = OpenAIResponsesProofreader(
            model: "test-model", credential: { "test-secret" },
            transport: StubProofreadingTransport(body: try response("  "), status: 200)
        )
        await #expect(throws: ProofreadingProviderError.emptyCorrection) {
            try await provider.proofread("A sentence.", language: "en")
        }
    }

    @Test func rejectsLargeRewrites() async throws {
        let original = "A short sentence."
        let rewrite = String(repeating: "A completely different response. ", count: 8)
        let provider = OpenAIResponsesProofreader(
            model: "test-model", credential: { "test-secret" },
            transport: StubProofreadingTransport(body: try response(rewrite), status: 200)
        )
        await #expect(throws: ProofreadingProviderError.rewriteRejected) {
            try await provider.proofread(original, language: "en")
        }
    }
}
