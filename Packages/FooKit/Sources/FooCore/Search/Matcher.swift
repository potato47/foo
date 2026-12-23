import Foundation

/// Decides how well a query fits a name.
public nonisolated enum Matcher {
    /// Nil when the name does not match. Higher is better.
    public static func score(_ query: [Character], in text: SearchText) -> Double? {
        let best = text.forms.compactMap { score(query, in: $0) }.max()
        if let best { return best }
        // Letters in order, for "chrm". Pinyin has so many of the same letters
        // that nearly anything would match, and so would short queries.
        return query.count >= 3 && text.forms.contains { !$0.isPinyin && matchesInOrder(query, in: $0) } ? 20 : nil
    }

    private static func score(_ query: [Character], in form: SearchText.Form) -> Double? {
        let name = form.characters
        guard !query.isEmpty, query.count <= name.count else { return nil }
        if name.starts(with: query) { return name.count == query.count ? 100 : 90 }

        var isContained = false
        for offset in 0 ... name.count - query.count where name[offset...].starts(with: query) {
            if form.starts[offset] { return 80 }
            isContained = true
        }
        if matchesWords(query[...], in: form, at: 0, isContinuing: false, onlyInitials: true) {
            // "wx" means 微信 rather than a longer name with other words before.
            return name[0] == query[0] && form.starts.count(where: \.self) == query.count ? 75 : 70
        }
        if isContained { return 60 }
        if matchesWords(query[...], in: form, at: 0, isContinuing: false, onlyInitials: false) { return 50 }
        return nil
    }

    /// Whether the query consists of the beginnings of words: "vsc" and
    /// "vscode" for Visual Studio Code.
    private static func matchesWords(
        _ query: ArraySlice<Character>, in form: SearchText.Form, at index: Int, isContinuing: Bool, onlyInitials: Bool,
    ) -> Bool {
        guard let first = query.first else { return true }
        for position in index ..< max(index, form.characters.count) where form.characters[position] == first {
            let continues = isContinuing && !onlyInitials && position == index
            guard form.starts[position] || continues else { continue }
            if matchesWords(
                query.dropFirst(), in: form, at: position + 1, isContinuing: true, onlyInitials: onlyInitials,
            ) { return true }
        }
        return false
    }

    private static func matchesInOrder(_ query: [Character], in form: SearchText.Form) -> Bool {
        for start in form.characters.indices where form.starts[start] && form.characters[start] == query[0] {
            var rest = query.dropFirst()
            // The letters have to be close together.
            for character in form.characters[(start + 1)...].prefix(query.count * 2) where character == rest.first {
                rest = rest.dropFirst()
            }
            if rest.isEmpty { return true }
        }
        return false
    }
}
