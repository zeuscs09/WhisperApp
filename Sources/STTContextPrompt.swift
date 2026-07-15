import Foundation

enum STTContextPrompt {
    private static let maxCharacters = 500

    static func make(language: String, dictionaryHint: String) -> String {
        let languageContext: String
        switch language {
        case "th":
            languageContext = "Thai-English code-switching with technical terms."
        case "en":
            languageContext = "English speech with possible multilingual technical terms."
        default:
            languageContext = "Multilingual speech, especially Thai-English code-switching."
        }

        guard !dictionaryHint.isEmpty else { return languageContext }
        let prefix = languageContext + " Expected spellings: "
        let remaining = max(0, maxCharacters - prefix.count)
        return prefix + String(dictionaryHint.prefix(remaining))
    }
}
