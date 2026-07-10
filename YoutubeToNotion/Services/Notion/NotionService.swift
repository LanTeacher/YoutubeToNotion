import Foundation

enum NotionError: LocalizedError {
    case invalidApiKey
    case databaseNotFound
    case accessDenied
    case invalidSchema
    case apiError(Int, String)
    case networkError(Error)

    var errorDescription: String? {
        switch self {
        case .invalidApiKey:
            return "Notion API Key가 유효하지 않습니다.\n설정에서 키를 확인해주세요."
        case .databaseNotFound:
            return "데이터베이스를 찾을 수 없습니다.\n1. DB URL이 올바른지 확인\n2. 노션에서 DB → ··· → 연결 → 통합 추가 확인"
        case .accessDenied:
            return "데이터베이스 접근 권한이 없습니다.\n노션에서 DB → ··· → 연결에서 통합을 추가해주세요."
        case .invalidSchema:
            return "노션 DB 속성이 올바르지 않습니다.\n필요한 속성: 이름(제목), URL(URL), 업로드 날짜(날짜), 상태(선택), 결과(텍스트)"
        case .apiError(let code, let msg):
            return "Notion API 오류 (\(code)): \(msg)"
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

    static func validateConnection(apiKey: String, databaseId: String) async -> Result<Void, NotionError> {
        let url = URL(string: "https://api.notion.com/v1/databases/\(databaseId)")!
        var req = URLRequest(url: url)
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("2022-06-28", forHTTPHeaderField: "Notion-Version")
        do {
            let (_, response) = try await URLSession.shared.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch status {
            case 200: return .success(())
            case 401: return .failure(.invalidApiKey)
            case 404: return .failure(.databaseNotFound)
            case 403: return .failure(.accessDenied)
            default:  return .failure(.apiError(status, ""))
            }
        } catch {
            return .failure(.networkError(error))
        }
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
        if status == 400 { throw NotionError.invalidSchema }
        try checkStatus(status)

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
        let (_, resp) = try await session.data(for: req)
        try checkStatus((resp as? HTTPURLResponse)?.statusCode ?? 0)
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
        let (_, resp) = try await session.data(for: req)
        try checkStatus((resp as? HTTPURLResponse)?.statusCode ?? 0)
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
        let (_, resp) = try await session.data(for: req)
        try checkStatus((resp as? HTTPURLResponse)?.statusCode ?? 0)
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
        let (_, resp) = try await session.data(for: req)
        try checkStatus((resp as? HTTPURLResponse)?.statusCode ?? 0)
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
            let (_, resp) = try await session.data(for: req)
            try checkStatus((resp as? HTTPURLResponse)?.statusCode ?? 0)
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

    private func checkStatus(_ status: Int) throws {
        switch status {
        case 200, 201, 204: return
        case 401: throw NotionError.invalidApiKey
        case 403: throw NotionError.accessDenied
        case 404: throw NotionError.databaseNotFound
        default: throw NotionError.apiError(status, "")
        }
    }
}
