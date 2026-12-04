import Foundation

public final class CloudAPISummarizer: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func summarize(
        currentTopics: [NoteTopic], newLines: [TranscriptInputLine], speakerNames: [String: String],
        outputLanguage: ResolvedLanguage, settings: AppSettings, apiKey: String
    ) async throws -> SummaryPatch {
        let prompt = try CodexSummarizer.buildPrompt(
            currentTopics: currentTopics, newLines: newLines, speakerNames: speakerNames, outputLanguage: outputLanguage
        )
        let request: URLRequest
        switch settings.summaryProvider {
        case .geminiAPI:
            request = try Self.makeGeminiRequest(prompt: prompt, apiKey: apiKey, model: settings.geminiModel)
        case .openAIAPI:
            request = try Self.makeOpenAIRequest(
                prompt: prompt, apiKey: apiKey, model: settings.openAIModel, baseURL: settings.openAIBaseURL
            )
        case .codexCLI:
            throw AppuntiError.summarizationFailed("Select a cloud API provider.")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse).map { "HTTP \($0.statusCode)" } ?? "Invalid HTTP response"
            throw AppuntiError.summarizationFailed("\(settings.summaryProvider.displayName): \(status)")
        }
        do {
            switch settings.summaryProvider {
            case .geminiAPI: return try Self.parseGeminiResponse(data)
            case .openAIAPI: return try Self.parseOpenAIResponse(data)
            case .codexCLI: throw AppuntiError.summarizationFailed("Select a cloud API provider.")
            }
        } catch {
            throw AppuntiError.summarizationFailed("\(settings.summaryProvider.displayName): \(error.localizedDescription)")
        }
    }

    public static func makeGeminiRequest(
        prompt: String, apiKey: String, model: String = "gemini-3.5-flash-lite"
    ) throws -> URLRequest {
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty, model.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }),
              let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else {
            throw AppuntiError.summarizationFailed("Invalid Gemini model name.")
        }
        let schema = try JSONSerialization.jsonObject(with: CodexSummarizer.schemaJSONData())
        return try request(url: url, header: "x-goog-api-key", credential: apiKey, body: [
            "contents": [["parts": [["text": prompt]]]],
            "generationConfig": ["responseMimeType": "application/json", "responseSchema": geminiSchema(schema)]
        ])
    }

    public static func makeOpenAIRequest(
        prompt: String, apiKey: String, model: String = "gpt-6-luna", baseURL: String = "https://api.openai.com/v1"
    ) throws -> URLRequest {
        let url = try openAIEndpoint(baseURL)
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw AppuntiError.summarizationFailed("Enter an OpenAI model name.") }
        let schema = try JSONSerialization.jsonObject(with: CodexSummarizer.schemaJSONData())
        return try request(url: url, header: "Authorization", credential: "Bearer \(apiKey)", body: [
            "model": model,
            "messages": [["role": "user", "content": prompt]],
            "response_format": [
                "type": "json_schema",
                "json_schema": ["name": "summary_patch", "strict": true, "schema": schema]
            ]
        ])
    }

    static func openAIEndpoint(_ baseURL: String) throws -> URL {
        guard let url = URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil,
              url.query == nil, url.fragment == nil, url.user == nil, url.password == nil else {
            throw AppuntiError.summarizationFailed("Invalid OpenAI API base URL.")
        }
        return url.appendingPathComponent("chat").appendingPathComponent("completions")
    }

    public static func parseGeminiResponse(_ data: Data) throws -> SummaryPatch {
        struct Response: Decodable {
            struct Candidate: Decodable {
                struct Content: Decodable {
                    struct Part: Decodable {
                        let text: String?
                        let thought: Bool?
                    }
                    let parts: [Part]?
                }
                let content: Content?
            }
            let candidates: [Candidate]?
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        let text = response.candidates?.first?.content?.parts?
            .filter { $0.thought != true }.compactMap(\.text).joined()
        return try parseContent(text)
    }

    public static func parseOpenAIResponse(_ data: Data) throws -> SummaryPatch {
        struct Response: Decodable {
            struct Choice: Decodable {
                struct Message: Decodable {
                    let content: String?
                }
                let message: Message
            }
            let choices: [Choice]
        }
        let response = try JSONDecoder().decode(Response.self, from: data)
        return try parseContent(response.choices.first?.message.content)
    }

    private static func geminiSchema(_ value: Any) -> Any {
        guard var node = value as? [String: Any] else { return value }
        // Gemini's responseSchema uses its OpenAPI subset and uppercase Type enum.
        node.removeValue(forKey: "additionalProperties")
        if let type = node["type"] as? String { node["type"] = type.uppercased() }
        if let properties = node["properties"] as? [String: Any] {
            node["properties"] = properties.mapValues(geminiSchema)
        }
        if let items = node["items"] { node["items"] = geminiSchema(items) }
        return node
    }

    private static func parseContent(_ text: String?) throws -> SummaryPatch {
        guard let text, !text.isEmpty else {
            throw AppuntiError.summarizationFailed("The provider returned no summary.")
        }
        return try CodexSummarizer.parsePatch(from: Data(text.utf8))
    }

    private static func request(url: URL, header: String, credential: String, body: [String: Any]) throws -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(credential, forHTTPHeaderField: header)
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }
}
