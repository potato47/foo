import FooProtocol
import Foundation
import NaturalLanguage

/// Finds a voice for a text.
///
/// A voice leaves out what it cannot read, for example an English voice all
/// Chinese characters, so the language comes before everything else.
nonisolated struct VoicePicker {
    var voices: [Voice]
    /// What macOS would use for a language. Decides between voices that are equally good.
    var systemVoice: (_ language: String) -> String?

    /// Nil when no voice fits. macOS then uses its own.
    func voice(for text: String, preferred: String, fallbackLanguage: String) -> Voice? {
        let language = Self.language(of: text, fallback: fallbackLanguage)
        if let voice = voices.first(where: { $0.id == preferred }), voice.speaks(language) { return voice }
        let candidates = voices.filter { !$0.isNovelty && $0.speaks(language) }
        let region = Locale.Language(identifier: language).maximalIdentifier.split(separator: "-").last.map(String.init)
        // `zh-HK` is Cantonese, so the best voice of another region is not always better.
        let local = candidates.filter { $0.region == region }
        let choices = local.isEmpty ? candidates : local
        guard let quality = choices.map(\.quality.rank).max() else { return nil }
        let best = choices.filter { $0.quality.rank == quality }
        let system = best.first.flatMap { systemVoice($0.info.language) }
        return best.first { $0.id == system } ?? best.first
    }

    /// Such as `en` or `zh-Hans`.
    static func language(of text: String, fallback: String) -> String {
        let scalars = text.unicodeScalars
        let recognizer = NLLanguageRecognizer()
        if scalars.contains(where: \.isHan), !scalars.contains(where: { $0.isKana || $0.isHangul }) {
            // Chinese voices also read English words, and short texts often have more of those.
            recognizer.languageConstraints = [.simplifiedChinese, .traditionalChinese]
            recognizer.processString(text)
            return (recognizer.dominantLanguage ?? .simplifiedChinese).rawValue
        }
        recognizer.processString(text)
        if let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first, confidence >= 0.6 {
            return language.rawValue
        }
        // Too short to tell, like “Done”.
        return scalars.contains { $0.isASCII && $0.properties.isAlphabetic } ? "en" : fallback
    }
}

nonisolated struct Voice: Identifiable, Equatable {
    let info: VoiceInfo
    /// Bells, robots and the like.
    var isNovelty = false

    var id: String {
        info.id
    }

    var quality: VoiceInfo.Quality {
        info.quality
    }

    var region: String? {
        Locale.Language(identifier: info.language).region?.identifier
    }

    func speaks(_ language: String) -> Bool {
        Locale.Language(identifier: info.language).languageCode == Locale.Language(identifier: language).languageCode
    }
}

nonisolated extension VoiceInfo.Quality {
    var rank: Int {
        switch self {
        case .standard: 0
        case .enhanced: 1
        case .premium: 2
        }
    }
}

private nonisolated extension Unicode.Scalar {
    var isHan: Bool {
        properties.isIdeographic
    }

    var isKana: Bool {
        (0x3040 ... 0x30FF).contains(value)
    }

    var isHangul: Bool {
        (0xAC00 ... 0xD7A3).contains(value)
    }
}
