import Foundation

enum NotionError: LocalizedError {
    case invalidApiKey
    case databaseNotFound
    case accessDenied
    case invalidDatabaseId
    case schemaMismatch([NotionSchema.Issue])
    case apiError(Int, String)
    case networkError(Error)

    var errorDescription: String? {
        switch self {
        case .invalidApiKey:
            return "Notion API 키가 유효하지 않습니다.\n설정에서 키를 다시 확인해주세요. (ntn_ 으로 시작합니다)"
        case .databaseNotFound:
            // Notion returns 404 both for a wrong ID and for a database the
            // integration was never connected to. The second case is far more
            // common, so it is listed first.
            return """
                데이터베이스를 찾을 수 없습니다.

                • 노션에서 해당 DB 페이지 → 우측 상단 ··· → 연결 → 만든 통합을 추가했는지 확인해주세요. (가장 흔한 원인입니다)
                • DB URL이 올바른지 확인해주세요.
                """
        case .accessDenied:
            return "데이터베이스 접근 권한이 없습니다.\n노션에서 DB → ··· → 연결에서 통합을 추가해주세요."
        case .invalidDatabaseId:
            return "데이터베이스 ID 형식이 올바르지 않습니다.\n노션에서 DB 페이지를 열고 주소창의 URL 전체를 복사해 붙여넣어 주세요."
        case .schemaMismatch(let issues):
            return NotionSchema.message(for: issues)
        case .apiError(let code, let msg):
            return msg.isEmpty ? "Notion API 오류 (\(code))" : "Notion API 오류 (\(code)): \(msg)"
        case .networkError(let err):
            return "Notion 연결 실패: \(err.localizedDescription)"
        }
    }
}

