import Foundation

/// A name in the forms people type: as written, and as pinyin.
public nonisolated struct SearchText: Equatable, Sendable {
    /// Letters and digits only, with the positions where a word begins.
    struct Form: Equatable {
        var characters: [Character] = []
        var starts: [Bool] = []
        var isPinyin = false

        mutating func append(_ text: some StringProtocol, startsWord: Bool) {
            var isStart = startsWord
            for character in SearchText.fold(text) where character.isLetter || character.isNumber {
                characters.append(character)
                starts.append(isStart)
                isStart = false
            }
        }
    }

    let forms: [Form]

    public init(_ name: String) {
        let written = Self.written(name)
        guard name.contains(where: Pinyin.isHan) else {
            forms = [written]
            return
        }
        // The system is sometimes wrong about a single character, so its usual
        // reading works as well.
        let byWord = Self.pinyin(Pinyin.parts(of: name))
        let byCharacter = Self.pinyin(Pinyin.parts(of: name, readsWords: false))
        forms = [written, byWord] + (byCharacter == byWord ? [] : [byCharacter])
    }

    /// Ignores case, accents and the width of characters.
    static func fold(_ text: some StringProtocol) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// The characters of a query. Spaces make no difference.
    public static func query(_ text: String) -> [Character] {
        fold(text).filter { $0.isLetter || $0.isNumber }
    }

    private static func written(_ name: String) -> Form {
        var form = Form()
        var previous: Character?
        for character in name {
            form.append(String(character), startsWord: startsWord(character, after: previous))
            previous = character
        }
        return form
    }

    /// Words begin after a space, at a capital letter as in "TextEdit", at a
    /// number and at every Chinese character.
    private static func startsWord(_ character: Character, after previous: Character?) -> Bool {
        guard let previous, previous.isLetter || previous.isNumber else { return true }
        if Pinyin.isHan(character) || Pinyin.isHan(previous) { return true }
        if character.isNumber != previous.isNumber { return true }
        return character.isUppercase && !previous.isUppercase
    }

    private static func pinyin(_ parts: [Pinyin.Part]) -> Form {
        var form = Form(isPinyin: true)
        for part in parts {
            switch part {
            case let .syllables(syllables): syllables.forEach { form.append($0, startsWord: true) }
            case let .other(text):
                let other = written(text)
                form.characters += other.characters
                form.starts += other.starts
            }
        }
        return form
    }
}

nonisolated enum Pinyin {
    enum Part: Equatable {
        case syllables([String])
        case other(String)
    }

    static func isHan(_ character: Character) -> Bool {
        character.unicodeScalars.first?.properties.isIdeographic == true
    }

    /// Splits a text into words. The system knows the reading of a word, which
    /// can differ from the usual reading of its characters: 音乐 is yinyue.
    static func parts(of text: String, readsWords: Bool = true) -> [Part] {
        let source = text as NSString
        guard let tokenizer = CFStringTokenizerCreate(
            nil, source, CFRange(location: 0, length: source.length), kCFStringTokenizerUnitWordBoundary,
            Locale(identifier: "zh-Hans") as CFLocale,
        ) else { return [.other(text)] }
        var parts: [Part] = []
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let word = source.substring(with: NSRange(location: range.location, length: range.length))
            guard word.allSatisfy(isHan) else {
                // Latin letters between Chinese characters stay as they are.
                for character in word {
                    parts.append(isHan(character) ? .syllables([reading(of: character)]) : .other(String(character)))
                }
                continue
            }
            let usual = word.map(reading)
            guard readsWords else {
                parts.append(.syllables(usual))
                continue
            }
            let latin = CFStringTokenizerCopyCurrentTokenAttribute(
                tokenizer, kCFStringTokenizerAttributeLatinTranscription,
            ) as? String
            parts.append(.syllables(latin.flatMap { split(plain($0), like: usual) } ?? usual))
        }
        return merged(parts)
    }

    /// Joins neighboring text again, so that words inside it are recognized.
    private static func merged(_ parts: [Part]) -> [Part] {
        parts.reduce(into: []) { result, part in
            if case let .other(text) = part, case let .other(previous)? = result.last {
                result[result.count - 1] = .other(previous + text)
            } else {
                result.append(part)
            }
        }
    }

    /// Splits the reading of a word into one syllable for each character.
    /// Prefers the usual reading of a character where it fits.
    static func split(_ word: String, like usual: [String]) -> [String]? {
        guard let first = usual.first else { return word.isEmpty ? [] : nil }
        let rest = Array(usual.dropFirst())
        let lengths = (1 ... 6).reversed().filter { $0 <= word.count }.map { String(word.prefix($0)) }
        for syllable in [first] + lengths where word.hasPrefix(syllable) && isSyllable(syllable) {
            if let others = split(String(word.dropFirst(syllable.count)), like: rest) { return [syllable] + others }
        }
        return nil
    }

    private static func reading(of character: Character) -> String {
        plain(String(character).applyingTransform(.mandarinToLatin, reverse: false) ?? String(character))
    }

    private static func plain(_ latin: String) -> String {
        SearchText.fold(latin).filter(\.isLetter)
    }

    private static func isSyllable(_ text: String) -> Bool {
        let initial = ["zh", "ch", "sh"].first(where: text.hasPrefix)
            ?? text.first.flatMap { "bpmfdtnlgkhjqxrzcsyw".contains($0) ? String($0) : nil } ?? ""
        return finals.contains(String(text.dropFirst(initial.count)))
    }

    private static let finals: Set<String> = [
        "a", "ai", "an", "ang", "ao", "e", "ei", "en", "eng", "er", "i", "ia", "ian", "iang", "iao", "ie", "in", "ing",
        "iong", "iu", "o", "ong", "ou", "u", "ua", "uai", "uan", "uang", "ue", "ui", "un", "uo",
    ]
}
