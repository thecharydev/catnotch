import Foundation

/// Headphones that just connected, from the audio output list.
public enum Headphones {
    /// Outputs that are worn: Bluetooth headsets name themselves this way.
    public static func isWorn(_ label: String) -> Bool { label.contains(/(?i)headphone|headset|airpods|buds|earphone|earbud|hands-free|wh-|wf-/) }

    /// "Headphones (WH-1000XM4)" is "WH-1000XM4": the model, not the role.
    public static func name(of label: String) -> String {
        guard let inner = label.firstMatch(of: /\(([^)]+)\)/)?.1 else { return label }
        let model = inner.replacing(/(?i)\s*Hands-Free.*$/, with: "").trimmingCharacters(in: .whitespaces)
        return model.isEmpty ? label : model
    }

    /// The worn output in `now` that was not in `before` (id to name). One Bluetooth headset can list as two outputs at once;
    /// the caller shows one moment for the first.
    public static func arrival(before: [String: String], now: [String: String]) -> String? {
        now.filter { before[$0.key] == nil && isWorn($0.value) }.values.sorted().first.map(name(of:))
    }
}

/// The apps used most, by Spotlight's launch count.
public enum TopApps {
    /// Paths by launch count, highest first. Never-launched apps and `excluding` (this app) are left out; ties go by path.
    public static func rank(_ counts: [String: Int], excluding: String?, limit: Int) -> [String] {
        counts.filter { $0.value > 0 && $0.key != excluding }
            .sorted { ($0.value, $1.key) > ($1.value, $0.key) }
            .prefix(limit).map(\.key)
    }

    /// `mdls -raw -nullMarker 0` prints one NUL separated value per path, in the order asked. Unreadable is 0.
    public static func counts(paths: [String], mdls output: String) -> [String: Int] {
        let values = output.split(separator: "\0", omittingEmptySubsequences: false)
        return Dictionary(paths.enumerated().map { ($1, values.indices.contains($0) ? Int(values[$0]) ?? 0 : 0) }, uniquingKeysWith: max) // a path listed twice (a symlinked folder) must not trap
    }
}
