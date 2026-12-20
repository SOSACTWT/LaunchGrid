import Foundation

/// Built on the scanning queue so typing never waits on ICU transliteration.
public struct AppSearchTerms: Equatable, Sendable {
    private let names: Set<String>
    private let aliases: Set<String>

    public init(_ titles: [String]) {
        var names = Set<String>()
        var aliases = Set<String>()
        for title in Set(titles) {
            let folded = Self.fold(title)
            guard !folded.isEmpty else { continue }
            names.insert(folded)
            names.insert(Self.compact(folded))

            guard title.unicodeScalars.contains(where: { (0x3400...0x9fff).contains($0.value) }) else { continue }
            // ICU transliterates 乐 on its own as "le", even in 音乐.
            let source = title.replacingOccurrences(of: "音乐", with: "音 yue ")
            guard let latin = source.applyingTransform(.mandarinToLatin, reverse: false) else { continue }
            let words = Self.fold(latin).split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            aliases.insert(words.joined())
            aliases.insert(String(words.compactMap(\.first)))

            // Keep an English prefix in mixed names, e.g. QQ音乐 → qqyy.
            if let first = words.first, folded.hasPrefix(first) {
                aliases.insert(String(first) + String(words.dropFirst().compactMap(\.first)))
            }
        }
        self.names = names
        self.aliases = aliases
    }

    /// Smaller ranks sort first. Equal ranks keep the launcher's initial order.
    public func rank(for text: String) -> Int? {
        let query = Self.compact(Self.fold(text))
        if query.isEmpty || names.contains(query) { return 0 }
        if names.contains(where: { $0.hasPrefix(query) }) { return 1 }
        if names.contains(where: { $0.contains(query) }) { return 2 }
        if aliases.contains(query) { return 3 }
        if aliases.contains(where: { $0.hasPrefix(query) }) { return 4 }
        if aliases.contains(where: { $0.contains(query) }) { return 5 }
        return nil
    }

    private static func fold(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private static func compact(_ value: String) -> String {
        let stripped = value.filter { $0.isLetter || $0.isNumber }
        return stripped.isEmpty ? value : stripped
    }
}
