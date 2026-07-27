import Foundation

/// The database schema this app writes to, and the diagnosis of a user's database
/// against it.
///
/// Notion answers a malformed write with a generic 400, so without this check the
/// user only ever sees "Notion API 오류 (400)". Comparing the live schema against
/// `required` lets the app name the exact property that is missing, renamed, or of
/// the wrong type.
enum NotionSchema {

    /// Property name → Notion property type, as used by `NotionPageProperties`.
    static let required: [(name: String, type: String)] = [
        ("이름", "title"),
        ("URL", "url"),
        ("업로드 날짜", "date"),
        ("상태", "select"),
        ("결과", "rich_text"),
    ]

    /// Korean labels matching what Notion's own UI shows, so the message the user
    /// reads uses the same words as the menu they need to click.
    static func label(for type: String) -> String {
        switch type {
        case "title":            return "제목(Title)"
        case "rich_text":        return "텍스트(Text)"
        case "url":              return "URL"
        case "date":             return "날짜(Date)"
        case "select":           return "선택(Select)"
        case "status":           return "상태(Status)"
        case "multi_select":     return "다중 선택(Multi-select)"
        case "number":           return "숫자(Number)"
        case "checkbox":         return "체크박스(Checkbox)"
        case "people":           return "사람(Person)"
        case "files":            return "파일(Files & media)"
        case "email":            return "이메일(Email)"
        case "phone_number":     return "전화번호(Phone)"
        case "formula":          return "수식(Formula)"
        case "relation":         return "관계형(Relation)"
        case "rollup":           return "롤업(Rollup)"
        case "created_time":     return "생성 일시(Created time)"
        case "last_edited_time": return "최종 편집 일시(Last edited time)"
        default:                 return type
        }
    }

    // MARK: - Diagnosis

    struct Issue: Sendable {
        let property: String
        let expectedType: String
        let problem: Problem

        enum Problem: Sendable {
            /// No property with this name exists, and no obvious rename candidate.
            case missing
            /// A property with this name exists but holds a different Notion type.
            case wrongType(String)
            /// No property with this name, but exactly one property of the right
            /// type exists — almost always the same column under another name
            /// (e.g. an English workspace names the title property "Name").
            case renamedTo(String)
        }
    }

    /// Returns one issue per required property that the database cannot satisfy.
    /// An empty array means the database is usable.
    static func diagnose(_ schema: NotionDatabaseSchema) -> [Issue] {
        let requiredNames = Set(required.map { $0.name })

        return required.compactMap { spec in
            if let found = schema.properties[spec.name] {
                guard found.type != spec.type else { return nil }
                return Issue(property: spec.name, expectedType: spec.type,
                             problem: .wrongType(found.type))
            }

            // Same type under a different name — suggest a rename, but only when
            // there is exactly one candidate, otherwise the guess is noise.
            let candidates = schema.properties
                .filter { $0.value.type == spec.type && !requiredNames.contains($0.key) }
                .map(\.key)
            if candidates.count == 1 {
                return Issue(property: spec.name, expectedType: spec.type,
                             problem: .renamedTo(candidates[0]))
            }
            return Issue(property: spec.name, expectedType: spec.type, problem: .missing)
        }
    }

    // MARK: - Message

    static func message(for issues: [Issue]) -> String {
        var lines = ["노션 데이터베이스 속성이 맞지 않습니다.", ""]

        for issue in issues {
            let expected = label(for: issue.expectedType)
            switch issue.problem {
            case .missing:
                lines.append("• '\(issue.property)' 속성이 없습니다 → \(expected) 속성으로 추가")

            case .wrongType(let actual):
                // Notion's own templates default 상태 to the Status type, which the
                // API cannot write new options into. This is the single most common
                // mismatch, so it gets its own sentence.
                if actual == "status", issue.expectedType == "select" {
                    lines.append("• '\(issue.property)' 속성이 \(label(for: actual)) 타입입니다 → \(expected) 타입으로 변경 (Status 타입은 API로 값을 쓸 수 없습니다)")
                } else {
                    lines.append("• '\(issue.property)' 속성이 \(label(for: actual)) 타입입니다 → \(expected) 타입으로 변경")
                }

            case .renamedTo(let actual):
                lines.append("• '\(issue.property)' 속성이 없습니다 → '\(actual)'(\(expected)) 속성의 이름을 '\(issue.property)'\(ro(after: issue.property)) 변경")
            }
        }

        lines.append("")
        lines.append("속성 이름은 띄어쓰기까지 정확히 일치해야 합니다.")
        return lines.joined(separator: "\n")
    }

    /// Picks 로 / 으로 for the word it follows: a syllable with no final consonant,
    /// or one ending in ㄹ, takes 로 — everything else takes 으로.
    /// (이름으로, 상태로, URL로)
    private static func ro(after word: String) -> String {
        guard let last = word.unicodeScalars.last else { return "로" }
        guard (0xAC00...0xD7A3).contains(last.value) else { return "로" }
        let final = (last.value - 0xAC00) % 28
        return (final == 0 || final == 8) ? "로" : "으로"
    }
}
