internal import Foundation

/// A `feed.list` result. One item that doesn't decode is skipped, not the whole list.
struct WireFeedList: Decodable {
    let items: [Lossy<WireFeedItem>]
}

/// An array element that decodes to `nil` instead of failing the array.
struct Lossy<Wrapped: Decodable>: Decodable {
    let value: Wrapped?

    init(from decoder: any Decoder) throws {
        value = try? Wrapped(from: decoder)
    }
}

/// One Feed item. Only the fields Radar reads; all optional so new kinds still decode.
struct WireFeedItem: Decodable {
    let kind: String?
    /// `pending`, `resolved`, `expired` or `telemetry`.
    let status: String?
    let workstreamID: String?
    let cwd: String?
    let requestID: String?
    let toolName: String?
    let toolInput: String?
    /// An `exitPlan` item's tool input, as JSON text.
    let plan: String?
    let questionPrompt: String?
    let questionMultiSelect: WireFlag?
    let questionOptions: [WireOption]?
    let questions: [WireQuestion]?
    /// ISO 8601, when Feed received the item.
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case kind, status, cwd, questions, plan
        case createdAt = "created_at"
        case workstreamID = "workstream_id"
        case requestID = "request_id"
        case toolName = "tool_name"
        case toolInput = "tool_input"
        case questionPrompt = "question_prompt"
        case questionMultiSelect = "question_multi_select"
        case questionOptions = "question_options"
    }
}

struct WireQuestion: Decodable {
    let id: String?
    let prompt: String?
    let multiSelect: WireFlag?
    let options: [WireOption]?

    enum CodingKeys: String, CodingKey {
        case id, prompt, options
        case multiSelect = "multi_select"
    }
}

struct WireOption: Decodable {
    let id: String?
    let label: String?
}

/// A JSON boolean; anything else reads as false.
struct WireFlag: Decodable {
    let isSet: Bool

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        isSet = (try? container.decode(Bool.self)) ?? false
    }
}

/// A value in the tool input object. Only strings matter to Radar; anything else is `.other`.
enum WireInputValue: Decodable {
    case text(String)
    case other

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self) {
            self = .text(text)
        } else {
            self = .other
        }
    }
}
