import Foundation

/// One row in Settings that search can find, and where it is.
public struct SettingsItem: Identifiable, Equatable, Sendable {
    /// The row's scroll anchor; nil for a whole page.
    public let anchor: String?
    public let page: String
    public let group: String
    public let title: String
    public let keywords: String

    public var id: String { "\(page)/\(anchor ?? "")" }
    /// Where the row is, as System Settings puts it: "General → Startup".
    public var path: String { group.isEmpty ? page : "\(page) → \(group)" }

    public init(page: String, group: String = "", title: String, keywords: String = "", anchor: String? = nil) {
        self.page = page
        self.group = group
        self.title = title
        self.keywords = keywords
        self.anchor = anchor
    }
}

public enum SettingsSearch {
    /// The items every word of `query` is found in, ignoring case and accents. Titles that start with the query come
    /// first, then titles that hold it, then the rest (found by place or keyword), each in the order given.
    public static func results(_ query: String, in items: [SettingsItem]) -> [SettingsItem] {
        func fold(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let words = fold(query).split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return [] }
        let phrase = words.joined(separator: " ")
        var ranked: [[SettingsItem]] = [[], [], []]
        for item in items {
            let title = fold(item.title)
            let all = fold("\(item.title) \(item.path) \(item.keywords)")
            guard words.allSatisfy({ all.contains($0) }) else { continue }
            ranked[title.hasPrefix(phrase) ? 0 : words.allSatisfy { title.contains($0) } ? 1 : 2].append(item)
        }
        return ranked.flatMap { $0 }
    }
}
