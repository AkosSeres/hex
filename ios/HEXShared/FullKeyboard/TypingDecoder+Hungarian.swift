import Foundation

nonisolated extension TypingDecoderModel {
    /// A bounded lookup in the mapped lexicon. Never break a tie between multiple
    /// single-accent neighbours, or remove an accent the user actually entered.
    func singleHungarianAccent(_ word: String) -> String? {
        guard language == "hu", (3...8).contains(word.utf8.count),
              word.utf8.allSatisfy({ (97...122).contains($0) }), index(of: word) != nil else { return nil }
        var letters = Array(word)
        var match: String?
        for i in letters.indices {
            let original = letters[i]
            let variants: String
            switch original {
            case "a": variants = "á"
            case "e": variants = "é"
            case "i": variants = "í"
            case "o": variants = "óöő"
            case "u": variants = "úüű"
            default: continue
            }
            for letter in variants {
                letters[i] = letter
                let candidate = String(letters)
                guard index(of: candidate) != nil else { continue }
                guard match == nil else { return nil }
                match = candidate
            }
            letters[i] = original
        }
        return match
    }
}

nonisolated extension TypingDecoder {
    /// Reconsider an unchanged Hungarian word only after a real following pair.
    /// Compare the costs of both paths through the word, not just P(next | word).
    /// An observed pair supporting the literal on the left vetoes the change.
    func hungarianRevision(_ word: String, previous: String?, next: String) -> String? {
        guard let following = model.index(of: next),
              let candidate = model.singleHungarianAccent(word),
              let id = model.index(of: candidate),
              !neverSuggest.words.contains(id),
              !neverSuggest.follows(id, after: previous.flatMap { model.index(of: $0) }),
              !neverSuggest.follows(following, after: id),
              model.bigramCost(id, following) != nil,
              previous.map({ !model.hasPair($0, word) }) ?? true,
              let literalRight = model.cost(of: next, after: word),
              let accentRight = model.cost(of: next, after: candidate),
              let literalLeft = model.cost(of: word, after: previous),
              let accentLeft = model.cost(of: candidate, after: previous) else { return nil }
        let rightGain = literalRight - accentRight
        // Mid-phrase, require stronger evidence: the unaccented spelling can
        // also be a particle belonging to the preceding verb.
        let minimumGain = previous == nil ? 1.25 : 2.4
        guard rightGain >= 1.5, rightGain + literalLeft - accentLeft >= minimumGain else { return nil }
        return candidate
    }
}
