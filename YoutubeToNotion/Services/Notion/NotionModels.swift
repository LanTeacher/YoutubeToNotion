import Foundation

// MARK: - Request Bodies

struct NotionDatabaseQueryRequest: Encodable {
    let filter: NotionFilter?
}

struct NotionFilter: Encodable {
    let property: String
    let url: NotionURLFilter
}

struct NotionURLFilter: Encodable {
    let contains: String
}

struct NotionCreatePageRequest: Encodable {
    let parent: NotionParent
    let properties: NotionPageProperties
}

struct NotionParent: Encodable {
    let database_id: String
}

struct NotionPageProperties: Encodable {
    let 이름: NotionTitleProperty
    let URL: NotionURLProperty
    let 업로드_날짜: NotionDateProperty
    let 상태: NotionSelectProperty

    enum CodingKeys: String, CodingKey {
        case 이름, URL
        case 업로드_날짜 = "업로드 날짜"
        case 상태
    }
}

struct NotionTitleProperty: Encodable {
    let title: [NotionRichTextItem]
}

struct NotionURLProperty: Encodable {
    let url: String
}

struct NotionDateProperty: Encodable {
    let date: NotionDateValue
}

struct NotionDateValue: Encodable {
    let start: String
}

struct NotionSelectProperty: Encodable {
    let select: NotionSelectValue
}

struct NotionSelectValue: Encodable {
    let name: String
}

struct NotionRichTextProperty: Encodable {
    let rich_text: [NotionRichTextItem]
}

struct NotionRichTextItem: Encodable {
    let type: String
    let text: NotionTextContent
    let annotations: NotionAnnotations?

    init(content: String, bold: Bool = false) {
        self.type = "text"
        self.text = NotionTextContent(content: content)
        self.annotations = bold ? NotionAnnotations(bold: true) : nil
    }
}

struct NotionAnnotations: Encodable {
    let bold: Bool
}

struct NotionTextContent: Encodable {
    let content: String
}

// MARK: - Update Properties (partial)

struct NotionUpdateStatusBody: Encodable {
    let properties: StatusProperty

    struct StatusProperty: Encodable {
        let 상태: NotionSelectProperty
    }
}

struct NotionUpdateResultBody: Encodable {
    let properties: ResultProperties

    struct ResultProperties: Encodable {
        let 결과: NotionRichTextProperty
    }
}

struct NotionUpdateCompleteBody: Encodable {
    let properties: CompleteProperties

    struct CompleteProperties: Encodable {
        let 상태: NotionSelectProperty
        let 결과: NotionRichTextProperty
    }
}

// MARK: - Database Schema (validation)

struct NotionDatabaseSchema: Decodable {
    let properties: [String: SchemaProperty]

    struct SchemaProperty: Decodable {
        let type: String
    }
}

struct NotionAPIErrorResponse: Decodable {
    let code: String?
    let message: String?
}

// MARK: - Response

struct NotionQueryResponse: Decodable {
    let results: [NotionPage]
}

struct NotionPage: Decodable {
    let id: String
    let url: String?
    let properties: [String: NotionPropertyValue]
}

enum NotionPropertyValue: Decodable {
    case title([NotionTitleItem])
    case select(NotionSelectItem?)
    case url(String?)
    case unknown

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type_ = try container.decode(String.self, forKey: .type)
        switch type_ {
        case "title":
            let items = try container.decodeIfPresent([NotionTitleItem].self, forKey: .title) ?? []
            self = .title(items)
        case "select":
            let item = try container.decodeIfPresent(NotionSelectItem.self, forKey: .select)
            self = .select(item)
        case "url":
            let value = try container.decodeIfPresent(String.self, forKey: .url)
            self = .url(value)
        default:
            self = .unknown
        }
    }

    enum CodingKeys: String, CodingKey {
        case type, title, select, url
    }
}

struct NotionTitleItem: Decodable {
    let plain_text: String
}

struct NotionSelectItem: Decodable {
    let name: String
}

struct NotionCreatePageResponse: Decodable {
    let id: String
    let url: String?
}

// MARK: - Blocks

struct NotionAppendBlocksRequest: Encodable {
    let children: [NotionBlock]
}

struct NotionBlock: Encodable {
    let object: String = "block"
    let type: String
    let embed: EmbedValue?
    let divider: EmptyObject?
    let paragraph: ParagraphValue?

    struct EmbedValue: Encodable { let url: String }
    struct EmptyObject: Encodable {}
    struct ParagraphValue: Encodable { let rich_text: [NotionRichTextItem] }

    static func embed(url: String) -> NotionBlock {
        NotionBlock(type: "embed", embed: EmbedValue(url: url), divider: nil, paragraph: nil)
    }

    static func divider() -> NotionBlock {
        NotionBlock(type: "divider", embed: nil, divider: EmptyObject(), paragraph: nil)
    }

    static func paragraph(text: String) -> NotionBlock {
        NotionBlock(type: "paragraph", embed: nil, divider: nil,
                    paragraph: ParagraphValue(rich_text: [NotionRichTextItem(content: text)]))
    }

    static func paragraph(richText: [NotionRichTextItem]) -> NotionBlock {
        NotionBlock(type: "paragraph", embed: nil, divider: nil,
                    paragraph: ParagraphValue(rich_text: richText))
    }
}
