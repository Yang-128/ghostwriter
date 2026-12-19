import Foundation
import Security

/// A provider that returns a conservative correction of a passage without changing its meaning or voice.
public protocol ProofreadingProvider: Sendable {
    func proofread(_ text: String, language: String?) async throws -> String
}

public enum ProofreadingProviderError: Error, Sendable, Equatable {
    case missingCredential
    case invalidConfiguration
    case inputTooLong
    case httpStatus(Int)
    case networkFailure
    case invalidResponse
    case emptyCorrection
    case rewriteRejected
}

extension ProofreadingProviderError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .missingCredential: "No cloud proofreading API key is saved in Keychain."
        case .invalidConfiguration: "The cloud proofreading endpoint or model is not configured correctly."
        case .inputTooLong: "The passage is empty or exceeds the cloud proofreading limit."
        case .httpStatus(let status): "The proofreading provider returned HTTP \(status)."
        case .networkFailure: "The proofreading request failed after one retry."
        case .invalidResponse: "The proofreading provider returned an invalid response."
        case .emptyCorrection: "The proofreading provider returned an empty correction."
        case .rewriteRejected: "The proposed correction changes too much of the original passage."
        }
    }
}

/// Minimal transport boundary so the provider can be tested without live network requests.
public protocol ProofreadingHTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, Int)
}

private struct URLSessionProofreadingTransport: ProofreadingHTTPTransport {
    let session: URLSession

    func data(for request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ProofreadingProviderError.invalidResponse }
        return (data, http.statusCode)
    }
}

/// OpenAI Responses API adapter. The API key is supplied at request time by the app's
/// credential store; this type never persists or logs it.
public struct OpenAIResponsesProofreader: ProofreadingProvider, Sendable {
    public typealias Credential = @Sendable () throws -> String?

    private let endpoint: URL
    private let model: String
    private let credential: Credential
    private let transport: any ProofreadingHTTPTransport
    private let timeout: TimeInterval
    private let maximumInputCharacters: Int

    public init(
        endpoint: URL = URL(string: "https://api.openai.com/v1/responses")!,
        model: String,
        credential: @escaping Credential,
        transport: (any ProofreadingHTTPTransport)? = nil,
        timeout: TimeInterval = 25,
        maximumInputCharacters: Int = 12_000
    ) {
        self.endpoint = endpoint
        self.model = model
        self.credential = credential
        self.transport = transport ?? URLSessionProofreadingTransport(session: .shared)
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
        let body = ResponsesRequest(
            model: model,
            instructions: system,
            input: text,
            store: false,
            text: .init(format: .init(
                type: "json_schema",
                name: "proofread_result",
                strict: true,
                schema: .init(
                    type: "object",
                    properties: ["corrected_text": .init(type: "string")],
                    required: ["corrected_text"],
                    additionalProperties: false
                )
            ))
        )

        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(body)

        var responseData: Data?
        for attempt in 0..<2 {
            do {
                let (data, statusCode) = try await transport.data(for: request)
                if (200..<300).contains(statusCode) {
                    guard data.count <= 1_000_000 else { throw ProofreadingProviderError.invalidResponse }
                    responseData = data
                    break
                }
                if attempt == 0, statusCode == 429 || statusCode >= 500 {
                    try await Task.sleep(for: .milliseconds(250))
                    continue
                }
                throw ProofreadingProviderError.httpStatus(statusCode)
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as ProofreadingProviderError {
                throw error
            } catch {
                if Task.isCancelled { throw CancellationError() }
                guard attempt == 0 else { throw ProofreadingProviderError.networkFailure }
                try await Task.sleep(for: .milliseconds(250))
            }
        }
        guard let data = responseData else { throw ProofreadingProviderError.networkFailure }
        guard let envelope = try? JSONDecoder().decode(ResponsesResponse.self, from: data),
              let content = envelope.output.first(where: { $0.type == "message" })?.content?.first(where: { $0.type == "output_text" })?.text,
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

private struct ResponsesRequest: Encodable {
    struct Schema: Encodable {
        struct Property: Encodable { let type: String }
        let type: String
        let properties: [String: Property]
        let required: [String]
        let additionalProperties: Bool
    }
    struct StructuredFormat: Encodable {
        let type: String
        let name: String
        let strict: Bool
        let schema: Schema
    }
    struct TextConfiguration: Encodable { let format: StructuredFormat }

    let model: String
    let instructions: String
    let input: String
    let store: Bool
    let text: TextConfiguration
}

private struct ResponsesResponse: Decodable {
    struct OutputItem: Decodable {
        struct Content: Decodable {
            let type: String
            let text: String?
        }
        let type: String
        let content: [Content]?
    }
    let output: [OutputItem]
}

private struct CorrectionPayload: Decodable {
    let correctedText: String
    enum CodingKeys: String, CodingKey { case correctedText = "corrected_text" }
}

/// Injectable storage contract for the cloud provider credential.
public protocol ProofreadingCredentialStore: Sendable {
    func key() throws -> String?
    func save(_ key: String) throws
    func delete() throws
    var hasCredential: Bool { get }
}

/// Login-Keychain storage for the API credential used by cloud proofreading.
public struct KeychainProofreadingCredentialStore: ProofreadingCredentialStore {
    private let service: String
    private let account: String

    public init(service: String = Bundle.main.bundleIdentifier ?? "com.mshl.ghostwriter", account: String = "proofreading-api-key") {
        self.service = service + ".cloud-proofreading"
        self.account = account
    }

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    public func key() throws -> String? {
        var request = query
        request[kSecReturnData] = true
        request[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
                throw ProofreadingCredentialError.unreadable
            }
            return value
        case errSecItemNotFound:
            return nil
        default:
            throw ProofreadingCredentialError.keychainFailure
        }
    }

    public func save(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { try delete(); return }
        let data = Data(trimmed.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData] = data
            item[kSecAttrLabel] = "Ghostwriter cloud proofreading API key"
            let addStatus = SecItemAdd(item as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw ProofreadingCredentialError.keychainFailure }
        } else if status != errSecSuccess {
            throw ProofreadingCredentialError.keychainFailure
        }
    }

    public func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ProofreadingCredentialError.keychainFailure
        }
    }

    public var hasCredential: Bool { (try? key())?.isEmpty == false }
}

public enum ProofreadingCredentialError: Error, Sendable {
    case unreadable
    case keychainFailure
}

extension ProofreadingCredentialError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .unreadable: "The saved cloud proofreading credential could not be read."
        case .keychainFailure: "macOS Keychain could not save, read, or remove the cloud proofreading credential."
        }
    }
}