actor NotionService {
    private let apiKey: String
    private let databaseId: String
    private let session: URLSession
    private let baseURL = URL(string: "https://api.notion.com/v1")!
    private let notionVersion = "2022-06-28"

    private(set) var pageId: String?
    private(set) var pageUrl: String?

    init(apiKey: String, databaseId: String) {
        self.apiKey = apiKey
        self.databaseId = databaseId
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        self.session = URLSession(configuration: config)
    }

    // MARK: - Validate Connection

    /// Checks the key, the connection, *and* that the database actually has the
    /// properties this app writes to — so schema problems surface while the user
    /// is still in Settings, not halfway through a transcription.
    static func validateConnection(apiKey: String, databaseId: String) async -> Result<Void, NotionError> {
        switch await fetchSchema(apiKey: apiKey, databaseId: databaseId) {
        case .failure(let error):
            return .failure(error)
        case .success(let schema):
            let issues = NotionSchema.diagnose(schema)
            return issues.isEmpty ? .success(()) : .failure(.schemaMismatch(issues))
        }
    }

    /// Reads the database definition. Shared by settings validation and by the
    /// 400 diagnosis below.
    private static func fetchSchema(apiKey: String, databaseId: String) async -> Result<NotionDatabaseSchema, NotionError> {
        guard let url = URL(string: "https://api.notion.com/v1/databases/\(databaseId)") else {
            return .failure(.invalidDatabaseId)
        }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("2022-06-28", forHTTPHeaderField: "Notion-Version")

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let apiMessage = (try? JSONDecoder().decode(NotionAPIErrorResponse.self, from: data))?.message ?? ""

            switch status {
            case 200:
                guard let schema = try? JSONDecoder().decode(NotionDatabaseSchema.self, from: data) else {
                    return .failure(.apiError(200, "데이터베이스 정보를 해석할 수 없습니다."))
                }
                return .success(schema)
            case 400: return .failure(.invalidDatabaseId)
            case 401: return .failure(.invalidApiKey)
            case 403: return .failure(.accessDenied)
            case 404: return .failure(.databaseNotFound)
            default:  return .failure(.apiError(status, apiMessage))
            }
        } catch {
            return .failure(.networkError(error))
        }
    }

    /// Turns Notion's generic 400 on a write into a named property problem.
    /// Costs one extra request, and only on the failure path.
    private static func diagnoseWriteFailure(
        apiKey: String,
        databaseId: String,
        apiMessage: String
    ) async -> NotionError {
        if case .success(let schema) = await fetchSchema(apiKey: apiKey, databaseId: databaseId) {
            let issues = NotionSchema.diagnose(schema)
            if !issues.isEmpty { return .schemaMismatch(issues) }
        }
        return .apiError(400, apiMessage)
    }

    // MARK: - Find by Video ID

    func findByUrl(_ youtubeUrl: String) async -> [String: String]? {
        guard let videoId = NotionBlockBuilder.extractVideoId(from: youtubeUrl) else { return nil }

        let url = baseURL.appendingPathComponent("databases/\(databaseId)/query")
        var req = makeRequest(url: url, method: "POST")
        let body = NotionDatabaseQueryRequest(
            filter: NotionFilter(property: "URL", url: NotionURLFilter(contains: videoId))
        )
        req.httpBody = try? JSONEncoder().encode(body)

        guard let (data, _) = try? await session.data(for: req),
              let response = try? JSONDecoder().decode(NotionQueryResponse.self, from: data),
              let first = response.results.first else { return nil }

        var title = "(제목 없음)"
        var status = "알 수 없음"
        if case .title(let items) = first.properties["이름"] {
            title = items.first?.plain_text ?? title
        }
        if case .select(let item) = first.properties["상태"] {
            status = item?.name ?? status
        }
        return ["title": title, "status": status, "url": first.url ?? ""]
    }

    // MARK: - Create Page

    func createPage(title: String, youtubeUrl: String, uploadDate: String?) async throws -> String {
        let url = baseURL.appendingPathComponent("pages")
        var req = makeRequest(url: url, method: "POST")

        let dateString = uploadDate ?? ISO8601DateFormatter().string(from: Date())
        let body = NotionCreatePageRequest(
            parent: NotionParent(database_id: databaseId),
            properties: NotionPageProperties(
                이름: NotionTitleProperty(title: [NotionRichTextItem(content: title)]),
                URL: NotionURLProperty(url: youtubeUrl),
                업로드_날짜: NotionDateProperty(date: NotionDateValue(start: dateString)),
                상태: NotionSelectProperty(select: NotionSelectValue(name: "대기"))
            )
        )
        req.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 400 {
            let apiMessage = (try? JSONDecoder().decode(NotionAPIErrorResponse.self, from: data))?.message ?? ""
            throw await Self.diagnoseWriteFailure(
                apiKey: apiKey, databaseId: databaseId, apiMessage: apiMessage
            )
        }
        try checkStatus(status, data: data)

        let page = try JSONDecoder().decode(NotionCreatePageResponse.self, from: data)
        pageId = page.id
        pageUrl = page.url
        return page.id
    }

    // MARK: - Update Status

    func updateStatus(_ status: String) async throws {
        guard let id = pageId else { return }
        let url = baseURL.appendingPathComponent("pages/\(id)")
        var req = makeRequest(url: url, method: "PATCH")
        let body = NotionUpdateStatusBody(
            properties: .init(상태: NotionSelectProperty(select: NotionSelectValue(name: status)))
        )
        req.httpBody = try JSONEncoder().encode(body)
        let (respData, resp) = try await session.data(for: req)
        try checkStatus((resp as? HTTPURLResponse)?.statusCode ?? 0, data: respData)
    }

    // MARK: - Set Result

    func setResult(_ text: String) async throws {
        guard let id = pageId else { return }
        let url = baseURL.appendingPathComponent("pages/\(id)")
        var req = makeRequest(url: url, method: "PATCH")
        let truncated = String(text.prefix(2000))
        let body = NotionUpdateResultBody(
            properties: .init(결과: NotionRichTextProperty(rich_text: [NotionRichTextItem(content: truncated)]))
        )
        req.httpBody = try JSONEncoder().encode(body)
        let (respData, resp) = try await session.data(for: req)
        try checkStatus((resp as? HTTPURLResponse)?.statusCode ?? 0, data: respData)
    }

    // MARK: - Complete

    func complete(durationSeconds: Int, elapsedSeconds: Int) async throws {
        guard let id = pageId else { return }
        let url = baseURL.appendingPathComponent("pages/\(id)")
        var req = makeRequest(url: url, method: "PATCH")
        let summary = "영상: \(NotionBlockBuilder.formatTime(durationSeconds)) / 처리시간: \(NotionBlockBuilder.formatTime(elapsedSeconds))"
        let body = NotionUpdateCompleteBody(
            properties: .init(
                상태: NotionSelectProperty(select: NotionSelectValue(name: "완료")),
                결과: NotionRichTextProperty(rich_text: [NotionRichTextItem(content: summary)])
            )
        )
        req.httpBody = try JSONEncoder().encode(body)
        let (respData, resp) = try await session.data(for: req)
        try checkStatus((resp as? HTTPURLResponse)?.statusCode ?? 0, data: respData)
    }

    // MARK: - Fail

    func fail(_ errorMessage: String) async throws {
        guard let id = pageId else { return }
        let url = baseURL.appendingPathComponent("pages/\(id)")
        var req = makeRequest(url: url, method: "PATCH")
        let body = NotionUpdateCompleteBody(
            properties: .init(
                상태: NotionSelectProperty(select: NotionSelectValue(name: "실패")),
                결과: NotionRichTextProperty(rich_text: [NotionRichTextItem(content: String(errorMessage.prefix(2000)))])
            )
        )
        req.httpBody = try JSONEncoder().encode(body)
        let (respData, resp) = try await session.data(for: req)
        try checkStatus((resp as? HTTPURLResponse)?.statusCode ?? 0, data: respData)
    }

    // MARK: - Add Content Blocks

    func addContentBlocks(youtubeUrl: String, transcript: String) async throws {
        guard let id = pageId else { return }
        let blocks = NotionBlockBuilder.contentBlocks(youtubeUrl: youtubeUrl, transcript: transcript)
        let url = baseURL.appendingPathComponent("blocks/\(id)/children")

        // Notion API limit: 100 blocks per request
        for batchStart in stride(from: 0, to: blocks.count, by: 100) {
            let batch = Array(blocks[batchStart..<min(batchStart + 100, blocks.count)])
            var req = makeRequest(url: url, method: "PATCH")
            req.httpBody = try JSONEncoder().encode(NotionAppendBlocksRequest(children: batch))
            let (respData, resp) = try await session.data(for: req)
            try checkStatus((resp as? HTTPURLResponse)?.statusCode ?? 0, data: respData)
        }
    }

    // MARK: - Helpers

    private func makeRequest(url: URL, method: String) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue(notionVersion, forHTTPHeaderField: "Notion-Version")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return req
    }

    /// Notion puts the useful part of a failure in the response body, so the body
    /// is carried through instead of reporting a bare status code.
    private func checkStatus(_ status: Int, data: Data) throws {
        switch status {
        case 200, 201, 204: return
        case 401: throw NotionError.invalidApiKey
        case 403: throw NotionError.accessDenied
        case 404: throw NotionError.databaseNotFound
        default:
            let message = (try? JSONDecoder().decode(NotionAPIErrorResponse.self, from: data))?.message ?? ""
            throw NotionError.apiError(status, message)
        }
    }
}
