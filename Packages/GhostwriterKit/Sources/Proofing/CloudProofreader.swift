import Foundation

/// A provider that returns a conservative correction of a passage without changing its meaning or voice.
public protocol ProofreadingProvider: Sendable {
    func proofread(_ text: String, language: String?) async throws -> String
}

public enum ProofreadingProviderError: Error, Sendable, Equatable {
    case missingCredential
    case invalidConfiguration
    case inputTooLong
    case httpStatus(Int)
    case invalidResponse
    case emptyCorrection
    case rewriteRejected
}

/// Minimal transport boundary so the provider can be tested without live network requests.
public protocol ProofreadingHTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: ProofreadingHTTPTransport {}

/// OpenAI-compatible Chat Completions adapter. The API key is supplied at request time by the app's
/// credential store; this type never persists or logs it.
public struct OpenAICompatibleProofreader: ProofreadingProvider, Sendable {
    public typealias Credential = @Sendable () throws -> String?

    private let endpoint: URL
    private let model: String
    private let credential: Credential
    private let transport: any ProofreadingHTTPTransport
    private let timeout: TimeInterval
    private let maximumInputCharacters: Int

    public init(
        endpoint: URL = URL(string: "https://api.openai.com/v1/chat/completions")!,
        model: String,
        credential: @escaping Credential,
        transport: any ProofreadingHTTPTransport = URLSession.shared,
        timeout: TimeInterval = 25,
        maximumInputCharacters: Int = 12_000
    ) {
        self.endpoint = endpoint
        self.model = model
        self.credential = credential
        self.transport = transport
        self.timeout = timeout
        self.maximumInputCharacters = maximumInputCharacters
    }

    public func proofread(_ text: String, language: String? = nil) async throws -> String {
        guard endpoint.scheme == "https", endpoint.host != nil, !model.isEmpty else {
            throw ProofreadingProviderError.invalidConfiguration
        }
        guard !text.isEmpty, text.count <= maximumInputCharacters else {
            throw ProofreadingProviderError.inputTooLong
        }
        guard let key = try credential(), !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ProofreadingProviderError.missingCredential
        }

        let languageInstruction = language.map { " The language is \($0)." } ?? ""
        let system = """
        You are a conservative proofreader. Correct only clear spelling, grammar, and punctuation errors.
        Preserve the writer's meaning, wording, tone, formatting, and line breaks. Do not answer questions,
        add content, explain edits, or rewrite correct prose. Return only a JSON object with one string field
        named corrected_text. If the text is already correct, return it unchanged.\(languageInstruction)
        """
        let body = ChatRequest(
            model: model,
            messages: [
                .init(role: "system", content: system),
                .init(role: "user", content: text)
            ],
            responseFormat: .init(type: "json_object"),
            temperature: 0
        )

        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, rawResponse) = try await transport.data(for: request)
        guard let response = rawResponse as? HTTPURLResponse else {
            throw ProofreadingProviderError.invalidResponse
        }
        guard (200..<300).contains(response.statusCode) else {
            throw ProofreadingProviderError.httpStatus(response.statusCode)
        }
        guard let envelope = try? JSONDecoder().decode(ChatResponse.self, from: data),
              let content = envelope.choices.first?.message.content,
              let contentData = content.data(using: .utf8),
              let payload = try? JSONDecoder().decode(CorrectionPayload.self, from: contentData)
        else {
            throw ProofreadingProviderError.invalidResponse
        }

        let corrected = payload.correctedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !corrected.isEmpty else { throw ProofreadingProviderError.emptyCorrection }
        let proofread = Proofread(original: text, modelOutput: corrected)
        guard !proofread.rewritesTooMuch else { throw ProofreadingProviderError.rewriteRejected }
        return proofread.corrected
    }
}

private struct ChatRequest: Encodable {
    struct Message: Encodable {
        let role: String
        let content: String
    }
    struct ResponseFormat: Encodable {
        let type: String
    }
    let model: String
    let messages: [Message]
    let responseFormat: ResponseFormat
    let temperature: Double

    enum CodingKeys: String, CodingKey {
        case model, messages, temperature
        case responseFormat = "response_format"
    }
}

private struct ChatResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable { let content: String? }
        let message: Message
    }
    let choices: [Choice]
}

private struct CorrectionPayload: Decodable {
    let correctedText: String
    enum CodingKeys: String, CodingKey { case correctedText = "corrected_text" }
}
