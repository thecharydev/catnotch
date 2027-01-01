import Foundation

/// A group of preferences in the Settings window, one entry in its sidebar.
public enum SettingsSection: String, CaseIterable, Identifiable, Sendable {
    case general, displays, appearance, companion, pages, calendar, usage, updates

    public var id: Self { self }

    public var title: String {
        switch self {
        case .general: "General"
        case .displays: "Displays & Notch"
        case .appearance: "Appearance"
        case .companion: "Companion"
        case .pages: "Pages & Features"
        case .calendar: "Calendar & Reminders"
        case .usage: "AI & Agents"
        case .updates: "Updates & About"
        }
    }
}

/// One row in Settings that search can find, and where it is.
public struct SettingsItem: Identifiable, Equatable, Sendable {
    /// The row's scroll anchor; nil for a whole section.
    public let anchor: String?
    public let section: SettingsSection
    public let group: String
    public let title: String
    public let keywords: String

    public var id: String { "\(section.rawValue)/\(anchor ?? "")" }
    /// Where the row is, as System Settings puts it: "General → Startup".
    public var path: String { group.isEmpty ? section.title : "\(section.title) → \(group)" }

    public init(section: SettingsSection, group: String = "", title: String, keywords: String = "", anchor: String? = nil) {
        self.section = section
        self.group = group
        self.title = title
        self.keywords = keywords
        self.anchor = anchor
    }

    /// The scroll anchor of a row, the same for the row and its entry here.
    public static func anchor(_ group: String, _ row: String) -> String { "\(group)/\(row)" }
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
