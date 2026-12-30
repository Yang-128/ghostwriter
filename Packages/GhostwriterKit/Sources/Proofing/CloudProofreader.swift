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
        case .missingCredential: "No Google Gemini API key is saved in Keychain."
        case .invalidConfiguration: "The Gemini endpoint or model is not configured correctly."
        case .inputTooLong: "The passage is empty or exceeds the cloud proofreading limit."
        case .httpStatus(let status): "Google Gemini returned HTTP \(status)."
        case .networkFailure: "The Gemini proofreading request failed after one retry."
        case .invalidResponse: "Google Gemini returned an invalid response."
        case .emptyCorrection: "Google Gemini returned an empty correction."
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

/// Supported cloud proofreading providers.
public enum CloudProofreadingProviderID: String, CaseIterable, Identifiable, Sendable {
    case gemini

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .gemini: "Google Gemini"
        }
    }

    public var defaultModel: String {
        switch self {
        case .gemini: "gemini-3.5-flash-lite"
        }
    }

    public var keychainAccount: String {
        switch self {
        case .gemini: "gemini-api-key"
        }
    }

    public func keychainServiceSuffix() -> String {
        ".\(rawValue)-cloud-proofreading"
    }

    public func endpoint(forModel model: String) -> URL? {
        guard let valid = CloudProofreadingConfiguration.validatedModel(model) else { return nil }
        switch self {
        case .gemini:
            return URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(valid):generateContent")
        }
    }
}

/// Validated provider and model configuration for optional cloud proofreading.
public struct CloudProofreadingConfiguration: Sendable, Hashable {
    public static let maxModelLength = 128

    public var provider: CloudProofreadingProviderID
    public var model: String

    public init(provider: CloudProofreadingProviderID = .gemini, model: String? = nil) {
        self.provider = provider
        self.model = model ?? provider.defaultModel
    }

    /// Trims surrounding whitespace and permits only URL-safe model identifiers (`A-Z`, `a-z`, `0-9`, `-`, `_`, `.`).
    public static func validatedModel(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxModelLength else { return nil }
        guard trimmed.unicodeScalars.allSatisfy({ scalar in
            (scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" || scalar == "."))
        }) else {
            return nil
        }
        guard !trimmed.contains("..") else { return nil }
        return trimmed
    }

    public var validatedModel: String? { Self.validatedModel(model) }
    public var endpoint: URL? { provider.endpoint(forModel: model) }
    public var isValid: Bool { endpoint != nil }
}

/// Gemini generateContent adapter. The API key is supplied at request time and is never persisted or logged here.
public struct GeminiProofreader: ProofreadingProvider, Sendable {
    public typealias Credential = @Sendable () throws -> String?

    private let endpoint: URL?
    private let model: String
    private let credential: Credential
    private let transport: any ProofreadingHTTPTransport
    private let timeout: TimeInterval
    private let maximumInputCharacters: Int

    public init(
        endpoint: URL? = nil,
        model: String = CloudProofreadingProviderID.gemini.defaultModel,
        credential: @escaping Credential,
        transport: (any ProofreadingHTTPTransport)? = nil,
        timeout: TimeInterval = 25,
        maximumInputCharacters: Int = 12_000
    ) {
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.endpoint = endpoint ?? CloudProofreadingProviderID.gemini.endpoint(forModel: model)
        self.credential = credential
        self.transport = transport ?? URLSessionProofreadingTransport(session: .shared)
        self.timeout = timeout
        self.maximumInputCharacters = maximumInputCharacters
    }

    public func proofread(_ text: String, language: String? = nil) async throws -> String {
        guard CloudProofreadingConfiguration.validatedModel(model) != nil,
              let endpoint,
              endpoint.scheme == "https", endpoint.host == "generativelanguage.googleapis.com",
              endpoint.path.hasSuffix(":generateContent") else {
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
        You are a conservative proofreader. Correct clear spelling, grammar, and punctuation errors, including multiple
        misspellings in malformed or unfinished sentences. Preserve the writer's meaning, wording, tone, formatting,
        and line breaks. Do not answer questions, add content, explain edits, or rewrite correct prose. Return a JSON
        object with one string field named corrected_text. If the text is already correct, return it unchanged.\(languageInstruction)
        """
        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": [["role": "user", "parts": [["text": text]]]],
            "generationConfig": [
                "responseMimeType": "application/json",
                "responseSchema": [
                    "type": "OBJECT",
                    "properties": ["corrected_text": ["type": "STRING"]],
                    "required": ["corrected_text"],
                    "propertyOrdering": ["corrected_text"]
                ],
                "thinkingConfig": ["thinkingLevel": "MINIMAL"]
            ]
        ]

        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        var responseData: Data?
        for attempt in 0..<2 {
            do {
                let (data, statusCode) = try await transport.data(for: request)
                if (200..<300).contains(statusCode) {
                    guard data.count <= 1_000_000 else { throw ProofreadingProviderError.invalidResponse }
                    responseData = data
                    break
                }
                if attempt == 0, (statusCode == 429 || statusCode >= 500) {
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
        guard let data = responseData,
              let envelope = try? JSONDecoder().decode(GeminiResponse.self, from: data),
              let content = envelope.candidates.first?.content.parts.compactMap({ $0.thought == true ? nil : $0.text }).last,
              let contentData = content.data(using: .utf8),
              let payload = try? JSONDecoder().decode(CorrectionPayload.self, from: contentData) else {
            throw ProofreadingProviderError.invalidResponse
        }

        let corrected = payload.correctedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !corrected.isEmpty else { throw ProofreadingProviderError.emptyCorrection }
        let proofread = Proofread(original: text, modelOutput: corrected)
        guard !proofread.rewritesTooMuch else { throw ProofreadingProviderError.rewriteRejected }
        return proofread.corrected
    }
}

private struct GeminiResponse: Decodable {
    struct Candidate: Decodable {
        struct Content: Decodable {
            struct Part: Decodable {
                let text: String?
                let thought: Bool?
            }
            let parts: [Part]
        }
        let content: Content
    }
    let candidates: [Candidate]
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

/// Login-Keychain storage for cloud proofreading credentials, isolated per provider.
public struct KeychainProofreadingCredentialStore: ProofreadingCredentialStore {
    private let service: String
    private let account: String

    public init(service: String = Bundle.main.bundleIdentifier ?? "com.mshl.ghostwriter", account: String = "gemini-api-key") {
        self.service = service + ".gemini-cloud-proofreading"
        self.account = account
    }

    public init(provider: CloudProofreadingProviderID, service: String = Bundle.main.bundleIdentifier ?? "com.mshl.ghostwriter") {
        self.service = service + provider.keychainServiceSuffix()
        self.account = provider.keychainAccount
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
            item[kSecAttrLabel] = "Ghostwriter Google Gemini proofreading API key"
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
