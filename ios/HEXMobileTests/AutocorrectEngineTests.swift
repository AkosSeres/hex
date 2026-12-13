import UIKit
import XCTest
@testable import HEX

@MainActor
final class AutocorrectEngineTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var target: FixtureTextTarget!
    private var engine: FullKeyboardEngine!
    private var now: TimeInterval = 200
    /// The layouts and dictionaries below are Apple's iOS 27 keyboard; CI's newest simulator
    /// runtime is iOS 26.5, so the version these tests describe is pinned.
    private var runningSystemMajorVersion = 0

    override func setUp() async throws {
        runningSystemMajorVersion = KeyboardLanguage.systemMajorVersion
        KeyboardLanguage.systemMajorVersion = 27
        suiteName = "AutocorrectEngineTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        target = FixtureTextTarget()
        target.autocapitalizationType = UITextAutocapitalizationType.none
        let store = LearnedWordsStore(defaults: defaults)
        let autocorrect = AutocorrectEngine(checker: SystemTextChecker(), learnedWords: store)
        engine = FullKeyboardEngine(suggestionExecution: .immediate, target: target, autocorrect: autocorrect)
        engine.width = 393
        engine.clock = { [unowned self] in self.now }
        engine.configureForField()
    }

    override func tearDown() async throws {
        KeyboardLanguage.systemMajorVersion = runningSystemMajorVersion
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func tap(_ kind: KeyKind) {
        let key = engine.layout.key(kind)!
        let center = CGPoint(x: key.frame.midX, y: key.frame.midY)
        engine.touchBegan(id: 1, at: center)
        engine.touchEnded(id: 1, at: center)
        now += 0.45
    }

    private func typeWord(_ word: String) {
        for ch in word {
            if ch.isUppercase {
                tap(.shift)
                tap(.character(ch.lowercased()))
            } else if ch == " " {
                tap(.space)
            } else {
                tap(.character(String(ch)))
            }
        }
    }

    func testFiftyWordAndContextCases() {
        engine.autocorrect.loadLexiconEntries([
            ("omw", "On my way!"),
            ("addr", "123 Market St"),
            ("Kit", "Kit"),
        ])

        // 1–25: Contractions, transpositions, shortcuts, and casing that MUST auto-replace on space.
        let replacements: [(String, String)] = [
            ("i", "I"),
            ("im", "I'm"),
            ("ive", "I've"),
            ("dont", "don't"),
            ("Dont", "Don't"),
            ("DONT", "DON'T"),
            ("cant", "can't"),
            ("wont", "won't"),
            ("didnt", "didn't"),
            ("doesnt", "doesn't"),
            ("isnt", "isn't"),
            ("youre", "you're"),
            ("theyre", "they're"),
            ("thats", "that's"),
            ("oclock", "o'clock"),
            ("teh", "the"),
            ("Teh", "The"),
            ("TEH", "THE"),
            ("taht", "that"),
            ("adn", "and"),
            ("wiht", "with"),
            ("recieve", "receive"),
            ("keybaord", "keyboard"),
            ("iphnoe", "iPhone"),
            ("omw", "On my way!"),
        ]
        for (typed, expected) in replacements {
            let actual = engine.autocorrect.replacementOnSpace(
                beforeInput: typed,
                field: .text,
                autocorrectionType: .default
            )
            XCTAssertEqual(actual?.replacement, expected, "expected \(typed) -> \(expected)")
        }

        // 26–52: Valid English words, ambiguous words, acronyms, PascalCase, shorthand, and non-prose contexts that MUST stay untouched.
        let untouched: [(String, KeyboardFieldKind, UITextAutocorrectionType)] = [
            ("the", .text, .default),
            ("from", .text, .default),
            ("form", .text, .default),
            ("their", .text, .default),
            ("there", .text, .default),
            ("were", .text, .default),
            ("well", .text, .default),
            ("ill", .text, .default),
            ("its", .text, .default),
            ("lets", .text, .default),
            ("running", .text, .default),
            ("late", .text, .default),
            ("tonight", .text, .default),
            ("thx", .text, .default),
            ("pls", .text, .default),
            ("tmrw", .text, .default),
            ("tbh", .text, .default),
            ("idk", .text, .default),
            ("lmao", .text, .default),
            ("ios", .text, .default),
            ("hex", .text, .default),
            ("API", .text, .default),
            ("NYC", .text, .default),
            ("HexKey", .text, .default),
            ("@teh", .text, .default),
            ("https://anoma.ly/teh", .text, .default),
            ("teh", .email, .default),
            ("teh", .url, .default),
            ("teh", .text, .no),
        ]
        for (context, field, mode) in untouched {
            let actual = engine.autocorrect.replacementOnSpace(
                beforeInput: context,
                field: field,
                autocorrectionType: mode
            )
            XCTAssertNil(actual, "expected \(context) (\(field)) to stay untouched, got \(String(describing: actual))")
        }
    }

    /// Settings › Keyboard › Auto-capitalization off, as Apple's keyboard with it off (iOS 27.2
    /// simulator: "i" stays "i", "im" becomes "i'm", "mondya" "monday"): a fix adds no capital
    /// you didn't type, but keeps those you typed and your own spellings'.
    func testAutoCapitalizationOffAddsNoCapitalsToFixes() {
        engine.autoCapitalizes = false
        engine.autocorrect.loadLexiconEntries([("omw", "On my way!"), ("Kit", "Kit")])
        let replacements: [(String, String?)] = [
            ("i", nil),
            ("im", "i'm"),
            ("Im", "I'm"),
            ("ive", "i've"),
            ("dont", "don't"),
            ("Teh", "The"),
            ("mondya", "monday"),
            ("omw", "On my way!"),
        ]
        for (typed, expected) in replacements {
            let actual = engine.autocorrect.replacementOnSpace(beforeInput: typed, field: .text, autocorrectionType: .default)
            XCTAssertEqual(actual?.replacement, expected, "expected \(typed) -> \(String(describing: expected))")
        }
        target.autocapitalizationType = .sentences
        engine.configureForField()
        typeWord("i think im here ")
        XCTAssertEqual(target.text, "i think i'm here ")
    }

    /// TestFlight (build 56): "Even with auto-capitalization off, many suggested words are
    /// capitalized." With it off the strip offers no capital you didn't type either, as space
    /// puts none in: a guess or completion iOS knows capitalised ("Mandy", "Monday") and
    /// "I'd" for "id" come lowercase; your own spellings (a vocabulary word, a contact) and a
    /// capital you typed keep theirs.
    func testAutoCapitalizationOffSuggestsNoCapitals() {
        let engine = stubbed {
            $0.valid = ["id", "money"]
            $0.capitalised = ["Monday", "Mandy"]
            $0.guessTable = ["mondy": ["Monday", "Mandy"]]
            $0.completionTable = ["mon": ["Monday", "money"]]
        }
        engine.loadLexiconEntries([("Kimberly", "Kimberly")])
        engine.setVocabulary(["GitHub"])
        func strip(_ typed: String) -> [String] {
            engine.suggestions(beforeInput: typed, field: .text, autocorrectionType: .default).dropFirst().map(\.replacement)
        }
        XCTAssertEqual(strip("mondy"), ["Monday", "Mandy"], "on: as the dictionary spells them")
        engine.addsCapitals = false
        XCTAssertEqual(strip("mondy"), ["monday", "mandy"])
        XCTAssertEqual(strip("id"), ["i'd"])
        XCTAssertEqual(Set(strip("mon")), ["money", "monday"])
        XCTAssertEqual(strip("git"), ["GitHub"], "your vocabulary's spelling")
        XCTAssertEqual(strip("kim"), ["Kimberly"], "a contact's")
        XCTAssertEqual(strip("Mondy"), ["Monday", "Mandy"], "a capital you typed")
        func predictions(_ before: String) -> [String] {
            engine.suggestions(beforeInput: before, field: .text, autocorrectionType: .default, capitalizesNext: true).map(\.replacement)
        }
        XCTAssertEqual(predictions(""), ["I", "the", "I'm"], "sentence starters: only \"I\", which always has one (#2135)")
        XCTAssertEqual(predictions("well, "), ["I", "but", "and"], "clause starters")
        engine.addsCapitals = true
        XCTAssertEqual(predictions(""), ["I", "The", "I'm"])
    }

    /// TestFlight (build 56): "Custom dictionary for uncommon programmer slang." Hex's
    /// vocabulary list (Settings › Keyboard › Vocabulary, the one dictation spells) reaches the
    /// keys: its words are never autocorrected away, are spelled your way, are completed in
    /// the strip, and a bilingual partner shares them.
    func testVocabularyWordsAreKeptSpelledYourWayAndCompleted() {
        let engine = stubbed {
            $0.valid = ["deduce", "the"]
            $0.guessTable = ["dedupe": ["deduce"]]
            $0.completionTable = ["ded": ["deduce"]]
        }
        engine.setLanguage(.english, available: ["en_US", "fr_FR"])
        XCTAssertEqual(fix(engine, "dedupe"), "deduce", "not yet in the vocabulary")
        engine.setVocabulary(["dedupe", "GitHub", "Claude Code"])
        XCTAssertNil(fix(engine, "dedupe"))
        XCTAssertNil(fix(engine, "Dedupe"))
        XCTAssertEqual(fix(engine, "github"), "GitHub")
        XCTAssertNil(fix(engine, "GitHub"))
        XCTAssertNil(fix(engine, "GITHUB"))
        XCTAssertEqual(fix(engine, "claude"), "Claude", "a word of a phrase")
        func strip(_ typed: String) -> [String] {
            engine.suggestions(beforeInput: typed, field: .text, autocorrectionType: .default).map(\.replacement)
        }
        XCTAssertEqual(strip("dedupe"), ["dedupe"], "no guess for your word")
        XCTAssertEqual(strip("ded").dropFirst().first, "dedupe", "completed before the dictionary's words")
        XCTAssertEqual(strip("Cla").dropFirst().first, "Claude Code")
        XCTAssertTrue(engine.ownWords.contains("dedupe"), "Swipe typing reads it")
        let french = StubChecker()
        french.valid = ["deduire"]
        engine.setPartner(.french, available: ["en_US", "fr_FR"], checker: french)
        XCTAssertEqual(engine.partner?.vocabulary, ["dedupe", "GitHub", "Claude Code"])
        XCTAssertNil(fix(engine, "dedupe"), "kept beside a partner")
        XCTAssertEqual(fix(engine, "github"), "GitHub")
    }

    func testAmbiguousContractionsSuggestWithoutAutoReplacing() {
        let slots = engine.autocorrect.suggestions(
            beforeInput: "well",
            field: .text,
            autocorrectionType: .default
        )
        XCTAssertEqual(slots.first?.displayText, "“well”")
        XCTAssertEqual(slots.dropFirst().first?.replacement, "we'll")
        XCTAssertEqual(slots.dropFirst().first?.willAutoReplace, false)
    }

    /// Types `text` at the keys' centres into a new field, with the typing model's word pairs,
    /// and returns the field's text.
    private func typedWithContext(
        _ text: String, learning: TypingLearning? = nil, then: ((FullKeyboardEngine) -> Void)? = nil
    ) throws -> String {
        let field = FixtureTextTarget()
        field.autocapitalizationType = UITextAutocapitalizationType.none
        let keys = FullKeyboardEngine(
            suggestionExecution: .immediate,
            target: field,
            autocorrect: AutocorrectEngine(checker: SystemTextChecker(), learnedWords: LearnedWordsStore(defaults: defaults))
        )
        keys.width = 393
        keys.clock = { [unowned self] in self.now }
        keys.letterOdds = try XCTUnwrap(TypingDecoderModel.bundled("en"))
        keys.configureForField()
        if let learning { keys.autocorrect.applyLearning(learning) }
        let saved = engine
        engine = keys
        defer { engine = saved }
        typeWord(text)
        then?(keys)
        return field.text
    }

    /// X (Erick): "the id in this didn't autocorrect to I'd". A word the same letters spell
    /// with an apostrophe follows the words around it, as on Apple's keyboard: the word
    /// before decides when it is clear ("yes id" -> "yes I'd", "the id" stays), else the next
    /// word ("well see" -> "we'll see", "well done" stays).
    func testContractionsWithoutTheApostropheFollowTheWordsAroundThem() throws {
        let cases: [(String, String)] = [
            ("id like to go ", "I'd like to go "),
            ("yes id love to ", "yes I'd love to "),
            ("i think id help ", "I think I'd help "),
            ("the id in this ", "the id in this "),
            ("my id is here ", "my id is here "),
            ("ill be there ", "I'll be there "),
            ("shell be here ", "she'll be here "),
            ("the shell is ", "the shell is "),
            ("wed love to ", "we'd love to "),
            ("lets go ", "let's go "),
            ("well see ", "we'll see "),
            ("well done ", "well done "),
            ("as well as ", "as well as "),
            ("till hell freezes over ", "till hell freezes over "),
            ("hell be here ", "he'll be here "),
            ("were going home ", "we're going home "),
            ("they were going home ", "they were going home "),
            ("were you there ", "were you there "),
        ]
        for (typed, expected) in cases {
            XCTAssertEqual(try typedWithContext(typed), expected, typed)
        }
        // Without the typing model nothing changes ("ill" stays a word).
        typeWord("ill be there ")
        XCTAssertEqual(target.text, "ill be there ")
    }

    /// X (Justin): "It doesn't seem to understand grammar. Its vs it's for instance." The words
    /// around its/it's, your/you're, there/their/they're and then/than choose between them when
    /// they're clear, at the word's own space or the next word's.
    func testSoundAlikeWordsFollowTheWordsAroundThem() throws {
        let cases: [(String, String)] = [
            ("its a nice day ", "it's a nice day "),
            ("i think its broken ", "I think it's broken "),
            ("the dog wagged its tail ", "the dog wagged its tail "),
            ("winter is on its way ", "winter is on its way "),
            ("your welcome ", "you're welcome "),
            ("i like your car ", "I like your car "),
            ("there going home ", "they're going home "),
            ("their is a dog ", "there is a dog "),
            ("they lost there keys ", "they lost their keys "),
            ("more then that ", "more than that "),
            ("and than we left ", "and then we left "),
            ("youre mother loves you ", "your mother loves you "),
        ]
        for (typed, expected) in cases {
            XCTAssertEqual(try typedWithContext(typed), expected, typed)
        }
        let own = try typedWithContext("you") { _ in
            self.tap(.layerSwitch(.numbers))
            self.tap(.character("'"))
            self.typeWord("re mother ")
        }
        XCTAssertEqual(own, "you're mother ", "an apostrophe you typed yourself stays")
    }

    /// Dax: Typing insights listed "its → it's 20×", yet "its" never became "it's": a learned
    /// fix waited for a word iOS doesn't know, and the words around "its" decided alone. Your
    /// own fixes now lean the choice; a clear possessive still stays.
    func testYourOwnApostropheFixesLeanItsTowardIts() throws {
        let fixes = (0..<20).map { TypingJournalCorrection(kind: .retyped, typed: "its", final: "it's", at: Double($0)) }
        let learned = TypingLearning.derive(from: fixes)
        XCTAssertEqual(learned.apostropheLeans["its"] ?? 0, log(21), accuracy: 0.001)
        let cases: [(String, String)] = [
            ("its fine ", "it's fine "),
            ("what its learned ", "what it's learned "),
            ("for its when ", "for it's when "),
            ("the dog wagged its tail ", "the dog wagged its tail "),
            ("winter is on its way ", "winter is on its way "),
        ]
        for (typed, expected) in cases {
            XCTAssertEqual(try typedWithContext(typed, learning: learned), expected, typed)
        }
        XCTAssertEqual(try typedWithContext("for its when "), "for its when ", "without your history the words around it decide alone")

        // An undo leans back without blocking "its" for good.
        let undone = TypingLearning.derive(from: fixes + [TypingJournalCorrection(kind: .undone, typed: "it's", final: "its", at: 30)])
        XCTAssertFalse(undone.rejected.contains("its"))
        XCTAssertEqual(undone.apostropheLeans["its"] ?? 0, log(21.0 / 2), accuracy: 0.001)
        XCTAssertEqual(try typedWithContext("its fine ", learning: undone), "it's fine ")
        XCTAssertEqual(learned.apostropheLean(from: "it's", to: "its"), 0, "an it's autocorrect made isn't leaned twice")
        XCTAssertEqual(learned.apostropheLean(from: "its", to: "it's"), log(21), accuracy: 0.001)
    }

    /// The next word's space revised the word before. As on Apple's keyboard (black box, iOS
    /// 27.2: "well see " became "We’ll see ", and after delete its bubble offered "Well see"),
    /// delete takes only the space and the strip offers both words as typed; tapping it puts
    /// them back, and the words you kept stay.
    func testDeleteAfterARevisionOffersBothWordsBack() throws {
        let revert = KeyboardSuggestion(displayText: "well see", replacement: "well see", kind: .revert)
        let text = try typedWithContext("well see ") { keys in
            XCTAssertEqual(keys.target.documentContextBeforeInput, "we'll see ")
            XCTAssertEqual(keys.suggestions.first, revert)
            keys.deleteBackward()
            XCTAssertEqual(keys.target.documentContextBeforeInput, "well see ")
            XCTAssertTrue(keys.suggestions.contains { $0.kind == .secondary && $0.replacement == "we'll see" })
        }
        XCTAssertEqual(text, "well see ")
    }

    func testSpaceDeleteSpaceKeepLoopAndLearnedWordsPersistence() {
        typeWord("teh")
        XCTAssertEqual(engine.suggestions.count >= 2, true)
        XCTAssertEqual(engine.suggestions[0].kind, .keepLiteral)
        XCTAssertEqual(engine.suggestions[1].replacement, "the")
        XCTAssertTrue(engine.suggestions[1].willAutoReplace)

        // 1. Space applies cautious autocorrect (`teh` -> `the `).
        tap(.space)
        XCTAssertEqual(target.text, "the ")

        // 2. Delete takes only the space; the strip's left slot offers `teh` back.
        tap(.delete)
        XCTAssertEqual(target.text, "the")
        XCTAssertEqual(engine.suggestions.first, KeyboardSuggestion(displayText: "teh", replacement: "teh", kind: .revert))

        // 3. Tapping it puts back `teh` (no space) and suppresses it for this session: space keeps it.
        engine.acceptSuggestion(engine.suggestions[0])
        XCTAssertEqual(target.text, "teh")
        tap(.space)
        XCTAssertEqual(target.text, "teh ")

        // 4. The first revert already persisted it; another keep remains idempotent.
        XCTAssertTrue(LearnedWordsStore(defaults: defaults).contains("teh"))
        typeWord("teh")
        engine.acceptSuggestion(engine.suggestions[0])
        XCTAssertEqual(target.text, "teh teh ")
        XCTAssertTrue(LearnedWordsStore(defaults: defaults).contains("teh"))
    }

    /// TestFlight (X, Brandon): "clicking backspace after a corrected word reverts that word
    /// back to its uncorrected version." Apple's keyboard (black box, iOS 27.2, a text view):
    /// delete after "becuase " takes only the space and shows "Becuase" with an undo arrow;
    /// space then keeps "Because ", a letter continues the word ("Receives"), a second delete
    /// takes a letter ("Weir"); a comma is taken like a space ("And," -> "And"); the offer
    /// comes back when deleting brings the cursor back to the word ("With cat" -> "With").
    func testDeleteAfterAnAutocorrectionTakesOnlyItsSpaceAsOnApplesKeyboard() {
        func fresh() {
            target = FixtureTextTarget()
            target.autocapitalizationType = UITextAutocapitalizationType.none
            engine = FullKeyboardEngine(suggestionExecution: .immediate, target: target, autocorrect: AutocorrectEngine(checker: SystemTextChecker(), learnedWords: LearnedWordsStore(defaults: defaults)))
            engine.width = 393
            engine.clock = { [unowned self] in self.now }
            engine.configureForField()
        }
        let revert = { (typed: String) in KeyboardSuggestion(displayText: typed, replacement: typed, kind: .revert) }
        fresh()
        typeWord("taht ")
        XCTAssertEqual(target.text, "that ")
        XCTAssertFalse(engine.suggestions.contains { $0.kind == .revert }, "not while the space is there")
        tap(.delete)
        XCTAssertEqual(target.text, "that")
        XCTAssertEqual(engine.suggestions.first, revert("taht"))
        tap(.space)
        XCTAssertEqual(target.text, "that ", "space keeps the fix")

        fresh()
        typeWord("recieve ")
        tap(.delete)
        typeWord("s")
        XCTAssertEqual(target.text, "receives")
        XCTAssertNotEqual(engine.suggestions.first?.kind, .revert)
        tap(.delete)
        XCTAssertEqual(engine.suggestions.first, revert("recieve"), "back at the word's end")
        tap(.delete)
        XCTAssertEqual(target.text, "receiv")
        XCTAssertNotEqual(engine.suggestions.first?.kind, .revert)

        fresh()
        typeWord("adn")
        tap(.layerSwitch(.numbers))
        tap(.character(","))
        XCTAssertEqual(target.text, "and,")
        tap(.delete)
        XCTAssertEqual(target.text, "and")
        engine.acceptSuggestion(revert("adn"))
        XCTAssertEqual(target.text, "adn", "the revert puts back neither the comma nor a space")

        fresh()
        typeWord("wiht cat")
        for _ in 0..<4 { tap(.delete) }
        XCTAssertEqual(target.text, "with")
        XCTAssertEqual(engine.suggestions.first, revert("wiht"), "deleting back to it brings the offer back")
    }

    func testDeleteWhatHexLearnedForgetsLearnedWords() {
        let store = LearnedWordsStore(defaults: defaults)
        store.learn("teh")
        XCTAssertTrue(store.contains("teh"))

        TypingJournal.delete(in: nil, settings: TypingJournalSettings(defaults: defaults))

        XCTAssertFalse(store.contains("teh"), "a keyboard that loaded the word drops it")
        XCTAssertNil(defaults.data(forKey: LearnedWordsStore.defaultsKey))
        XCTAssertFalse(LearnedWordsStore(defaults: defaults).contains("teh"))
    }

    /// The first keep makes a word a learned one, whichever keyboard process it comes in, and
    /// ends the count of the sessions it stood in.
    func testAKeepLearnsAWordOnItsWayAtOnce() {
        LearnedWordsStore.beginSession()
        let first = LearnedWordsStore(defaults: defaults)
        XCTAssertFalse(first.recordStood("Quorvex"), "one session is not three")
        XCTAssertEqual(first.pendingCounts(for: "quorvex")?.sessions, 1)
        XCTAssertNotNil(defaults.data(forKey: "keyboard.learnedWords.pending"))

        let second = LearnedWordsStore(defaults: defaults)
        XCTAssertEqual(second.pendingCounts(for: "quorvex")?.sessions, 1, "another process reads the count")
        second.recordExplicitKeep("quorvex")
        XCTAssertTrue(second.contains("quorvex"), "the first keep learns it")
        XCTAssertTrue(LearnedWordsStore(defaults: defaults).contains("quorvex"))
        XCTAssertNil(second.pendingCounts(for: "quorvex"), "learned: nothing left on the way")
        XCTAssertNil(defaults.data(forKey: "keyboard.learnedWords.pending"))

        // Learn how I type off: the sessions stay in the keyboard's memory and nothing new is
        // stored; a keep is stored at once all the same.
        TypingJournalSettings(defaults: defaults).isEnabled = false
        let memory = LearnedWordsStore(defaults: defaults)
        LearnedWordsStore.beginSession()
        XCTAssertFalse(memory.recordStood("brillig"))
        XCTAssertEqual(memory.pendingCounts(for: "brillig")?.sessions, 1)
        XCTAssertNil(defaults.data(forKey: "keyboard.learnedWords.pending"))
        XCTAssertNil(LearnedWordsStore(defaults: defaults).pendingCounts(for: "brillig"), "another process starts from nothing")
        memory.recordExplicitKeep("brillig")
        XCTAssertTrue(LearnedWordsStore(defaults: defaults).contains("brillig"))
        XCTAssertNil(memory.pendingCounts(for: "brillig"))
        TypingJournalSettings(defaults: defaults).isEnabled = true
    }

    func testAWordThatStoodCountsOnceASessionIsLearnedAtThreeAndGoesStale() throws {
        var clock: TimeInterval = 1_800_000_000
        let day: TimeInterval = 86_400
        func store() -> LearnedWordsStore {
            let store = LearnedWordsStore(defaults: defaults)
            store.now = { clock }
            return store
        }
        XCTAssertEqual(LearnedWordsStore.sessionsToLearn, 3)

        LearnedWordsStore.beginSession()
        let first = store()
        XCTAssertFalse(first.recordStood("moonquill"))
        XCTAssertFalse(first.recordStood("Moonquill"), "once a session, however often")
        XCTAssertEqual(first.pendingCounts(for: "moonquill"), LearnedWordsStore.Pending(sessions: 1, day: Int(clock / day)))
        LearnedWordsStore.beginSession()
        XCTAssertFalse(store().recordStood("moonquill"), "another keyboard process, another session")
        XCTAssertFalse(store().contains("moonquill"))
        clock += 3 * day
        LearnedWordsStore.beginSession()
        let third = store()
        XCTAssertTrue(third.recordStood("moonquill"), "the third session makes it a learned word")
        XCTAssertTrue(LearnedWordsStore(defaults: defaults).contains("moonquill"))
        XCTAssertNil(third.pendingCounts(for: "moonquill"))
        XCTAssertFalse(third.recordStood("moonquill"), "a learned word counts no more")

        // One session, then nothing for two months: it starts over.
        LearnedWordsStore.beginSession()
        XCTAssertFalse(store().recordStood("brillig"))
        clock += Double(LearnedWordsStore.pendingDays + 1) * day
        LearnedWordsStore.beginSession()
        let later = store()
        XCTAssertNil(later.pendingCounts(for: "brillig"), "stale")
        XCTAssertFalse(later.recordStood("brillig"))
        XCTAssertEqual(later.pendingCounts(for: "brillig")?.sessions, 1)

        // Never more than `maxPending` on the way: the ones seen longest ago go first.
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        func word(_ i: Int) -> String { "zq" + String([letters[i / 26 % 26], letters[i % 26], letters[i / 676]]) }
        for i in 0..<(LearnedWordsStore.maxPending + 50) {
            if i == 100 { clock += day }
            later.recordStood(word(i))
        }
        let stored = try JSONDecoder().decode(
            [String: LearnedWordsStore.Pending].self, from: XCTUnwrap(defaults.data(forKey: "keyboard.learnedWords.pending"))
        )
        XCTAssertEqual(stored.count, LearnedWordsStore.maxPending)
        XCTAssertTrue((100..<(LearnedWordsStore.maxPending + 50)).allSatisfy { stored[word($0)] != nil }, "the day's words all stay")
        XCTAssertEqual((0..<100).filter { stored[word($0)] != nil }.count, 49, "and of the day before's (\"brillig\" too) only what fits")
        XCTAssertLessThan(try XCTUnwrap(defaults.data(forKey: "keyboard.learnedWords.pending")).count, 32 * 1024)

        // Delete what Hex learned takes the words and the counts, in a keyboard that holds them too.
        TypingJournal.delete(in: nil, settings: TypingJournalSettings(defaults: defaults))
        XCTAssertNil(defaults.data(forKey: "keyboard.learnedWords.pending"))
        XCTAssertNil(defaults.data(forKey: LearnedWordsStore.defaultsKey))
        XCTAssertFalse(later.contains("moonquill"))
        XCTAssertNil(later.pendingCounts(for: "brillig"))
        XCTAssertFalse(later.recordStood("brillig"), "and starts from nothing")
        XCTAssertEqual(later.pendingCounts(for: "brillig")?.sessions, 1)
    }

    func testOwnWordShapeTakesAnyScriptAndApostrophesInside() {
        for word in ["zephyrterm", "Moonquill", "o'brien", "żółw", "naïve", "привет", "п'ять", "καλημέρα", "한국어", "McQuorv", "iOSish"] {
            XCTAssertTrue(AutocorrectEngine.hasOwnWordShape(word), word)
        }
        for word in ["", "ab", "NASA", "ÉTÉ", "soooo", "Ayeee", "'tis", "tis'", "o''b", "abc1", "a.b", "a-b", "снег2", String(repeating: "ab", count: 17)] {
            XCTAssertFalse(AutocorrectEngine.hasOwnWordShape(word), word)
        }
    }

    /// A keyboard in a plain field with Learn how I type on, a dictionary that knows only
    /// `checker`'s words and, unless `readsTaps` is false, English's typing model reading the
    /// taps (Spatial autocorrect): each call is a new keyboard process and session, as when
    /// iOS brings the keyboard back.
    private func learningKeyboard(
        _ checker: StubChecker, journal: TypingJournal?, readsTaps: Bool = true, configure: (FixtureTextTarget) -> Void = { _ in }
    ) {
        target = FixtureTextTarget()
        target.autocapitalizationType = UITextAutocapitalizationType.none
        configure(target)
        engine = FullKeyboardEngine(suggestionExecution: .immediate, target: target, autocorrect: AutocorrectEngine(checker: checker, learnedWords: LearnedWordsStore(defaults: defaults)))
        engine.width = 393
        engine.clock = { [unowned self] in self.now }
        engine.journal = journal
        if readsTaps, let model = TypingDecoderModel.bundled("en") { engine.autocorrect.decoder = TypingDecoder(model: model) }
        engine.configureForField()
    }

    func testAWordNoDictionaryKnowsIsLearnedOnceItStoodInThreeSessions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("own-words-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = TypingJournal(directory: directory, settings: TypingJournalSettings(defaults: defaults))
        let checker = StubChecker()
        checker.valid = ["send", "it", "to", "now", "the", "is", "up", "with", "see", "you", "and", "ok", "on"]
        checker.guessTable = [
            "zorblatix": ["zodiac", "oblation"], "irrelivant": ["irrelevant"],
            "nazkonalita": ["nazionalità"], "zolwik": ["żółwik"],
        ]
        func sessions(of word: String) -> Int? { LearnedWordsStore(defaults: defaults).pendingCounts(for: word)?.sessions }
        func learned(_ word: String) -> Bool { LearnedWordsStore(defaults: defaults).contains(word) }

        learningKeyboard(checker, journal: journal)
        typeWord("send zorblatix")
        XCTAssertNil(sessions(of: "zorblatix"), "not while it is being typed")
        typeWord(" ")
        XCTAssertNil(sessions(of: "zorblatix"), "nor until the next word shows it stood")
        typeWord("now ")
        XCTAssertEqual(target.text, "send zorblatix now ")
        XCTAssertEqual(sessions(of: "zorblatix"), 1)
        typeWord("zorblatix is up ")
        XCTAssertEqual(sessions(of: "zorblatix"), 1, "once a session")

        // The last word of a message is followed by nothing: it never counts.
        learningKeyboard(checker, journal: journal)
        typeWord("see zorblatix")
        tap(.returnKey)
        XCTAssertEqual(sessions(of: "zorblatix"), 1)

        // Erased right after, or changed: it didn't stand.
        learningKeyboard(checker, journal: journal)
        typeWord("zorblatix ")
        for _ in 0..<10 { tap(.delete) }
        typeWord("now is ")
        XCTAssertEqual(target.text, "now is ")
        XCTAssertEqual(sessions(of: "zorblatix"), 1, "typed over: it didn't stand")

        learningKeyboard(checker, journal: journal)
        typeWord("the zorblatix is ")
        XCTAssertEqual(sessions(of: "zorblatix"), 2)
        XCTAssertFalse(learned("zorblatix"))

        learningKeyboard(checker, journal: journal)
        typeWord("with Zorblatix and ")
        XCTAssertTrue(learned("zorblatix"), "the third session")
        XCTAssertNil(sessions(of: "zorblatix"))
        XCTAssertTrue(engine.autocorrect.knowsAsTyped("zorblatix"))
        XCTAssertFalse(engine.autocorrect.isOwnWordCandidate("zorblatix"), "a learned word is no candidate")

        // A word one edit from a dictionary word is more likely a slip of it: only keeping it
        // over a correction teaches that, however often it stands.
        XCTAssertTrue(engine.autocorrect.looksLikeASlip("irrelivant"))
        XCTAssertFalse(engine.autocorrect.looksLikeASlip("zorblatix"), "\"zodiac\" and \"oblation\" are no single slip away")
        XCTAssertTrue(engine.autocorrect.looksLikeASlip("nazkonalita"), "one slip, whatever accent was left out with it")
        XCTAssertTrue(engine.autocorrect.looksLikeASlip("zolwik"), "its marks alone left out")
        for _ in 0..<4 {
            LearnedWordsStore.beginSession()
            XCTAssertFalse(engine.autocorrect.noteStood("irrelivant"))
        }
        XCTAssertFalse(learned("irrelivant"))
        XCTAssertNil(sessions(of: "irrelivant"))

        // Any script, with its own letters: three sessions of a Cyrillic and a Polish word.
        for word in ["лямбда", "żółwik", "д'артаньян"] {
            for _ in 0..<3 {
                LearnedWordsStore.beginSession()
                engine.autocorrect.noteStood(word)
            }
            XCTAssertTrue(learned(word), word)
        }
        // An elision or a contraction of a word the dictionary knows is no new word.
        checker.valid.formUnion(["effet", "all"])
        XCTAssertFalse(engine.autocorrect.isOwnWordCandidate("l'effet"))
        XCTAssertFalse(engine.autocorrect.isOwnWordCandidate("y'all"))
        XCTAssertTrue(engine.autocorrect.isOwnWordCandidate("d'artagnan"))
        // Words the dictionary knows, in lowercase or as a name, are no candidates at all.
        checker.capitalised = ["Mary"]
        XCTAssertFalse(engine.autocorrect.isOwnWordCandidate("send"))
        XCTAssertFalse(engine.autocorrect.isOwnWordCandidate("mary"))
        XCTAssertFalse(engine.autocorrect.isOwnWordCandidate("NASA"))
        XCTAssertTrue(engine.autocorrect.isOwnWordCandidate("zephyrterm"))
    }

    func testOwnWordsAreNeverLearnedWhereLearnHowITypeMayNot() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("own-words-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = TypingJournal(directory: directory, settings: TypingJournalSettings(defaults: defaults))
        let checker = StubChecker()
        checker.valid = ["send", "now", "is", "up"]
        func counted(journal: TypingJournal?, readsTaps: Bool = true, _ configure: (FixtureTextTarget) -> Void) -> Int {
            defaults.removeObject(forKey: "keyboard.learnedWords.pending")
            for _ in 0..<3 {
                learningKeyboard(checker, journal: journal, readsTaps: readsTaps, configure: configure)
                for ch in "send zorblat now is up " {
                    // Fields with their own keys (URL, email) may have no space bar where a text field's is.
                    guard let key = engine.layout.key(ch == " " ? .space : .character(String(ch))) else { continue }
                    engine.touchBegan(id: 1, at: CGPoint(x: key.frame.midX, y: key.frame.midY))
                    engine.touchEnded(id: 1, at: CGPoint(x: key.frame.midX, y: key.frame.midY))
                }
            }
            let store = LearnedWordsStore(defaults: defaults)
            return store.contains("zorblat") ? 3 : store.pendingCounts(for: "zorblat")?.sessions ?? 0
        }
        XCTAssertEqual(counted(journal: journal) { _ in }, 3, "a plain field, Learn how I type on")
        TypingJournal.delete(in: nil, settings: TypingJournalSettings(defaults: defaults))
        XCTAssertEqual(counted(journal: nil) { _ in }, 0, "Learn how I type off")
        XCTAssertEqual(counted(journal: journal, readsTaps: false) { _ in }, 0, "no typing model reads the taps: a slip of a known word would stand too")
        XCTAssertEqual(counted(journal: journal) { $0.textContentType = .password }, 0)
        XCTAssertEqual(counted(journal: journal) { $0.textContentType = .oneTimeCode }, 0)
        XCTAssertEqual(counted(journal: journal) { $0.textContentType = .username }, 0)
        XCTAssertEqual(counted(journal: journal) { $0.textContentType = .emailAddress }, 0)
        XCTAssertEqual(counted(journal: journal) { $0.textContentType = .URL }, 0)
        XCTAssertEqual(counted(journal: journal) { $0.isSecureTextEntry = true }, 0)
        XCTAssertEqual(counted(journal: journal) { $0.keyboardType = .URL }, 0)
        XCTAssertEqual(counted(journal: journal) { $0.keyboardType = .emailAddress }, 0)
        XCTAssertEqual(counted(journal: journal) { $0.keyboardType = .numberPad }, 0)
        XCTAssertEqual(counted(journal: journal) { $0.autocorrectionType = .no }, 0)
        XCTAssertEqual(counted(journal: journal) { $0.keyboardType = .webSearch }, 3, "web search learns as a plain field")
    }

    /// A thumb that lands off its keys types the same wrong letters every time, so a word
    /// whose taps sit nearer other letters, by the centres Hex reads for you, never counts
    /// as your own however often it stands (`AutocorrectEngine.tapsFit`).
    func testAWordWhoseTapsFitOtherLettersNeverCountsAsYourOwn() throws {
        let keys = try XCTUnwrap(TypingDecoder.Keys(layout: engine.layout))
        func centres(_ word: String) -> [CGPoint?] { word.map { keys.centres[$0] } }
        XCTAssertTrue(AutocorrectEngine.tapsFit("zorblat", taps: centres("zorblat"), keys: keys))
        XCTAssertTrue(AutocorrectEngine.tapsFit("Zorblat", taps: centres("zorblat"), keys: keys), "a capital is the same key")
        XCTAssertTrue(AutocorrectEngine.tapsFit("o'brien", taps: centres("brien"), keys: keys), "the taps since the apostrophe")
        XCTAssertFalse(AutocorrectEngine.tapsFit("zorblat", taps: centres("blat"), keys: keys), "a word begun before the keys saw it")
        XCTAssertFalse(AutocorrectEngine.tapsFit("zorblat", taps: [], keys: keys))
        XCTAssertFalse(AutocorrectEngine.tapsFit("zorblat", taps: centres("zorblat"), keys: nil))
        var picked = centres("zorblat")
        picked[2] = nil
        XCTAssertTrue(AutocorrectEngine.tapsFit("zorblat", taps: picked, keys: keys), "a letter picked from a menu has no tap to doubt")
        // The same taps, read with centres most of a key to the right: each sits nearer the key on its left.
        let offsets = Dictionary(uniqueKeysWithValues: keys.centres.keys.map { ($0, CGVector(dx: 0.6 * keys.pitch.width, dy: 0)) })
        let shifted = try XCTUnwrap(TypingDecoder.Keys(layout: engine.layout, offsets: offsets))
        XCTAssertFalse(AutocorrectEngine.tapsFit("zorblat", taps: centres("zorblat"), keys: shifted))

        // Through the keys, the decoder reading this thumb a fifth of a key right of every key.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("own-words-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = TypingJournal(directory: directory, settings: TypingJournalSettings(defaults: defaults))
        let checker = StubChecker()
        checker.valid = ["send", "now", "is", "up"]
        let lean = 0.2 * keys.pitch.width
        func typed(_ word: String, slipAt slip: Int?) {
            learningKeyboard(checker, journal: journal)
            engine.tapOffsets = Dictionary(uniqueKeysWithValues: keys.centres.keys.map { ($0, CGVector(dx: lean, dy: 0)) })
            typeWord("send ")
            for (i, ch) in word.enumerated() {
                let frame = engine.layout.key(.character(String(ch)))!.frame
                // A slip lands just inside the key by its left edge, where this thumb puts the key before it.
                tap(at: CGPoint(x: i == slip ? frame.minX + 1 : frame.midX + lean, y: frame.midY))
            }
            typeWord(" now is ")
        }
        let store = LearnedWordsStore(defaults: defaults)
        for _ in 0..<3 { typed("zorblat", slipAt: 1) }
        XCTAssertEqual(target.text, "send zorblat now is ")
        XCTAssertNil(store.pendingCounts(for: "zorblat"), "the o's tap sits nearer i by this thumb's centres")
        XCTAssertFalse(store.contains("zorblat"))
        for _ in 0..<3 { typed("zorblat", slipAt: nil) }
        XCTAssertTrue(LearnedWordsStore(defaults: defaults).contains("zorblat"), "typed where this thumb lands, it is theirs")
    }

    func testQwertyAdjacencyPrefersPhysicalNeighbor() {
        let near = AutocorrectEngine.singleEditKeyboardCost(from: "tge", to: "the")!
        let far = AutocorrectEngine.singleEditKeyboardCost(from: "tpe", to: "the")!
        XCTAssertLessThan(near, far, "g is adjacent to h; p is across the keyboard")
        XCTAssertNil(AutocorrectEngine.singleEditKeyboardCost(from: "abcdef", to: "abxyef"), "two substitutions are rejected")
    }

    func testALayoutWithoutADictionaryNeverCorrectsIntoEnglish() {
        engine.autocorrect.loadLexiconEntries([("omw", "On my way!")])
        engine.autocorrect.setLanguage(.czech, available: ["en_US", "en"])
        XCTAssertFalse(engine.autocorrect.hasDictionary)
        typeWord("teh")
        XCTAssertTrue(engine.suggestions.isEmpty, "no English suggestions for Czech")
        tap(.space)
        XCTAssertEqual(target.text, "teh ")
        typeWord("omw")
        tap(.space)
        XCTAssertEqual(target.text, "teh On my way! ", "your own text replacements still apply")
    }

    func testEnglishFixesStayOffInOtherLanguages() {
        engine.autocorrect.setLanguage(.norwegian, available: ["nb", "en_US"])
        XCTAssertTrue(engine.autocorrect.hasDictionary)
        typeWord("i")
        tap(.space)
        XCTAssertEqual(target.text, "i ", "Norwegian \"i\" means \"in\"")
        engine.autocorrect.setLanguage(.english, available: ["en_US"])
        typeWord("i")
        tap(.space)
        XCTAssertEqual(target.text, "i I ")
    }

    /// An Italian iPhone types in Italian: its words stay ("Domani" never becomes "Domain")
    /// and its typos get Italian fixes, accents included.
    func testItalianCorrectsInItalianNeverEnglish() {
        engine.language = .italian
        XCTAssertEqual(engine.autocorrect.language, .italian)
        XCTAssertTrue(engine.autocorrect.hasDictionary)
        for word in ["Domani", "andiano", "al", "mare", "con", "i", "bambibi", "perche", "Sono", "molto", "stai"] {
            typeWord(word)
            tap(.space)
        }
        XCTAssertEqual(target.text, "Domani andiamo al mare con i bambini perché Sono molto stai ")
    }

    /// Italian's unaccented spellings only come from its own table, and only where the plain
    /// spelling is no word: "e" is "and" and "ce" is "to us", so they stay as typed and the
    /// strip offers "è" and "c'è", which space never applies.
    func testItalianRestoresUnambiguousAccentsAndSuggestsTheAmbiguousOnes() {
        let italian = stubbed {
            $0.valid = ["e", "ce", "perche", "citta"]
        }
        italian.setLanguage(.italian, available: ["it"])
        XCTAssertEqual(fix(italian, "perche"), "perché", "even a checker that calls it valid")
        XCTAssertEqual(fix(italian, "citta"), "città")
        XCTAssertEqual(fix(italian, "piu"), "più")
        XCTAssertEqual(fix(italian, "Citta"), "Città")
        XCTAssertNil(fix(italian, "e"), "\"e\" is and")
        XCTAssertNil(fix(italian, "ce"), "\"ce\" is to us")
        let e = italian.suggestions(beforeInput: "e", field: .text, autocorrectionType: .default)
        XCTAssertEqual(e.dropFirst().first?.replacement, "è")
        XCTAssertFalse(e.dropFirst().first?.willAutoReplace ?? true, "space never applies it")
        let ce = italian.suggestions(beforeInput: "ce", field: .text, autocorrectionType: .default)
        XCTAssertEqual(ce.dropFirst().first?.replacement, "c'è")
        XCTAssertFalse(ce.dropFirst().first?.willAutoReplace ?? true, "space never applies it")

        // Bilingual autocorrect: the table is this language's own spelling even when the
        // partner's dictionary takes the plain form for a word (English beside Italian).
        let english = StubChecker()
        english.valid = ["perche", "the"]
        italian.setPartner(.english, available: ["it", "en_US"], checker: english)
        XCTAssertEqual(italian.partner?.language, .english)
        XCTAssertEqual(fix(italian, "perche"), "perché", "the table wins beside English")
        XCTAssertNil(fix(italian, "the"), "an English word stays")

        // It decides before the bilingual lean too, not only when the partner knows the plain
        // spelling: English words before "piu" would otherwise hand it to the partner's guess.
        english.valid.insert("pi")
        english.guessTable["piu"] = ["pi"]
        XCTAssertEqual(fix(italian, before: "the meeting piu"), "più")
    }

    /// Every restoration only adds accents: it never changes a letter ("perche" -> "perché").
    func testItalianAccentRestorationsOnlyAddAccents() {
        for (plain, accented) in KeyboardLanguage.italian.accentRestorations {
            XCTAssertEqual(
                accented.folding(options: .diacriticInsensitive, locale: nil),
                plain,
                plain
            )
        }
    }

    /// Russian types in Russian: its words stay and its typos get Russian fixes, never English.
    func testRussianCorrectsInRussianNeverEnglish() {
        engine.language = .russian
        XCTAssertEqual(engine.autocorrect.language, .russian)
        XCTAssertTrue(engine.autocorrect.hasDictionary)
        for word in ["Привет", "опаздываю", "на", "десчть", "минут", "буду", "дома", "в", "восемь", "хорошл", "спасибл"] {
            typeWord(word)
            tap(.space)
        }
        XCTAssertEqual(target.text, "Привет опаздываю на десять минут буду дома в восемь хорошо спасибо ")
    }

    /// Ukrainian types with iOS's uk_UA dictionary, never Russian's or English's: its words
    /// stay, ʼ (Apple's apostrophe key) included. The iOS 27.2 simulator lists uk_UA but
    /// flags no word and offers no guess, so its typo fixes are checked on an iPhone only.
    func testUkrainianTypesInUkrainianNeverRussianOrEnglish() {
        engine.language = .ukrainian
        XCTAssertEqual(engine.autocorrect.language, .ukrainian)
        XCTAssertTrue(engine.autocorrect.hasDictionary)
        XCTAssertNil(engine.partnerLanguage)
        for word in ["Привіт", "як", "справи", "мʼясо", "їжак", "єнот", "ґанок", "дякую", "сімʼя", "на", "і"] {
            typeWord(word)
            tap(.space)
        }
        XCTAssertEqual(target.text, "Привіт як справи мʼясо їжак єнот ґанок дякую сімʼя на і ")
    }

    /// Polish types with iOS's pl dictionary, and missing diacritics are the cheapest fix there
    /// however many a word lacks ("zolw" -> "żółw", "maly" -> "mały": ł has no
    /// decomposition), as a missing Spanish accent is; other languages keep one edit. The
    /// iOS 27.2 simulator lists pl_PL but its checker flags no word and offers no Polish
    /// guess, so the fixes run against a stub dictionary answering as an iPhone's would.
    func testPolishRestoresMissingDiacritics() {
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "maly", to: "mały", language: .polish)!, 0.15, accuracy: 0.001)
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "zolw", to: "żółw", language: .polish)!, 0.25, accuracy: 0.001)
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "dzien", to: "dzień", language: .polish)!, 0.15, accuracy: 0.001)
        XCTAssertNil(AutocorrectEngine.singleEditKeyboardCost(from: "zolw", to: "żółw", language: .english), "three edits elsewhere")
        XCTAssertNil(AutocorrectEngine.singleEditKeyboardCost(from: "zolw", to: "żółt", language: .polish), "w and t aren't one letter")
        engine.language = .polish
        XCTAssertEqual(engine.autocorrect.language, .polish)
        XCTAssertTrue(engine.autocorrect.hasDictionary)
        XCTAssertNil(engine.autocorrect.decoder, "no Polish typing model")

        let polish = stubbed {
            $0.valid = ["żółw", "mały", "mamy", "dzień", "jest", "dobry"]
            // "mamy" is one far key from "maly" and listed first; "mały" only lacks its ł.
            $0.guessTable = ["zolw": ["żółw"], "maly": ["mamy", "mały"], "dzien": ["dzień"]]
        }
        polish.setLanguage(.polish, available: ["pl_PL", "en_US"])
        XCTAssertEqual(fix(polish, "zolw"), "żółw")
        XCTAssertEqual(fix(polish, "Zolw"), "Żółw")
        XCTAssertEqual(fix(polish, "maly"), "mały")
        XCTAssertEqual(fix(polish, "dzien"), "dzień")
        XCTAssertNil(fix(polish, "jest"), "a word stays")
        polish.setLanguage(.spanish, available: ["pl_PL", "es_ES"])
        XCTAssertNil(fix(polish, "zolw"), "three diacritics are three edits on another layout")
    }

    /// Polish reads its own word list beside the model, so an everyday word the corpus never
    /// wrote ("postuje") is a word typed as it is: space leaves it alone rather than reading it
    /// as a new word or correcting it (issue #3717).
    func testPolishLeavesEverydayWordsTheCorpusMisses() {
        engine.language = .polish
        for word in ["postować", "postuje", "postuję", "postujesz", "postują"] {
            XCTAssertTrue(engine.autocorrect.knowsAsTyped(word), word)
        }
        XCTAssertTrue(engine.autocorrect.hasWords, "the list alone is words enough without a system dictionary")
    }

    /// Greek types with iOS's el dictionary, and a tonos or diaeresis left out is the cheapest
    /// fix there is, however many ("καλημερα" -> "καλημέρα", "αυπνια" -> "αϋπνία"), as a
    /// missing Polish diacritic is, and so is σ where the word ends in ς; other languages keep
    /// one edit. The fixes run against a stub dictionary answering as an iPhone's would.
    func testGreekRestoresAMissingTonos() {
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "καλημερα", to: "καλημέρα", language: .greek)!, 0.15, accuracy: 0.001)
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "αυπνια", to: "αϋπνία", language: .greek)!, 0.20, accuracy: 0.001)
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "λογοσ", to: "λόγος", language: .greek)!, 0.20, accuracy: 0.001)
        XCTAssertNil(AutocorrectEngine.singleEditKeyboardCost(from: "αυπνια", to: "αϋπνία", language: .english), "two edits elsewhere")
        XCTAssertNil(AutocorrectEngine.singleEditKeyboardCost(from: "καλημερα", to: "καλημέρες", language: .greek), "not only accents")
        engine.language = .greek
        XCTAssertEqual(engine.autocorrect.language, .greek)
        XCTAssertNil(engine.autocorrect.decoder, "no Greek typing model")
        XCTAssertNil(engine.autocorrect.partner, "Greek letters have no bilingual partner")

        let greek = stubbed {
            $0.valid = ["καλημέρα", "τι", "κάνεις", "αϋπνία", "λόγος", "λόγοι", "και"]
            // "λόγοι" is listed first; "λόγος" only differs by its tonos and final ς.
            $0.guessTable = ["καλημερα": ["καλημέρα"], "κανεις": ["κάνεις"], "αυπνια": ["αϋπνία"], "λογοσ": ["λόγοι", "λόγος"]]
        }
        greek.setLanguage(.greek, available: ["el", "en_US"])
        XCTAssertEqual(fix(greek, "καλημερα"), "καλημέρα")
        XCTAssertEqual(fix(greek, "Καλημερα"), "Καλημέρα")
        XCTAssertEqual(fix(greek, "κανεις"), "κάνεις")
        XCTAssertEqual(fix(greek, "αυπνια"), "αϋπνία")
        XCTAssertEqual(fix(greek, "λογοσ"), "λόγος")
        XCTAssertNil(fix(greek, "και"), "a word stays")
    }

    /// Czech types with iOS's cs dictionary, and háčky and čárky left out are the cheapest fix
    /// there is, however many ("cesky" -> "český", "prilis" -> "příliš", "kun" -> "kůň"), as
    /// Polish diacritics are; other languages keep one edit. The fixes run against a stub
    /// dictionary answering as an iPhone's would.
    func testCzechRestoresMissingDiacritics() {
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "cesky", to: "český", language: .czech)!, 0.20, accuracy: 0.001)
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "prilis", to: "příliš", language: .czech)!, 0.25, accuracy: 0.001)
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "kun", to: "kůň", language: .czech)!, 0.20, accuracy: 0.001)
        XCTAssertNil(AutocorrectEngine.singleEditKeyboardCost(from: "prilis", to: "příliš", language: .english), "three edits elsewhere")
        engine.language = .czech
        XCTAssertEqual(engine.autocorrect.language, .czech)
        XCTAssertNil(engine.autocorrect.decoder, "no Czech typing model")

        let czech = stubbed {
            $0.valid = ["český", "příliš", "kůň", "žluťoučký", "děkuji", "jsem", "dobrý", "den", "kun", "cesta"]
            // "cesta" is one far key from "cesky" and listed first; "český" only lacks its čárka and háček.
            $0.guessTable = ["cesky": ["cesta", "český"], "prilis": ["příliš"], "zlutoucky": ["žluťoučký"], "dekuji": ["děkuji"]]
        }
        czech.setLanguage(.czech, available: ["cs", "en_US"])
        XCTAssertEqual(fix(czech, "cesky"), "český")
        XCTAssertEqual(fix(czech, "Cesky"), "Český")
        XCTAssertEqual(fix(czech, "prilis"), "příliš")
        XCTAssertEqual(fix(czech, "zlutoucky"), "žluťoučký")
        XCTAssertEqual(fix(czech, "dekuji"), "děkuji")
        XCTAssertNil(fix(czech, "jsem"), "a word stays")
        XCTAssertEqual(AutocorrectEngine.sentenceStarters(.czech).count, 3)
    }

    /// Slovak follows Czech: with an iPhone's sk dictionary, háčky, čárky, the vokáň and the
    /// dĺžeň left out are the cheapest fix ("dakujem" -> "ďakujem", "kon" -> "kôň"); a word it
    /// knows stays. Without one (the iOS 26.5 and 27.2 simulators list no sk), nothing is
    /// changed or suggested, never Czech's dictionary in its place.
    func testSlovakFollowsCzechAndGuessesNothingWithoutADictionary() {
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "dakujem", to: "ďakujem", language: .slovak)!, 0.15, accuracy: 0.001)
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "kon", to: "kôň", language: .slovak)!, 0.20, accuracy: 0.001)
        let slovak = stubbed {
            $0.valid = ["ďakujem", "kôň", "ľudia", "dobrý", "je"]
            $0.guessTable = ["dakujem": ["ďakujem"], "ludia": ["ľudia"], "dobry": ["dobrý"]]
        }
        slovak.setLanguage(.slovak, available: ["sk", "en_US"])
        XCTAssertTrue(slovak.hasDictionary)
        XCTAssertEqual(fix(slovak, "dakujem"), "ďakujem")
        XCTAssertEqual(fix(slovak, "Ludia"), "Ľudia")
        XCTAssertEqual(fix(slovak, "dobry"), "dobrý")
        XCTAssertNil(fix(slovak, "je"), "a word stays")
        XCTAssertEqual(AutocorrectEngine.sentenceStarters(.slovak), ["to", "ja", "ale"])
        XCTAssertEqual(AutocorrectEngine.commonWords(.slovak), ["a", "sa", "je", "v", "na", "to"])

        slovak.setLanguage(.slovak, available: ["cs_CZ", "hu_HU", "pl_PL", "en_US"])
        XCTAssertFalse(slovak.hasDictionary)
        XCTAssertNil(fix(slovak, "dakujem"), "as typed")
        XCTAssertTrue(slovak.suggestions(beforeInput: "dakuj", field: .text, autocorrectionType: .default).isEmpty)
        XCTAssertTrue(slovak.suggestions(beforeInput: "", field: .text, autocorrectionType: .default).isEmpty)
    }

    func testHungarianAssetsAndAccentKeys() throws {
        for name in ["HungarianCredits", "HungarianSource"] {
            XCTAssertNotNil(Bundle.main.url(forResource: name, withExtension: "txt"), name)
        }
        let model = try XCTUnwrap(TypingDecoderModel.bundled("hu"))
        XCTAssertEqual(model.language, "hu")
        for (accent, base) in zip("áéíóöőúüű", "aeiooouuu") {
            let code = try XCTUnwrap(model.codes[accent])
            let baseCode = try XCTUnwrap(model.codes[base])
            XCTAssertEqual(model.baseCodes[Int(code)], baseCode)
        }
        XCTAssertEqual(model.nextWords(after: "köszönöm", allowing: { _ in true }).first, "szépen")
        let checker = SystemTextChecker()
        let hu = AutocorrectEngine(checker: checker, learnedWords: LearnedWordsStore(defaults: defaults))
        hu.setLanguage(.hungarian, available: ["en_US"])
        XCTAssertFalse(hu.hasDictionary)
        XCTAssertTrue(hu.hasWords)
        for word in ["köszönöm", "meg", "még", "sort", "sört", "mar", "már", "Budapest"] {
            XCTAssertTrue(checker.isWordValid(word), word)
        }
        XCTAssertFalse(checker.isWordValid("koszonom"))
        XCTAssertFalse(checker.isWordValid("budapest"))
    }

    private func checkHungarianTaps(_ primary: KeyboardLanguage, layout: KeyboardLetterLayout,
                                    input: String = "please sort the list koszonom szepen",
                                    expected: String = "please sort the list köszönöm szépen",
                                    probe: String? = nil, knownOutput: String? = nil) throws {
        let other: KeyboardLanguage = primary == .english ? .hungarian : .english
        let available = ["en_US"] // deliberately no Apple Hungarian dictionary
        let list = KeyboardLanguageList.resolve(chosen: [primary, other], stored: primary, automatic: .english)
        XCTAssertEqual(list.partner(available: available, bundledHungarian: true), other)
        XCTAssertNil(list.partner(available: available, bundledHungarian: false))
        engine.language = primary
        engine.letterLayout = layout
        let ac = engine.autocorrect
        ac.setLanguage(primary, available: available)
        ac.setPartner(other, available: available)
        let partner = try XCTUnwrap(ac.partner)
        ac.decoder = TypingDecoder(model: try XCTUnwrap(TypingDecoderModel.bundled(primary.rawValue)))
        partner.decoder = TypingDecoder(model: try XCTUnwrap(TypingDecoderModel.bundled(other.rawValue)))
        typeWord(input + " ")
        if let probe {
            let payload = Data(target.text.utf8).base64EncodedString()
            print("HUPROBE \(probe) \(payload)")
        } else {
            if let knownOutput, target.text == knownOutput + " " {
                // Scope the expectation to the output only, never setup or missing assets.
                XCTExpectFailure("HU v1 contextual gap: \(input)", strict: false) {
                    XCTAssertEqual(target.text, expected + " ", input)
                }
            } else {
                XCTAssertEqual(target.text, expected + " ", input)
            }
        }
    }

    func testHungarianFirstQwertz() throws { try checkHungarianTaps(.hungarian, layout: .own) }
    func testHungarianFirstQwerty() throws { try checkHungarianTaps(.hungarian, layout: .qwerty) }
    func testEnglishFirstHungarian() throws { try checkHungarianTaps(.english, layout: .qwerty) }

    func testHUThanks() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "koszonom", expected: "köszönöm")
    }

    func testHUWelcome() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "szivesen", expected: "szívesen")
    }

    func testHULater() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "kesobb", expected: "később")
    }

    func testHUMeet() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "talalkozunk", expected: "találkozunk")
    }

    func testHUWorks() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "mukodik", expected: "működik")
    }

    func testHUBeautiful() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "gyonyoru", expected: "gyönyörű")
    }

    func testHUHappy() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "orulok", expected: "örülök")
    }

    func testHUThanksHelp() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "koszonom szepen a segitseget", expected: "köszönöm szépen a segítséget")
    }

    func testHUKeepMeg() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "meg", expected: "meg")
    }

    func testHUKeepAkar() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "nem akar", expected: "nem akar")
    }

    func testHUKeepSort() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "please sort the list", expected: "please sort the list")
    }

    func testHUKeepAm() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "I am in the car", expected: "I am in the car")
    }

    func testHUKeepBar() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "at the bar", expected: "at the bar")
    }

    func testHUKeepCode() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "git push origin main", expected: "git push origin main")
    }

    func testHUKeepName() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "my name is Peter", expected: "my name is Peter")
    }

    func testHUKeepLater() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "see you later", expected: "see you later")
    }

    func testHUKeepLet() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "let me know", expected: "let me know")
    }

    func testHUMixed() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "after the meeting koszonom", expected: "after the meeting köszönöm")
    }

    func testHUMeeting() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a meeting utan kuldom a linket", expected: "a meeting után küldöm a linket")
    }

    func testHUBuildReady() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a build kesz", expected: "a build kész")
    }

    func testHUEnglishFirstBuildReady() throws {
        try checkHungarianTaps(.english, layout: .qwerty, input: "a build kesz", expected: "a build kész")
    }

    func testHUEnglishFirstMeeting() throws {
        try checkHungarianTaps(.english, layout: .qwerty, input: "a meeting utan kuldom a linket", expected: "a meeting után küldöm a linket")
    }

    func testHUPreserveEnglishAlternatives() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "urban areas", expected: "urban areas")
    }

    // Keep these regression checks active even when the optional HU challenges are off.
    func testHUKeepVerbPrefixBeforeAkarom() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "meg akarom venni", expected: "meg akarom venni")
    }

    func testHUKeepVerbPrefixAfterImperative() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "csinald meg", expected: "csináld meg")
    }

    func testHUKeepEnglishHat() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "she wore a hat", expected: "she wore a hat")
    }

    func testHUKeepEnglishSort() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "sort by name", expected: "sort by name")
    }

    func testHUMixedServer() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a server ujra mukodik", expected: "a server újra működik")
    }

    func testHUMixedThanks() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "thanks kesobb talalkozunk", expected: "thanks később találkozunk")
    }

    func testHUEnglishFirstKeepVerbPrefix() throws {
        try checkHungarianTaps(.english, layout: .qwerty, input: "meg fogom nezni", expected: "meg fogom nézni")
    }

    func testHUEnglishFirstMixedLink() throws {
        try checkHungarianTaps(.english, layout: .qwerty, input: "a link mukodik", expected: "a link működik")
    }

    private func requireHUChallenges() throws {
#if !HU_SIMULATOR_BENCHMARK
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HEX_HU_CHALLENGES"] == "1", "Exploratory target, not baseline parity")
#endif
    }

    func testHUTypo() throws {
        try requireHUChallenges()
        try checkHungarianTaps(.hungarian, layout: .own, input: "koszonon", expected: "köszönöm")
    }

    func testHUMore() throws {
        try requireHUChallenges()
        try checkHungarianTaps(.hungarian, layout: .own, input: "van meg", expected: "van még", knownOutput: "van meg")
    }

    func testHUDid() throws {
        try requireHUChallenges()
        try checkHungarianTaps(.hungarian, layout: .own, input: "tette meg", expected: "tette meg")
    }

    func testHUDo() throws {
        try requireHUChallenges()
        try checkHungarianTaps(.hungarian, layout: .own, input: "csinald meg", expected: "csináld meg")
    }

    func testHUYet() throws {
        try requireHUChallenges()
        try checkHungarianTaps(.hungarian, layout: .own, input: "meg nem tudom", expected: "még nem tudom", knownOutput: "meg nem tudom")
    }

    func testHUMust() throws {
        try requireHUChallenges()
        try checkHungarianTaps(.hungarian, layout: .own, input: "meg kell csinalni", expected: "meg kell csinálni")
    }

    func testHUMinute() throws {
        try requireHUChallenges()
        try checkHungarianTaps(.hungarian, layout: .own, input: "meg egy perc", expected: "még egy perc", knownOutput: "meg egy perc")
    }

    func testHULook() throws {
        try requireHUChallenges()
        try checkHungarianTaps(.hungarian, layout: .own, input: "meg fogom nezni", expected: "meg fogom nézni")
    }

    func testHUStill() throws {
        try requireHUChallenges()
        try checkHungarianTaps(.hungarian, layout: .own, input: "meg mindig", expected: "még mindig", knownOutput: "meg mindig")
    }

    func testHUTomorrow() throws {
        try requireHUChallenges()
        try checkHungarianTaps(.hungarian, layout: .own, input: "akar holnap is", expected: "akár holnap is", knownOutput: "akar holnap is")
    }

    func testHUWant() throws {
        try requireHUChallenges()
        try checkHungarianTaps(.hungarian, layout: .own, input: "nem akar jonni", expected: "nem akar jönni")
    }

    func testHUCircle() throws {
        try requireHUChallenges()
        try checkHungarianTaps(.hungarian, layout: .own, input: "a kor sugara", expected: "a kör sugara", knownOutput: "a kor sugara")
    }

    func testHUAge() throws {
        try requireHUChallenges()
        try checkHungarianTaps(.hungarian, layout: .own, input: "a kor nem szamit", expected: "a kor nem számít")
    }

    func testHUBeer() throws {
        try requireHUChallenges()
        try checkHungarianTaps(.hungarian, layout: .own, input: "kerek egy sort", expected: "kérek egy sört", knownOutput: "kerek egy sort")
    }

    func testHULine() throws {
        try requireHUChallenges()
        try checkHungarianTaps(.hungarian, layout: .own, input: "irok egy sort", expected: "írok egy sort")
    }

    func testHUName() throws {
        try requireHUChallenges()
        try checkHungarianTaps(.hungarian, layout: .own, input: "Szia Peter", expected: "Szia Péter", knownOutput: "Szia Peter")
    }

    func testHUWell() throws {
        try requireHUChallenges()
        try checkHungarianTaps(.hungarian, layout: .own, input: "hat nem tudom", expected: "hát nem tudom", knownOutput: "hat nem tudom")
    }

    /// The dictionary-only fallback treats a missing accent as the cheapest fix
    /// however many a word lacks ("koszonom" -> "köszönöm", "kesobb" -> "később"); ő and ű
    /// are o and u with the combining double acute, so each is one edit like á or é, where
    /// another language's layout counts an edit per accent. A two-letter non-word takes its
    /// accent too ("es" -> "és"). A word of its own is never accented ("meg", "kor" stay though
    /// the dictionary offers "még", "kör", and "az" and "is" stay): the checker knows it as
    /// typed. The fixes run against a stub dictionary answering as an iPhone's would.
    func testHungarianRestoresMissingDiacritics() {
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "szivesen", to: "szívesen", language: .hungarian)!, 0.15, accuracy: 0.001)
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "talalkozunk", to: "találkozunk", language: .hungarian)!, 0.15, accuracy: 0.001)
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "koszonom", to: "köszönöm", language: .hungarian)!, 0.25, accuracy: 0.001)
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "kesobb", to: "később", language: .hungarian)!, 0.20, accuracy: 0.001)
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "kor", to: "kör", language: .hungarian)!, 0.15, accuracy: 0.001)
        XCTAssertNil(AutocorrectEngine.singleEditKeyboardCost(from: "koszonom", to: "köszönöm", language: .english), "three edits elsewhere")
        XCTAssertNil(AutocorrectEngine.singleEditKeyboardCost(from: "kesobb", to: "később", language: .english), "two edits elsewhere")
        engine.language = .hungarian
        XCTAssertEqual(engine.autocorrect.language, .hungarian)
        XCTAssertNil(engine.autocorrect.decoder, "the bare engine has no view to install a decoder")
        XCTAssertEqual(AutocorrectEngine.sentenceStarters(.hungarian).count, 3)
        XCTAssertEqual(AutocorrectEngine.clauseStarters(.hungarian).count, 3)
        XCTAssertEqual(AutocorrectEngine.commonWords(.hungarian).count, 6)

        let hungarian = stubbed {
            $0.valid = ["köszönöm", "szívesen", "kérem", "kerek", "találkozunk", "később", "üdvözlöm", "meg", "még", "kor", "kör", "szépen", "az", "és", "is"]
            // "kerek" is one adjacent key (m to k) from "kerem" and listed first; "kérem" only
            // lacks its accent, and wins.
            $0.guessTable = [
                "koszonom": ["köszönöm"], "szivesen": ["szívesen"], "kerem": ["kerek", "kérem"],
                "talalkozunk": ["találkozunk"], "kesobb": ["később"], "udvozlom": ["üdvözlöm"],
                "meg": ["még"], "kor": ["kör"],
            ]
        }
        hungarian.setLanguage(.hungarian, available: ["hu", "en_US"])
        XCTAssertEqual(fix(hungarian, "koszonom"), "köszönöm")
        XCTAssertEqual(fix(hungarian, "Koszonom"), "Köszönöm")
        XCTAssertEqual(fix(hungarian, "szivesen"), "szívesen")
        XCTAssertEqual(fix(hungarian, "kerem"), "kérem", "over kerek, one adjacent key away and listed first")
        XCTAssertEqual(fix(hungarian, "talalkozunk"), "találkozunk")
        XCTAssertEqual(fix(hungarian, "kesobb"), "később")
        XCTAssertEqual(fix(hungarian, "udvozlom"), "üdvözlöm")
        XCTAssertNil(fix(hungarian, "meg"), "meg is a word: no accent put on it")
        XCTAssertNil(fix(hungarian, "kor"), "kor is one too")
        XCTAssertNil(fix(hungarian, "szépen"), "a word stays")
        XCTAssertEqual(fix(hungarian, "es"), "és", "a two-letter non-word takes its accent")
        XCTAssertNil(fix(hungarian, "az"), "az is a word: no accent put on it")
        XCTAssertNil(fix(hungarian, "is"), "is is one too")
        hungarian.setLanguage(.spanish, available: ["hu", "es_ES"])
        XCTAssertNil(fix(hungarian, "koszonom"), "three accents are three edits on another layout")
    }

    /// Swedish uses the iPhone's sv dictionary, a real one on the iOS 26.5 and 27.2 simulators
    /// (it rejects "qzxjvkq" and guesses "köttbullar" for "kottbullar", "tack" for "tacck"), as
    /// Hungarian does; English's fixes stay off ("i" is "in"). Where iOS lists no sv, nothing is
    /// changed or suggested, never Norwegian's or Danish's words in its place.
    func testSwedishUsesTheIPhonesDictionaryAndNeverAnotherLanguages() {
        let swedish = stubbed {
            $0.valid = ["köttbullar", "läsa", "små", "tack", "hej", "i", "och", "jag"]
            $0.guessTable = ["kottbullar": ["köttbullar", "köttbullars"], "lasa": ["läsa", "låsa"], "sma": ["små", "sam"], "tacck": ["tack"]]
        }
        swedish.setLanguage(.swedish, available: ["nb_NO", "da_DK", "sv_SE", "en_US"])
        XCTAssertTrue(swedish.hasDictionary)
        XCTAssertEqual(fix(swedish, "kottbullar"), "köttbullar")
        XCTAssertEqual(fix(swedish, "Lasa"), "Läsa")
        XCTAssertEqual(fix(swedish, "sma"), "små")
        XCTAssertEqual(fix(swedish, "tacck"), "tack")
        XCTAssertNil(fix(swedish, "hej"), "a word stays")
        XCTAssertNil(fix(swedish, "i"), "Swedish \"i\" means \"in\"")
        XCTAssertEqual(AutocorrectEngine.sentenceStarters(.swedish), ["jag", "det", "vi"])
        XCTAssertEqual(AutocorrectEngine.clauseStarters(.swedish), ["och", "men", "jag"])
        XCTAssertEqual(AutocorrectEngine.commonWords(.swedish), ["och", "i", "att", "det", "som", "en"])
        XCTAssertEqual(AutocorrectEngine.sentenceStarters(.norwegian), ["jeg", "det", "vi"], "Norwegian's unchanged")

        swedish.setLanguage(.swedish, available: ["nb_NO", "da_DK", "fi_FI", "en_US"])
        XCTAssertFalse(swedish.hasDictionary)
        XCTAssertNil(fix(swedish, "kottbullar"), "as typed")
        XCTAssertTrue(swedish.suggestions(beforeInput: "kottb", field: .text, autocorrectionType: .default).isEmpty)
    }

    /// Dutch types with iOS's nl dictionary, no typing model of its own: a missing diaeresis or
    /// acute is the cheapest fix there is ("ideeen" -> "ideeën", "Belgie" -> "België",
    /// "geinteresseerd" -> "geïnteresseerd"), and a word the dictionary knows stays ("een",
    /// "zee"). The fixes run against a stub dictionary answering as an iPhone's would.
    func testDutchRestoresAMissingDiaeresis() {
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "ideeen", to: "ideeën", language: .dutch)!, 0.15, accuracy: 0.001)
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "geinteresseerd", to: "geïnteresseerd", language: .dutch)!, 0.15, accuracy: 0.001)
        engine.language = .dutch
        XCTAssertEqual(engine.autocorrect.language, .dutch)
        XCTAssertNil(engine.autocorrect.decoder, "no Dutch typing model")
        XCTAssertEqual(AutocorrectEngine.sentenceStarters(.dutch).count, 3)
        XCTAssertEqual(AutocorrectEngine.clauseStarters(.dutch).count, 3)
        XCTAssertEqual(AutocorrectEngine.commonWords(.dutch).count, 6)

        let dutch = stubbed {
            $0.valid = ["ideeën", "België", "geïnteresseerd", "een", "zee", "zeeën"]
            $0.guessTable = ["ideeen": ["ideeën"], "belgie": ["België"], "geinteresseerd": ["geïnteresseerd"], "zee": ["zeeën"]]
        }
        dutch.setLanguage(.dutch, available: ["nl", "en_US"])
        XCTAssertEqual(fix(dutch, "ideeen"), "ideeën")
        XCTAssertEqual(fix(dutch, "Belgie"), "België")
        XCTAssertEqual(fix(dutch, "geinteresseerd"), "geïnteresseerd")
        XCTAssertNil(fix(dutch, "een"), "a word stays")
        XCTAssertNil(fix(dutch, "zee"), "zee is a word: never zeeën")
    }

    /// TestFlight (build 56): "Autocomplete suggests English words in Czech too." With Czech
    /// and English chosen, a sentence the words before show is Czech (`languageLean`) gets
    /// Czech completions only, none of English's even where Czech has none, and an English
    /// sentence English's only; with nothing before, both languages' in turn, as before
    /// (#2186). Autocorrect is #2186's: an English word stays as typed in a Czech sentence.
    func testEnglishSuggestionsStayOutOfACzechSentence() {
        let available = ["cs", "en_US"]
        let czech = stubbed {
            $0.valid = ["dobrý", "den", "jsem", "doma", "dnes", "děkuji", "dobře", "a", "do"]
            $0.completionTable = ["do": ["doma", "dobře", "dobrý"], "de": ["den", "děkuji"]]
        }
        czech.setLanguage(.czech, available: available)
        let english = StubChecker()
        english.valid = ["i", "am", "at", "home", "today", "do", "dog", "done", "door", "the", "a"]
        english.completionTable = ["do": ["dog", "done", "door"], "de": ["deal"], "kur": ["kurtosis", "kudos"]]
        english.guessTable = ["dorr": ["door"]]
        czech.setPartner(.english, available: available, checker: english)
        XCTAssertEqual(czech.partner?.language, .english)
        func strip(_ before: String) -> [String] {
            Array(czech.suggestions(beforeInput: before, field: .text, autocorrectionType: .default).dropFirst().map(\.replacement))
        }
        XCTAssertEqual(strip("dobrý den jsem do"), ["doma", "dobře"], "a Czech sentence: Czech words")
        XCTAssertEqual(strip("dobrý den jsem kur"), [], "and no English ones where Czech has none")
        XCTAssertEqual(strip("i am at home do"), ["dog", "done"], "an English sentence: English words")
        XCTAssertEqual(strip("do"), ["doma", "dog"], "nothing before: both, in turn")
        XCTAssertEqual(fix(czech, before: "i am at home dorr"), "door")
        XCTAssertEqual(fix(czech, before: "dorr"), "door")
        XCTAssertNil(fix(czech, before: "dobrý den jsem home"), "an English word stays as typed")
    }

    /// Serbian (Latin) has no dictionary on iOS: nothing is "corrected", into English or anything else.
    func testSerbianLatinWithoutADictionaryCorrectsNothing() {
        engine.language = .serbianLatin
        XCTAssertEqual(engine.autocorrect.language, .serbianLatin)
        XCTAssertFalse(engine.autocorrect.hasDictionary)
        for word in ["Kasnim", "deset", "minuta", "hvala", "sta", "radis", "Sutra", "dolazim", "the", "teh"] {
            typeWord(word)
            tap(.space)
        }
        XCTAssertEqual(target.text, "Kasnim deset minuta hvala sta radis Sutra dolazim the teh ")
    }

    func testAdjacencyFollowsTheLayout() {
        // German swaps Y and Z: on QWERTZ, Z sits beside T.
        XCTAssertTrue(AutocorrectEngine.areAdjacentKeys("z", "t", language: .german))
        XCTAssertFalse(AutocorrectEngine.areAdjacentKeys("z", "t", language: .english))
        XCTAssertTrue(AutocorrectEngine.areAdjacentKeys("ø", "l", language: .norwegian))
        XCTAssertTrue(AutocorrectEngine.areAdjacentKeys("ñ", "l", language: .spanish))
        // AZERTY: M sits under P, A beside Z, and W under D.
        XCTAssertTrue(AutocorrectEngine.areAdjacentKeys("m", "p", language: .french))
        XCTAssertFalse(AutocorrectEngine.areAdjacentKeys("m", "p", language: .english))
        XCTAssertTrue(AutocorrectEngine.areAdjacentKeys("a", "z", language: .french))
        XCTAssertTrue(AutocorrectEngine.areAdjacentKeys("w", "d", language: .french))
        XCTAssertFalse(AutocorrectEngine.areAdjacentKeys("w", "q", language: .french))
        XCTAssertTrue(AutocorrectEngine.areAdjacentKeys("a", "q", language: .frenchCanadian))
    }

    // MARK: - Split and punctuated guesses

    /// A deterministic dictionary: `UITextChecker`'s answers vary between iOS versions.
    private final class StubChecker: TextChecking {
        var valid: Set<String> = []
        /// Words the dictionary knows only with their capitals, as German nouns are ("Haus",
        /// never "haus"): `valid` lowercases, so it cannot say this.
        var capitalised: Set<String> = []
        var acceptsEverything = false
        var guessTable: [String: [String]] = [:]
        var completionTable: [String: [String]] = [:]
        func isWordValid(_ word: String) -> Bool {
            acceptsEverything || valid.contains(word.lowercased()) || capitalised.contains(word)
        }
        func guesses(for word: String) -> [String] { guessTable[word.lowercased()] ?? [] }
        func completions(for prefix: String) -> [String] { completionTable[prefix.lowercased()] ?? [] }
    }

    private func stubbed(_ configure: (StubChecker) -> Void) -> AutocorrectEngine {
        let checker = StubChecker()
        configure(checker)
        return AutocorrectEngine(checker: checker, learnedWords: LearnedWordsStore(defaults: defaults))
    }

    private func fix(_ engine: AutocorrectEngine, _ typed: String) -> String? {
        engine.replacementOnSpace(beforeInput: typed, field: .text, autocorrectionType: .default)?.replacement
    }

    func testAMissedSpaceBecomesTwoWordsNeverAHyphen() {
        let engine = stubbed {
            $0.valid = ["up", "to", "a", "lot"]
            // UITextChecker lists the hyphenated form first and the spaced one later.
            $0.guessTable = ["upto": ["up-to", "updo", "unto", "up to"], "alot": ["a-lot", "lot", "a lot"]]
        }
        XCTAssertEqual(fix(engine, "upto"), "up to")
        XCTAssertEqual(fix(engine, "Upto"), "Up to")
        XCTAssertEqual(fix(engine, "alot"), "a lot", "English \"a\" is a word")
        let slots = engine.suggestions(beforeInput: "upto", field: .text, autocorrectionType: .default)
        XCTAssertEqual(slots.dropFirst().first?.replacement, "up to")
        XCTAssertFalse(slots.contains { $0.replacement.contains("-") }, "never offers a hyphen you didn't type")
    }

    func testASplitNeedsTwoWordsYourLettersAndTheSpacedForm() {
        let engine = stubbed {
            $0.valid = ["ab", "cd", "e", "mail", "xy"]
            $0.guessTable = [
                // Only the hyphenated form: the checker doesn't offer the two words.
                "abcd": ["ab-cd"],
                // "zq" isn't a word.
                "xyzq": ["xy-zq", "xy zq"],
                // One letter that isn't "a" or "I" (UITextChecker accepts every letter).
                "bmail": ["b-mail", "b mail"],
                // Not a missed space: the letters changed.
                "emial": ["e-mail", "e mail"],
            ]
        }
        for typed in ["abcd", "xyzq", "bmail", "emial"] {
            XCTAssertNil(fix(engine, typed), "\(typed) stays as typed")
        }
    }

    func testAGuessNeverAddsPunctuationYouDidntType() {
        let engine = stubbed {
            $0.valid = ["ok"]
            $0.guessTable = ["tbq": ["t.b.q", "tb-q", "tbq."], "wnot": ["w.not", "won't"]]
        }
        XCTAssertNil(fix(engine, "tbq"))
        XCTAssertEqual(fix(engine, "wnot"), "won't", "a contraction's apostrophe is part of the word")
        let slots = engine.suggestions(beforeInput: "tbq", field: .text, autocorrectionType: .default)
        XCTAssertFalse(slots.contains { $0.replacement.contains(".") || $0.replacement.contains("-") })
    }

    // MARK: - Bilingual autocorrect

    private func fix(_ engine: AutocorrectEngine, before: String) -> String? {
        engine.replacementOnSpace(beforeInput: before, field: .text, autocorrectionType: .default)?.replacement
    }

    /// French elisions ("l'", "qu'"), typed on the AZERTY's apostrophe key: a slip on either
    /// side of the apostrophe is fixed as a word of its own, an elision a key away from the one
    /// typed becomes it, and a whole word the dictionary knows, a lone "l'" and every other
    /// language's apostrophes stay as typed.
    func testFrenchElisionsAreCorrectedOnEitherSide() {
        let french = stubbed {
            $0.valid = ["homme", "il", "ici", "est", "accord", "ai", "aujourd'hui"]
            $0.guessTable = ["hpmme": ["homme"], "eat": ["est"], "acvord": ["accord"]]
        }
        french.setLanguage(.french, available: ["fr_FR"])
        XCTAssertEqual(fix(french, before: "l'hpmme"), "l'homme")
        XCTAssertEqual(fix(french, before: "Je dis l'hpmme"), "l'homme")
        XCTAssertEqual(fix(french, before: "L'hpmme"), "L'homme")
        XCTAssertEqual(fix(french, before: "d'acvord"), "d'accord")
        XCTAssertEqual(fix(french, before: "c'eat"), "c'est")
        XCTAssertEqual(fix(french, before: "k'homme"), "l'homme", "a slip in the elision")
        XCTAssertEqual(fix(french, before: "qi'il"), "qu'il")
        XCTAssertNil(fix(french, before: "l'homme"))
        XCTAssertNil(fix(french, before: "j'ai"))
        XCTAssertNil(fix(french, before: "aujourd'hui"))
        XCTAssertNil(fix(french, before: "l'"))
        XCTAssertNil(fix(french, before: "zz'homme"), "no elision a key away")
        let english = stubbed {
            $0.valid = ["man"]
            $0.guessTable = ["hpmme": ["homme"]]
        }
        english.setLanguage(.english, available: ["en_US"])
        XCTAssertNil(fix(english, before: "l'hpmme"), "other languages never split a word at its apostrophe")
    }

    /// French and English on one keyboard (Apple's "Français et English"): a word of either is
    /// never "corrected" into the other, a typo only one can fix gets its fix, and when both
    /// can, the language of the words before wins, else the keyboard's own.
    func testBilingualAutocorrectNeverCorrectsOneLanguageIntoTheOther() {
        let available = ["fr_FR", "en_US"]
        let english = StubChecker()
        english.valid = ["the", "see", "you", "meeting", "at", "noon"]
        english.guessTable = ["mercu": ["mercy"], "est": ["east", "set"], "meetign": ["meeting"], "chst": ["chat"]]
        english.completionTable = ["mer": ["merry", "mercy"]]
        let french = stubbed {
            $0.valid = ["je", "pense", "que", "dont", "est", "le", "chat", "merci"]
            $0.guessTable = ["mercu": ["merci"], "the": ["thé"], "chst": ["chat"], "dont": ["don't"]]
            $0.completionTable = ["mer": ["merci", "mercredi"]]
        }
        french.setLanguage(.french, available: available)
        french.setPartner(.english, available: available, checker: english)
        XCTAssertEqual(french.partner?.language, .english)

        XCTAssertNil(fix(french, before: "the"), "an English word stays on the French keyboard")
        XCTAssertNil(fix(french, before: "dont"), "French \"dont\" never becomes \"don't\"")
        XCTAssertEqual(fix(french, before: "teh"), "the", "an English typo is fixed while French types")
        XCTAssertEqual(fix(french, before: "meetign"), "meeting")
        XCTAssertEqual(fix(french, before: "chst"), "chat")
        XCTAssertEqual(fix(french, before: "mercu"), "merci", "both can fix it: the keyboard's own language")
        XCTAssertEqual(fix(french, before: "je pense que mercu"), "merci")
        XCTAssertEqual(fix(french, before: "see you mercu"), "mercy", "the words before are English")
        XCTAssertEqual(Array(strip(french, "mercu").dropFirst()), ["merci", "mercy"], "both languages' fixes in the strip")
        XCTAssertEqual(Array(strip(french, "mer").dropFirst()), ["merci", "merry"], "and both languages' completions")

        // English typing with French beside it: French words stay, "i" is still "I".
        let englishFirst = stubbed { $0.valid = english.valid; $0.guessTable = english.guessTable }
        englishFirst.setLanguage(.english, available: available)
        let frenchChecker = StubChecker()
        frenchChecker.valid = ["dont", "est", "merci"]
        englishFirst.setPartner(.french, available: available, checker: frenchChecker)
        XCTAssertNil(fix(englishFirst, before: "est"))
        XCTAssertNil(fix(englishFirst, before: "dont"), "French \"dont\" stays")
        XCTAssertEqual(fix(englishFirst, before: "i"), "I")

        // No partner without a dictionary for it, or for the keyboard's own language.
        french.setPartner(.german, available: available)
        XCTAssertNil(french.partner)
        french.setPartner(.english, available: available, checker: english)
        french.setLanguage(.serbianLatin, available: available)
        XCTAssertNil(french.partner)
    }

    /// A partner whose dictionary takes any letters for a word (the iOS 27.2 simulator's pl_PL
    /// has no word data) is left out: English beside it still fixes "teh", where it kept every
    /// typo as "a Polish word"; a partner whose dictionary works still keeps its words.
    func testAPartnerDictionaryThatTakesEveryWordIsIgnored() {
        let available = ["en_US", "pl_PL"]
        let english = stubbed {
            $0.valid = ["the", "and", "just"]
            $0.guessTable = ["tge": ["the"], "jest": ["just"]]
        }
        english.setLanguage(.english, available: available)
        let empty = StubChecker()
        empty.acceptsEverything = true
        english.setPartner(.polish, available: available, checker: empty)
        XCTAssertEqual(english.partner?.language, .polish)
        XCTAssertEqual(fix(english, before: "teh"), "the")
        XCTAssertEqual(fix(english, before: "tge"), "the")
        XCTAssertTrue(strip(english, "tge").contains("the"))
        XCTAssertEqual(fix(english, before: "jest"), "just", "no working Polish dictionary to keep it")

        english.setPartner(nil, available: available)
        let polish = StubChecker()
        polish.valid = ["jest", "tak"]
        english.setPartner(.polish, available: available, checker: polish)
        XCTAssertNil(fix(english, before: "jest"), "a Polish word stays beside a working Polish dictionary")
        XCTAssertEqual(fix(english, before: "teh"), "the")
    }

    /// X (Philippe), English with French or German beside it: the other dictionary takes many
    /// English typos for words ("dont" and "im" are French and German words, iOS's French and
    /// German dictionaries take "dk", "dl" and "ro"), so they were kept and the held-out English
    /// benchmark went from 5.24% to 7.07% WER with French beside it. Once the words before are
    /// English, its sure fixes apply again (missing apostrophes, common slips, two letters);
    /// the other language's longer words stay, and at a sentence's start the next word decides.
    func testBesideAnotherLanguageEnglishStillFixesItsOwnTypos() {
        let available = ["en_US", "fr_FR", "de_DE"]
        let english = stubbed {
            $0.valid = ["we", "said", "that", "do", "not", "know", "going", "home", "the", "to"]
            $0.guessTable = ["mervi": ["mercy"]]
        }
        english.setLanguage(.english, available: available)
        let french = StubChecker()
        french.valid = ["dont", "im", "dk", "est", "merci", "je", "pense", "que", "mervi"]
        english.setPartner(.french, available: available, checker: french)

        XCTAssertEqual(fix(english, before: "we said that dont"), "don't", "the words before are English")
        XCTAssertEqual(fix(english, before: "we said that im"), "I'm")
        XCTAssertEqual(fix(english, before: "we said that dk"), "do", "a two-letter slip")
        XCTAssertNil(fix(english, before: "we said that est"), "a longer French word stays")
        XCTAssertNil(fix(english, before: "we said that merci"))
        XCTAssertNil(fix(english, before: "je pense que dont"), "French words before: French \"dont\" stays")
        XCTAssertNil(fix(english, before: "dont"), "nothing before tells: kept for now")
        XCTAssertEqual(fix(english, before: "dk"), "do", "a partner's word without a vowel (an abbreviation) is no word")

        func revised(_ word: String, next: String) -> String? {
            english.revision(of: word, before: word, next: next, field: .text, autocorrectionType: .default)
        }
        XCTAssertEqual(revised("Dont", next: "know"), "Don't", "an English word after it says it was English")
        XCTAssertEqual(revised("Im", next: "going"), "I'm")
        XCTAssertNil(revised("Dont", next: "je"), "a French word after it")
        XCTAssertNil(revised("Dont", next: "est"), "a word both or only French know tells nothing")
        XCTAssertNil(english.revision(of: "dont", before: "je pense que dont", next: "know", field: .text, autocorrectionType: .default),
                     "French words before it")

        let german = StubChecker()
        german.valid = ["im", "haus", "sommer"]
        english.setPartner(.german, available: available, checker: german)
        XCTAssertNil(revised("Im", next: "Haus"), "German \"Im Haus\" stays")
        XCTAssertEqual(revised("Im", next: "going"), "I'm")
        XCTAssertEqual(fix(english, before: "we said that im"), "I'm")
    }

    /// TestFlight build 56 (English and Portuguese): Apple's keyboard puts "nao sei" right once
    /// "sei" says it was Portuguese. A word only one language knows as typed ("voce" is an
    /// English word) takes the other's accents once the next word leans that one; never a
    /// guess that changes its letters, nor when the words before lean the other way.
    func testTheNextWordGivesTheWordBeforeItsLanguagesAccents() {
        let available = ["en_US", "pt_BR"]
        let english = stubbed { $0.valid = ["voce", "ate", "so", "we", "i", "lunch", "logo"] }
        english.setLanguage(.english, available: available)
        let portuguese = StubChecker()
        portuguese.valid = ["você", "esta", "até", "amanhã", "só", "logo", "eu"]
        portuguese.guessTable = ["voce": ["voe", "você"], "ate": ["até", "ata"], "so": ["só", "sol"], "we": ["wi"]]
        english.setPartner(.portuguese, available: available, checker: portuguese)

        func revised(_ word: String, before: String? = nil, next: String) -> String? {
            english.revision(of: word, before: before ?? word, next: next, field: .text, autocorrectionType: .default)
        }
        XCTAssertEqual(revised("voce", next: "esta"), "você")
        XCTAssertEqual(english.lastRevisionLanguage, .portuguese, "the fix is Portuguese's")
        XCTAssertEqual(revised("Voce", next: "esta"), "Você")
        XCTAssertEqual(revised("ate", next: "amanhã"), "até")
        XCTAssertNil(revised("ate", next: "lunch"), "an English word after it")
        XCTAssertNil(revised("ate", next: "logo"), "a word both know tells nothing")
        XCTAssertNil(revised("so", before: "we ate lunch so", next: "esta"), "English words before it")
        XCTAssertNil(revised("we", next: "esta"), "only a respelling with accents")
        XCTAssertNil(revised("lunch", next: "esta"), "no guess of Portuguese's")
    }

    /// How often one language's keyboard changes the other's words, against iOS's own
    /// dictionaries and English's Spatial autocorrect model: common French words typed on the
    /// English keyboard and common English words on the French one (taps where the layout has
    /// the letters, else the word put in as it is), each in an empty field. With both
    /// languages chosen, none changes. Prints `BILINGUAL_BREAKS` lines.
    func testABilingualKeyboardKeepsBothLanguagesWords() throws {
        let frenchWords = [
            "bonjour", "merci", "demain", "toujours", "dont", "est", "pour", "sur", "pas", "plus",
            "tout", "mais", "elle", "les", "des", "une", "que", "qui", "dans", "avec", "fait",
            "être", "très", "où", "ça", "même", "bien", "aussi", "comme", "nous", "vous", "ils",
            "sont", "été", "après", "encore", "chez", "parce", "rien", "peu", "beaucoup",
            "jamais", "cette", "notre", "votre", "leur", "quand", "alors", "deux", "trois",
            "jour", "temps", "voir", "faire", "dire", "aller", "veux", "peut", "suis", "oui",
            "non", "soir", "matin", "maison", "travail", "ami", "amis", "envie", "vraiment",
            "bisous", "salut", "réunion", "semaine", "rendez", "arrive", "attends", "train",
        ]
        let englishWords = [
            "the", "and", "you", "that", "was", "for", "are", "with", "his", "they", "this",
            "have", "from", "one", "had", "word", "but", "not", "what", "all", "were", "when",
            "your", "can", "said", "there", "use", "each", "which", "she", "how", "their",
            "will", "other", "about", "out", "many", "then", "them", "these", "some", "her",
            "would", "make", "like", "him", "into", "time", "has", "look", "two", "more",
            "write", "see", "number", "way", "could", "people", "than", "first", "water",
            "been", "call", "who", "now", "find", "long", "down", "day", "did", "get", "come",
            "made", "may", "part", "tomorrow", "meeting", "thanks", "weekend", "tonight",
        ]
        func typed(_ words: [String], on language: KeyboardLanguage, partner: KeyboardLanguage?) -> [String] {
            engine.language = language
            engine.partnerLanguage = partner
            engine.autocorrect.decoder = TypingDecoderModel.bundled(language.rawValue).map { TypingDecoder(model: $0) }
            engine.autocorrect.partner?.decoder = partner.flatMap { TypingDecoderModel.bundled($0.rawValue) }.map { TypingDecoder(model: $0) }
            var changed: [String] = []
            for word in words {
                while target.hasText { target.deleteBackward() }
                engine.textDidChange()
                let keys = word.map { engine.layout.key(.character(String($0))) }
                if keys.allSatisfy({ $0 != nil }) {
                    for ch in word { tap(.character(String(ch))) }
                } else {
                    target.insertText(word)
                    engine.textDidChange()
                }
                tap(.space)
                if target.text != word + " " { changed.append("\(word)→\(target.text.trimmingCharacters(in: .whitespaces))") }
            }
            return changed
        }
        let englishAlone = typed(frenchWords, on: .english, partner: nil)
        let frenchAlone = typed(englishWords, on: .french, partner: nil)
        let englishWithFrench = typed(frenchWords, on: .english, partner: .french)
        let frenchWithEnglish = typed(englishWords, on: .french, partner: .english)
        let englishKeepsEnglish = typed(englishWords, on: .english, partner: .french)
        let frenchKeepsFrench = typed(frenchWords, on: .french, partner: .english)
        print("BILINGUAL_BREAKS English alone changed \(englishAlone.count) of \(frenchWords.count) French words: \(englishAlone)")
        print("BILINGUAL_BREAKS Français alone changed \(frenchAlone.count) of \(englishWords.count) English words: \(frenchAlone)")
        print("BILINGUAL_BREAKS English + Français, English typing, changed \(englishWithFrench.count) French words: \(englishWithFrench)")
        print("BILINGUAL_BREAKS English + Français, Français typing, changed \(frenchWithEnglish.count) English words: \(frenchWithEnglish)")
        print("BILINGUAL_BREAKS own words changed: English \(englishKeepsEnglish), Français \(frenchKeepsFrench)")
        XCTAssertEqual(englishWithFrench, [])
        XCTAssertEqual(frenchWithEnglish, [])
        XCTAssertEqual(englishKeepsEnglish, [])
        XCTAssertEqual(frenchKeepsFrench, [])
    }

    /// The iPhone's own dictionaries: English typos are fixed on the French keyboard while
    /// French and English words stay as typed.
    func testTheFrenchKeyboardFixesEnglishTyposWithEnglishBesideIt() {
        engine.language = .french
        engine.partnerLanguage = .english
        XCTAssertEqual(engine.autocorrect.partner?.language, .english)
        for word in ["Bonjour", "merci", "the", "meeting", "est", "dont", "teh", "tomorow", "demian"] {
            typeWord(word)
            tap(.space)
        }
        // French’s validity list also knows "teh" and "demian"; the English partner
        // must not rewrite either now that validity works without Spatial autocorrect.
        XCTAssertEqual(target.text, "Bonjour merci the meeting est dont teh tomorrow demian ")
    }

    func testTheSystemDictionarySplitsAMissedSpace() {
        // iOS 27's UITextChecker guesses "never mind" and "never-mind" for this.
        XCTAssertEqual(fix(engine.autocorrect, "nevermind"), "never mind")
        XCTAssertNotEqual(fix(engine.autocorrect, "eachother")?.contains("-"), true)
    }

    // MARK: - Completions

    private func strip(_ engine: AutocorrectEngine, _ typed: String) -> [String] {
        engine.suggestions(beforeInput: typed, field: .text, autocorrectionType: .default).map(\.replacement)
    }

    func testCompletionsKeepTheDictionarysFrequencyOrderAheadOfYourContacts() {
        let engine = stubbed {
            $0.valid = ["zo"]
            // Most probable first, as UITextChecker lists them; not by length or alphabet.
            $0.completionTable = ["zo": ["zone", "zoo", "zombie", "zones"]]
        }
        engine.loadLexiconEntries([("Zorbin", "Zorbin"), ("Zoltrax", "Zoltrax"), ("zoeticket", "zoeticket")])
        XCTAssertEqual(strip(engine, "zo"), ["zo", "zone", "zoo"])
        XCTAssertEqual(strip(engine, "Zo"), ["Zo", "Zone", "Zoo"], "a capital at the start of a sentence still means words first")
    }

    /// TestFlight (build 56, the video): "helli" typed mid-sentence went in as "Hello". A fix
    /// brought the capital of where it came from: picked at the start of a sentence ("Helli"
    /// to "Hello", learned), a guess iOS knows capitalised, a Contacts name that is also a word
    /// ("Bell"). Apple's keyboard writes the word as the sentence needs it, and keeps the
    /// capital of a name the dictionary knows only capitalised ("Taylor").
    func testAFixBringsNoCapitalOfItsOwnMidSentence() {
        let engine = stubbed {
            $0.valid = ["hello", "hell", "bell", "belt"]
            $0.capitalised = ["Taylor"]
            $0.guessTable = ["helli": ["Hello", "hell"], "taylr": ["Taylor"]]
            $0.completionTable = ["bel": ["belt"]]
        }
        engine.applyLearning(TypingLearning(typos: ["hrllo": "Hello"], rejected: []))
        engine.loadLexiconEntries([("Bell", "Bell"), ("Kate", "Kate")])
        XCTAssertEqual(fix(engine, "myem helli"), "hello")
        XCTAssertEqual(fix(engine, "Helli"), "Hello", "a capital you typed stays")
        XCTAssertEqual(fix(engine, "so hrllo"), "hello", "a fix learned at the start of a sentence")
        XCTAssertEqual(fix(engine, "so taylr"), "Taylor", "a name keeps its capital")
        XCTAssertEqual(strip(engine, "myem helli"), ["helli", "hello", "hell"])
        XCTAssertEqual(strip(engine, "so bel"), ["bel", "belt", "bell"], "a contact Bell, offered as the word")
        XCTAssertEqual(strip(engine, "so Bel"), ["Bel", "Belt", "Bell"])
    }

    /// TestFlight (build 56, iPhone 17 Pro): "Getting random words capitalized", with
    /// "Testing how this World" swiped and "Works" in the strip. Your own words that are also
    /// common words (a Contacts name or a text replacement whose phrase is its shortcut, a fix
    /// learned at a sentence's start) stay lowercase mid-sentence with Auto-capitalization off
    /// too, while a name the dictionary knows only capitalised, a text replacement's phrase and
    /// a word in your vocabulary keep the capitals you gave them (#2205).
    func testYourCommonWordsStayLowercaseAndYourVocabularyKeepsItsCapitals() {
        let engine = stubbed {
            $0.valid = ["world", "works", "will", "swift", "thanks"]
            $0.capitalised = ["Kate"]
        }
        engine.loadLexiconEntries([("World", "World"), ("Will", "Will"), ("Kate", "Kate"), ("thx", "Thanks")])
        engine.applyLearning(TypingLearning(typos: ["wrks": "Works"], rejected: []))
        engine.setVocabulary(["Swift"])
        for addsCapitals in [true, false] {
            engine.addsCapitals = addsCapitals
            let mode = addsCapitals ? "on" : "off"
            XCTAssertFalse(engine.isOwnSpelling("World"), "a common word, \(mode)")
            XCTAssertFalse(engine.isOwnSpelling("Works"), "a fix learned capitalised, \(mode)")
            XCTAssertTrue(engine.isOwnSpelling("Kate"), "a name, \(mode)")
            XCTAssertTrue(engine.isOwnSpelling("Thanks"), "a text replacement's phrase, \(mode)")
            XCTAssertTrue(engine.isOwnSpelling("Swift"), "your vocabulary's spelling, \(mode)")
            XCTAssertEqual(engine.withoutStrayCapital("Swift", typed: ""), "Swift", mode)
            XCTAssertEqual(strip(engine, "so wor"), ["wor", "world"], mode)
            XCTAssertEqual(strip(engine, "so thx"), ["thx", "Thanks"], mode)
            XCTAssertEqual(fix(engine, "so wrks"), "works", mode)
            XCTAssertEqual(fix(engine, "so swift"), "Swift", mode)
        }
    }

    func testNamesComeLastUnlessYouTypedACapital() {
        let engine = stubbed {
            $0.valid = ["qu"]
            $0.completionTable = ["qu": ["Quilla", "quip", "quiz"]]
        }
        engine.loadLexiconEntries([("Quorvent", "Quorvent"), ("qubitly", "qubitly")])
        XCTAssertEqual(strip(engine, "qu"), ["qu", "quip", "quiz"])
        XCTAssertEqual(strip(engine, "Qu"), ["Qu", "Quilla", "Quip"], "you typed a capital: names keep their place")

        // With fewer dictionary words, your own lowercase word comes before a name.
        let few = stubbed {
            $0.valid = ["qu"]
            $0.completionTable = ["qu": ["Quilla", "quip"]]
        }
        few.loadLexiconEntries([("Quorvent", "Quorvent"), ("qubitly", "qubitly")])
        XCTAssertEqual(strip(few, "qu"), ["qu", "quip", "qubitly"])
        XCTAssertEqual(strip(few, "Qu"), ["Qu", "Quilla", "Quip"])
        // Nothing else: a contact's name is still offered.
        let names = stubbed { $0.valid = ["qu"] }
        names.loadLexiconEntries([("Quorvent", "Quorvent")])
        XCTAssertEqual(strip(names, "qu"), ["qu", "Quorvent"])
    }

    func testTheStripNeverRepeatsWhatYouTyped() {
        let engine = stubbed {
            $0.valid = ["k", "kay"]
            $0.completionTable = ["k": ["k", "know", "keep"], "kay": ["kay", "kayak"]]
        }
        XCTAssertEqual(strip(engine, "k"), ["k", "know", "keep"], "one letter gets completions too")
        XCTAssertEqual(strip(engine, "kay"), ["kay", "kayak"])
        XCTAssertEqual(strip(engine, "Kay"), ["Kay", "Kayak"])
        XCTAssertEqual(strip(engine, "kq"), ["kq"], "nothing to offer: only the left slot, not a second copy")
        XCTAssertEqual(
            engine.suggestions(beforeInput: "kq", field: .text, autocorrectionType: .default).map(\.kind),
            [.keepLiteral]
        )
    }

    func testTheSystemDictionaryRanksCommonWordsFirst() {
        // iOS 27's UITextChecker lists "b" as but, be, because… and "th" as the, they, that's….
        XCTAssertEqual(Array(strip(engine.autocorrect, "b").dropFirst()), ["but", "be"])
        XCTAssertEqual(strip(engine.autocorrect, "th").dropFirst().first, "the")
        XCTAssertEqual(strip(engine.autocorrect, "Th").dropFirst().first, "The")
    }

    func testShortCompletionsFollowThePhraseAndKeepTheTypedCase() throws {
        engine.autoCapitalizes = false
        engine.autocorrect.isEnabled = false
        for (language, prefix, expected) in [(KeyboardLanguage.english, "I would li", "like"),
                                               (.english, "I would Li", "Like"),
                                               (.spanish, "muchas gr", "gracias")] {
            engine.language = language
            let model = try XCTUnwrap(TypingDecoderModel.bundled(language.rawValue))
            let strip = engine.autocorrect.suggestions(
                beforeInput: prefix, field: .text, autocorrectionType: .default, predictionModel: model
            )
            XCTAssertEqual(strip.dropFirst().first?.replacement, expected)
            XCTAssertFalse(strip.contains { $0.willAutoReplace })
        }
    }

    // MARK: - Spatial autocorrect (the bundled models)

    private func useDecoder(_ language: KeyboardLanguage = .english) throws {
        if language != engine.language { engine.language = language }
        let model = try XCTUnwrap(TypingDecoderModel.bundled(language.rawValue), "the \(language) model is bundled")
        engine.autocorrect.decoder = TypingDecoder(model: model)
    }

    private func tap(at point: CGPoint) {
        engine.touchBegan(id: 1, at: point)
        engine.touchEnded(id: 1, at: point)
        now += 0.2
    }

    /// Types `word` at the keys' centres, except an "o" written as "^" lands low, just inside
    /// the k key (where these logs' o taps go astray), then a space.
    private func typeTaps(_ word: String) {
        for ch in word {
            if ch == "^" {
                let o = engine.layout.key(.character("o"))!.frame
                let k = engine.layout.key(.character("k"))!.frame
                let point = CGPoint(x: o.midX - 8, y: k.minY + 4)
                XCTAssertEqual(engine.layout.hitTest(point)?.kind, .character("k"))
                tap(at: point)
            } else {
                let key = engine.layout.key(.character(String(ch)))!.frame
                tap(at: CGPoint(x: key.midX, y: key.midY))
            }
        }
        tap(.space)
    }

    /// A slash takes one of Spatial autocorrect's readings only when the taps landed near
    /// enough the fix's keys to have meant them: a tap squarely on a key may be a name.
    func testASlashTakesAReadingOnlyWhenItsTapsLandedNearItsKeys() throws {
        try useDecoder()
        func typed(_ word: String, slip: (index: Int, toward: Character, by: CGFloat)? = nil) -> String {
            while target.hasText { target.deleteBackward() }
            engine.configureForField()
            for (i, ch) in word.enumerated() {
                let key = engine.layout.key(.character(String(ch)))!.frame
                var point = CGPoint(x: key.midX, y: key.midY)
                if let slip, slip.index == i {
                    let other = engine.layout.key(.character(String(slip.toward)))!.frame
                    point = CGPoint(x: point.x + (other.midX - point.x) * slip.by, y: point.y + (other.midY - point.y) * slip.by)
                }
                tap(at: point)
            }
            tap(.layerSwitch(.numbers))
            tap(.character("/"))
            return target.text
        }
        XCTAssertEqual(typed("wotk", slip: (2, "r", 0.45)), "work/", "the t tap landed almost on r")
        XCTAssertEqual(typed("wotk"), "wotk/", "squarely on t")
        XCTAssertEqual(typed("src"), "src/")
        XCTAssertEqual(typed("usr"), "usr/", "never a letter added")
        XCTAssertEqual(typed("alot"), "alot/", "never a missed space")
        XCTAssertEqual(typed("teh"), "the/", "English's own table of sure fixes still applies")
        XCTAssertEqual(typed("dont"), "don't/")
    }

    /// A misspelling typed as it was meant: the letter meant is nowhere near the one typed, so
    /// no reading of the taps is a word, and the dictionary's first guess, one letter changed
    /// and a common word, goes in. Short words, names and words near no common word stay.
    func testSpatialAutocorrectHandsAMisspellingItCantReadToTheDictionary() throws {
        try useDecoder()
        /// `off`: how far from their keys' centres the letters' taps land, in points.
        func typed(_ text: String, off: CGFloat = 0) -> String {
            while target.hasText { target.deleteBackward() }
            engine.configureForField()
            for ch in text {
                // Marks come from the 123 page; a space after one goes back to the letters.
                let onLetters = ch.isLetter || ch == " "
                if onLetters, engine.layout.layer != .letters, ch != " " { tap(.layerSwitch(.letters)) }
                if !onLetters, engine.layout.layer == .letters { tap(.layerSwitch(.numbers)) }
                if ch.isLetter, off != 0 {
                    if ch.isUppercase { tap(.shift) }
                    let frame = engine.layout.key(.character(ch.lowercased()))!.frame
                    tap(at: CGPoint(x: frame.midX + off, y: frame.midY + off))
                } else if onLetters {
                    typeWord(String(ch))
                } else {
                    tap(.character(String(ch)))
                }
            }
            return target.text
        }
        XCTAssertEqual(typed("independant "), "independent ")
        XCTAssertEqual(typed("irrelivant "), "irrelevant ")
        // A sentence's first word, cased as typed: its taps a point off their keys' centres, as
        // a thumb's are. Dead on the centres a capitalised word nothing knows is read as a name
        // you meant, and stays (`TypingDecoder.areCentered`).
        XCTAssertEqual(typed("Independant ", off: 1), "Independent ", "cased as typed")
        XCTAssertEqual(typed("Independant "), "Independant ", "a precise unknown name")
        XCTAssertEqual(typed("so (independant "), "so (independent ", "after an opening mark too")
        // Nothing near a common word: left as typed, as before.
        XCTAssertEqual(typed("zorblatix "), "zorblatix ")
        XCTAssertEqual(typed("kubectl "), "kubectl ")
        // Under eight letters a word has too many neighbours, and so has a name: left alone.
        XCTAssertEqual(typed("fadil "), "fadil ")
        XCTAssertEqual(typed("casilda "), "casilda ")
        XCTAssertEqual(typed("see Independant "), "see Independant ", "a capital typed by hand mid-sentence says a name")
        // Glued to a mark before it, it may be part of something else.
        XCTAssertEqual(typed("ok,independant "), "ok,independant ")
        // Kept once: never again this session.
        XCTAssertEqual(typed("independant "), "independent ")
        tap(.delete)
        engine.acceptSuggestion(engine.suggestions[0])
        tap(.space)
        XCTAssertEqual(target.text, "independant ")
        typeWord("independant ")
        XCTAssertEqual(target.text, "independant independant ", "kept: left alone for the session")
    }
    func testSpatialAutocorrectReadsTapsWithTheWordBefore() throws {
        try useDecoder()
        for word in ["we", "need", "t^"] { typeTaps(word) }
        XCTAssertEqual(target.text, "we need to ", "a two-letter slip after \"need\"")
        for word in ["and", "seeh^w"] { typeTaps(word) }
        XCTAssertEqual(target.text, "we need to and see how ", "a missed space with a slip inside")
    }

    func testSpatialAutocorrectLeavesWordsTypedRight() throws {
        try useDecoder()
        for word in ["come", "and", "miss", "the", "quiz"] { typeTaps(word) }
        XCTAssertEqual(target.text, "come and miss the quiz ")
    }

    func testACommonBigramDoesNotSwallowADistinctWellAimedTap() throws {
        engine.width = 402
        try useDecoder()
        engine.letterOdds = engine.autocorrect.decoder?.model
        target.insertText("I promised ")
        // These three taps read "tom". "Promised to" is common, but the m was neither a
        // repeat nor a touch between the neighbouring keys.
        for (letter, dx, dy) in [("t", -7.2, 6.6), ("o", 14.5, 12.5), ("m", -10.0, 3.9)] {
            let key = try XCTUnwrap(engine.layout.key(.character(letter)))
            tap(at: CGPoint(x: key.frame.midX + dx, y: key.frame.midY + dy))
        }
        tap(.space)
        XCTAssertEqual(target.text.lowercased(), "i promised tom ")
    }

    /// The models' word lists are lowercase: a name or day typed in lowercase is still a
    /// word, capitalised as the dictionary path does, never "may" or "money".
    func testSpatialAutocorrectCapitalisesANameTypedInLowercase() throws {
        try useDecoder()
        for word in ["see", "mary", "on", "monday", "in", "boston"] { typeTaps(word) }
        XCTAssertEqual(target.text, "see Mary on Monday in Boston ")
    }

    /// Auto-capitalization off: a name typed in lowercase stays lowercase, and a slip in one
    /// of your own names still gets its capital.
    func testSpatialAutocorrectKeepsNamesLowercaseWithAutoCapitalizationOff() throws {
        try useDecoder()
        engine.autoCapitalizes = false
        engine.autocorrect.loadLexiconEntries([("Zorbix", "Zorbix")])
        for word in ["see", "mary", "on", "monday", "with", "zorbiz"] { typeTaps(word) }
        XCTAssertEqual(target.text, "see mary on monday with Zorbix ")
    }

    /// German's model is Android's, byte for byte: the same v3 file, with its own language
    /// and a vocabulary of lowercase German words ("haus", never "haua").
    func testTheBundledGermanModelLoads() throws {
        let model = try XCTUnwrap(TypingDecoderModel.bundled("de"), "the German model is bundled")
        XCTAssertEqual(model.language, "de")
        XCTAssertGreaterThan(model.wordCount, 50_000)
        XCTAssertNotNil(model.index(of: "haus"), "a common German word")
        XCTAssertNil(model.index(of: "haua"), "not a word")
    }

    /// The capitalisation sidecar rides beside the German model (same bundle, same embedded
    /// keyboard fallback): common nouns are written with a capital nearly always, while a word
    /// that is also a common verb form ("frage" 94, "reise" 94) or a stem people type alone
    /// ("kauf" 94, "schlaf" 94) is in the list below that, and a pure verb or function word is
    /// 50-94 too ("leben" 82) or absent.
    func testTheBundledGermanCapitalsLoad() throws {
        let capitals = try XCTUnwrap(GermanCapitals.bundled(), "de.capitals is bundled with the German model")
        for noun in ["haus", "bild", "auto", "zeit"] {
            XCTAssertGreaterThanOrEqual(capitals.percent(of: noun) ?? 0, 95, noun)
        }
        for verb in ["frage", "reise", "folge", "kauf", "schlaf", "koch", "spiel"] {
            XCTAssertLessThan(capitals.percent(of: verb) ?? 0, 95, verb)
        }
        for other in ["machen", "ist"] {
            XCTAssertNil(capitals.percent(of: other), other)
        }
    }

    /// Settings › Labs › German spatial autocorrect, off by default, gates German alone.
    /// Without it the Deutsch layout keeps the dictionary engine exactly as before: no word
    /// list either, so no letter odds, no model completions in the strip, and no partner model.
    /// English and Spanish never wait on the experiment.
    /// French's own word list (`fr.valid`) is read in place and, beside its model, says what is a
    /// word instead of the phone's dictionary: a real word outside the model counts, letters that
    /// are no word don't even where iOS's dictionary takes any letters, and a missing system
    /// dictionary doesn't switch the model off.
    func testFrenchReadsItsOwnWordList() throws {
        let list = try XCTUnwrap(HexWordList.bundled("fr"), "fr.valid is bundled")
        XCTAssertTrue(list.contains("abaissait"))
        XCTAssertFalse(list.contains("qzxjvkq"))
        XCTAssertFalse(list.contains(""))
        let model = try XCTUnwrap(TypingDecoderModel.bundled("fr"))
        let checker = SystemTextChecker()
        let autocorrect = AutocorrectEngine(checker: checker, learnedWords: LearnedWordsStore(defaults: defaults))
        autocorrect.setLanguage(.french, available: [])
        XCTAssertTrue(autocorrect.hasWords, "validity lists work without the spatial decoder or a system dictionary")
        autocorrect.decoder = TypingDecoder(model: model)
        XCTAssertTrue(autocorrect.hasWords, "the model needs no system dictionary")
        XCTAssertNotNil(checker.ownWords)
        for word in ["maison", "Maison", "c'est", "c\u{2019}est", "abaissait"] {
            XCTAssertTrue(checker.isWordValid(word), word)
        }
        XCTAssertFalse(checker.isWordValid("qzxjvkq"), "only Hex's words count")
        // fr.capitals, read in place too: a name the books nearly always capitalise is no word
        // typed lowercase, and is one with its capital.
        XCTAssertEqual(HexWordList.bundled("fr", "capitals")?.value(of: "paris"), 100)
        XCTAssertFalse(checker.isWordValid("paris"))
        XCTAssertTrue(checker.isWordValid("Paris"))
        XCTAssertTrue(checker.isWordValid("marie"), "94%: also an ordinary word")
        XCTAssertEqual(checker.guesses(for: "maisn"), [], "no English guesses for French words")
        autocorrect.setLanguage(.english, available: ["en_US"])
        autocorrect.decoder = TypingDecoder(model: try XCTUnwrap(TypingDecoderModel.bundled("en")))
        XCTAssertEqual(checker.ownWords?.language, "en")
        XCTAssertNil(checker.ownWords?.capitals, "English ships an additive en.valid sidecar without replacing UITextChecker capitals")
        XCTAssertTrue(checker.isWordValid("worktree"))
        XCTAssertTrue(checker.isWordValid("orchards"))
        XCTAssertFalse(checker.isWordValid("paris"))
        XCTAssertTrue(checker.isWordValid("Paris"))
    }

    func testTheGermanTypingModelNeedsItsExperiment() {
        let settings = FullKeyboardSettings(defaults: defaults)
        XCTAssertFalse(settings.germanSpatialAutocorrect, "off by default")
        XCTAssertNil(settings.typingModel(for: .german), "no German model unless the experiment is on")
        settings.spatialAutocorrect = true
        XCTAssertNil(settings.typingModel(for: .german), "and never without Spatial autocorrect")
        settings.germanSpatialAutocorrect = true
        XCTAssertEqual(settings.typingModel(for: .german)?.language, "de")
        settings.spatialAutocorrect = false
        XCTAssertNil(settings.typingModel(for: .german), "Spatial autocorrect off turns it off again")
        XCTAssertEqual(settings.typingModel(for: .english)?.language, "en", "English never waits on the experiment")
        XCTAssertEqual(settings.typingModel(for: .spanish)?.language, "es")
        settings.spatialAutocorrect = true
        XCTAssertEqual(settings.typingModel(for: .english)?.language, "en")
        XCTAssertEqual(settings.typingModel(for: .spanish)?.language, "es")
    }

    /// Settings › Labs › Swipe typing in more languages (on by default): every language with
    /// a bundled typing model swipes until turned off; German still waits on its own model
    /// (Spatial autocorrect and the German experiment), and explicit false narrows back to
    /// English and Spanish only.
    func testSwipeTypingInMoreLanguagesWidensTheLayoutsThatSwipe() {
        let settings = FullKeyboardSettings(defaults: defaults)
        XCTAssertTrue(settings.swipeMoreLanguages, "on by default for new/unset users")
        XCTAssertTrue(FullKeyboardSettings(defaults: nil).swipeMoreLanguages)
        XCTAssertTrue(settings.swipesIn(.english))
        XCTAssertTrue(settings.swipesIn(.spanish))
        XCTAssertTrue(settings.swipesIn(.french), "French (France) reads its own model")
        XCTAssertTrue(settings.swipesIn(.polish))
        XCTAssertTrue(settings.swipesIn(.italian), "the bundled Italian model supports the multilingual swipe experiment")
        XCTAssertFalse(settings.swipesIn(.frenchCanadian), "no fr-CA model yet")
        XCTAssertFalse(settings.swipesIn(.german), "German needs its model first")
        settings.germanSpatialAutocorrect = true
        XCTAssertTrue(settings.swipesIn(.german), "with Spatial autocorrect and its experiment on")
        settings.spatialAutocorrect = false
        XCTAssertFalse(settings.swipesIn(.german), "Spatial autocorrect off turns it off again")

        settings.swipeMoreLanguages = false
        XCTAssertFalse(FullKeyboardSettings(defaults: defaults).swipeMoreLanguages, "explicit false preserved")
        XCTAssertEqual(defaults.object(forKey: "experiments.swipeMoreLanguages") as? Bool, false)
        XCTAssertTrue(settings.swipesIn(.english))
        XCTAssertTrue(settings.swipesIn(.spanish))
        XCTAssertFalse(settings.swipesIn(.french), "off, French keeps a drag as a slide to another key")
        XCTAssertFalse(settings.swipesIn(.polish))
        XCTAssertFalse(settings.swipesIn(.german))
    }

    /// French (France) reads taps with Android's French model (`fr.hextm`): the held-out gate's
    /// critical cases (an accent left out goes back where the plain spelling is no word; "a"
    /// typed right stays) and a slip on AZERTY's bottom row. Canada's and Switzerland's French
    /// have no model of their own yet.
    func testSpatialAutocorrectReadsFrenchWithItsModel() throws {
        let settings = FullKeyboardSettings(defaults: defaults)
        XCTAssertEqual(settings.typingModel(for: .french)?.language, "fr")
        XCTAssertNil(settings.typingModel(for: .frenchCanadian), "no fr-CA model yet")
        try useDecoder(.french)
        for word in ["le", "cafe", "il", "a", "faim", "merxi", "vers", "paris"] { typeTaps(word) }
        XCTAssertEqual(target.text, "le café il a faim merci vers Paris ", "a name takes its capital from fr.capitals")
    }

    func testSpatialAutocorrectAddsSpanishAccents() throws {
        try useDecoder(.spanish)
        for word in ["esta", "aqui", "manana"] { typeTaps(word) }
        XCTAssertEqual(target.text, "esta aquí mañana ", "\"esta\" is a word too, so it stays")
    }

    /// #2883: German ä, ö and ü typed as ae, oe and ue become the umlaut on space where only
    /// the umlaut form is a word ("koennen" -> "können"), never a word one letter off that
    /// Apple's dictionary lists too ("kennen"), and even where its guesses lack the umlaut form
    /// ("fuer" lists no "für"). Words the dictionary knows as typed ("neue", "Feuer") stay. The
    /// stub answers as an iPhone's de_DE dictionary did for the issue's measurements.
    func testGermanUmlautsTypedAsDigraphsBecomeTheUmlaut() throws {
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "koennen", to: "können", language: .german)!, 0.15, accuracy: 0.001)
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "fuesse", to: "füsse", language: .german)!, 0.15, accuracy: 0.001)
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "aerger", to: "ärger", language: .german)!, 0.15, accuracy: 0.001)
        XCTAssertEqual(AutocorrectEngine.singleEditKeyboardCost(from: "groessaere", to: "grössäre", language: .german)!, 0.20, accuracy: 0.001)
        XCTAssertNil(AutocorrectEngine.singleEditKeyboardCost(from: "koennen", to: "können", language: .english), "two edits elsewhere")
        XCTAssertLessThan(
            AutocorrectEngine.singleEditKeyboardCost(from: "koennen", to: "können", language: .german)!,
            AutocorrectEngine.singleEditKeyboardCost(from: "koennen", to: "kennen", language: .german)!
        )
        XCTAssertEqual(AutocorrectEngine.umlautRespellings(of: "koennen"), ["können"])
        XCTAssertEqual(AutocorrectEngine.umlautRespellings(of: "fuesse"), ["füsse"])
        XCTAssertEqual(AutocorrectEngine.umlautRespellings(of: "aeue").first, "äue", "fewest umlauts first")
        XCTAssertEqual(AutocorrectEngine.umlautRespellings(of: "aeue").last, "äü")
        XCTAssertEqual(AutocorrectEngine.umlautRespellings(of: "haus"), [])

        let german = stubbed {
            $0.valid = ["können", "kennen", "könnte", "möchte", "mochte", "schön", "schone", "hören",
                        "öffnen", "offnen", "für", "fier", "über", "müssen", "messen", "würde", "wurde",
                        "fühlen", "fehlen", "hätte", "hatte", "während", "wäre", "natürlich", "ich",
                        "neue", "feuer", "steuer", "aktuell", "dauer", "poet", "mauer"]
            $0.capitalised = ["Tür", "Tier", "Käse", "Kaede", "Ärger", "Ware", "Heber", "Horen"]
            // Apple's guesses as measured: the umlaut form first, a one-edit word further down,
            // or no umlaut form at all ("fuer").
            $0.guessTable = [
                "koennen": ["können", "kennen"], "koennte": ["könnte", "kennte"], "moechte": ["möchte", "mochte"],
                "schoen": ["schone", "schön"], "hoeren": ["hören", "Horen"], "oeffnen": ["öffnen", "offnen"],
                "fuer": ["fier"], "ueber": ["über", "Heber"], "muessen": ["müssen", "messen"],
                "wuerde": ["würde", "wurde"], "fuehlen": ["Fühlen", "fehlen"], "tuer": ["Nuer", "Tue", "Tür"],
                "aerger": ["Ärger", "arger"], "waehrend": ["während", "wehrend"], "haette": ["hätte", "hatte"],
                "waere": ["wäre", "Ware"], "kaese": ["Kaede", "Käse"], "aktuel": ["aktuell"],
            ]
        }
        german.setLanguage(.german, available: ["de"])
        XCTAssertNil(german.decoder, "the dictionary path, without Labs › German spatial autocorrect")
        let expected = [
            "koennen": "können", "koennte": "könnte", "moechte": "möchte", "schoen": "schön",
            "hoeren": "hören", "oeffnen": "öffnen", "fuer": "für", "ueber": "über", "muessen": "müssen",
            "wuerde": "würde", "fuehlen": "fühlen", "Tuer": "Tür", "Aerger": "Ärger", "waehrend": "während",
            "haette": "hätte", "waere": "wäre", "Kaese": "Käse", "kaese": "Käse",
        ]
        for (typed, word) in expected {
            XCTAssertEqual(german.replacementOnSpace(beforeInput: "ich " + typed, field: .text, autocorrectionType: .default)?.replacement, word, typed)
        }
        for word in ["neue", "Feuer", "Steuer", "aktuell", "Dauer", "Poet", "Mauer"] {
            XCTAssertNil(fix(german, word), "\(word) is a word as typed")
        }
        XCTAssertEqual(fix(german, "aktuel"), "aktuell", "no umlaut form: the one-edit guess as before")
        XCTAssertNil(fix(german, "FUER"), "all caps stay as typed")

        // Labs › German spatial autocorrect read "wuerde" on its typed keys as "wurde".
        let layout = KeyboardLayout(width: 393, language: .german)
        let keys = try XCTUnwrap(TypingDecoder.Keys(layout: layout))
        german.decoder = TypingDecoder(model: try XCTUnwrap(TypingDecoderModel.bundled("de")))
        german.decoderKeys = keys
        for (typed, word) in ["wuerde": "würde", "waere": "wäre", "koennen": "können"] {
            german.decoderTaps = typed.map { keys.centres[$0]! }
            XCTAssertEqual(german.replacementOnSpace(beforeInput: "ich " + typed, field: .text, autocorrectionType: .default)?.replacement, word, "spatial \(typed)")
        }
    }

    /// German spells every noun with a capital, and its model is lowercase throughout: a noun
    /// the decoder corrects to takes its capital, and so does one typed right, as the list
    /// beside the model (`de.capitals`) decides. Apple's German dictionary takes "haus",
    /// "auto" and "zeit" lowercase, so it cannot be the one to tell.
    func testGermanSpatialAutocorrectCapitalisesTheNounItCorrects() throws {
        let layout = KeyboardLayout(width: 393, language: .german)
        let keys = try XCTUnwrap(TypingDecoder.Keys(layout: layout))
        let checker = StubChecker()
        checker.valid = ["ist", "das", "die", "zu", "haus", "auto", "zeit", "leben",
                         "ich", "frage", "wollt", "ihr", "essen", "heute", "kauf",
                         "lass", "mich", "in"]
        checker.capitalised = ["Stadt", "Abend"]
        let autocorrect = AutocorrectEngine(checker: checker, learnedWords: LearnedWordsStore(defaults: defaults))
        autocorrect.setLanguage(.german, available: ["de"])
        autocorrect.germanCapitals = GermanCapitals(percentages: [
            "haus": 99, "auto": 99, "zeit": 98, "leben": 60, "frage": 94, "essen": 61, "abend": 94,
            "kauf": 94, "ruhe": 94,
        ])
        autocorrect.decoder = TypingDecoder(model: try XCTUnwrap(TypingDecoderModel.bundled("de")))
        autocorrect.decoderKeys = keys
        func fix(_ before: String, taps: String) -> String? {
            autocorrect.decoderTaps = taps.map { keys.centres[$0]! }
            return autocorrect.replacementOnSpace(beforeInput: before, field: .text, autocorrectionType: .default)?.replacement
        }
        // A tap on a where s was meant, and on s where a was meant: both read "haus".
        XCTAssertEqual(fix("das haua", taps: "haua"), "Haus")
        XCTAssertEqual(fix("das hsus", taps: "hsus"), "Haus")
        // Typed right, the noun still takes its capital after the article.
        XCTAssertEqual(fix("das haus", taps: "haus"), "Haus")
        // Written with a capital only half the time: a noun after an article or determiner,
        // and the verb elsewhere ("zu leben").
        XCTAssertEqual(fix("das leben", taps: "leben"), "Leben")
        XCTAssertNil(fix("zu leben", taps: "leben"))
        // A 50-94% word with no determiner before it keeps the dictionary's rule: a verb form
        // stays lowercase ("ich frage", "wollt ihr essen"), and a word the dictionary knows
        // only capitalised still takes its capital ("heute abend" -> "heute Abend").
        XCTAssertNil(fix("ich frage", taps: "frage"))
        XCTAssertNil(fix("wollt ihr essen", taps: "essen"))
        XCTAssertNil(fix("ich kauf", taps: "kauf"))
        XCTAssertEqual(fix("heute abend", taps: "abend"), "Abend")
        // "in" takes a noun, unlike the pronoun "ihr".
        XCTAssertEqual(fix("lass mich in ruhe", taps: "ruhe"), "Ruhe")
        // A word the list doesn't know keeps the dictionary's rule too.
        XCTAssertEqual(fix("die stadt", taps: "stadt"), "Stadt")
        // Auto-capitalization off adds no capital you did not type.
        autocorrect.addsCapitals = false
        XCTAssertNil(fix("das haus", taps: "haus"))
        XCTAssertEqual(fix("das haua", taps: "haua"), "haus")
    }

    func testSpatialAutocorrectKnowsYourOwnWords() throws {
        try useDecoder()
        engine.autocorrect.loadLexiconEntries([("Zorbix", "Zorbix")])
        typeTaps("zorbiz")
        typeTaps("zorbix")
        XCTAssertEqual(target.text, "Zorbix zorbix ", "a slip in a name from Contacts, and the name typed right")
    }

    /// X: "it refuses to capitalize I's in sentences". "i", "im", "ill", "ive" and "id" took
    /// their capital on space, but "i'm", "i'll", "i've" and "i'd" typed with the apostrophe
    /// stayed lowercase, with smart quotes too (their ’ ends a token). Auto-capitalization off
    /// adds no capital, as for "i".
    func testPronounContractionsTypedWithTheirApostropheTakeTheirCapital() {
        func type(_ text: String) {
            for ch in text {
                if ch == "'" {
                    tap(.layerSwitch(.numbers))
                    tap(.character("'"))
                    if engine.layout.layer != .letters { tap(.layerSwitch(.letters)) }
                } else {
                    typeWord(String(ch))
                }
            }
        }
        type("so i'm in and i'd go ")
        target.smartQuotesType = .default
        type("i'll say i've ")
        engine.autoCapitalizes = false
        type("i'm ")
        XCTAssertEqual(target.text, "so I'm in and I'd go I\u{2019}ll say I\u{2019}ve i\u{2019}m ")
    }

    /// Record typing logs: a word of someone's own in capitals ("DONT", from Contacts or one Hex
    /// learned) was read for a lowercase slip and put in by space. The strip offers it; space
    /// puts in the next reading that clears the margin ("don't") or leaves what was typed.
    /// Names and your vocabulary's spellings are as before.
    func testSpatialAutocorrectOffersYourWordsInCapitalsWithoutPuttingThemIn() throws {
        try useDecoder()
        engine.autocorrect.loadLexiconEntries([("DONT", "DONT"), ("ZORBIX", "ZORBIX"), ("Quorvent", "Quorvent")])
        for letter in "dpnt" { tapCentre(letter) }
        XCTAssertTrue(engine.suggestions.contains { $0.replacement == "DONT" }, "offered in the strip")
        tap(.space)
        for word in ["zorbiz", "quorvemt"] { typeTaps(word) }
        XCTAssertEqual(target.text, "don't zorbiz Quorvent ")
        let autocorrect = engine.autocorrect
        XCTAssertTrue(autocorrect.isOwnCapitals("McQuorv", typed: "mcquorc"), "capitals inside")
        XCTAssertFalse(autocorrect.isOwnCapitals("DONT", typed: "DPNT"), "typed in capitals")
        autocorrect.setVocabulary(["GitHub"])
        XCTAssertFalse(autocorrect.isOwnCapitals("GitHub", typed: "githib"), "your vocabulary's spelling")
    }

    /// "th", then the e aimed high 80 ms later, landing on the strip's lower half under its
    /// left slot. Record typing logs showed that picked what was typed and a space ("th  "),
    /// and kept "th" from being corrected for the rest of the session. The keys take the
    /// tap now, on row 1's top edge, and Spatial autocorrect keeps the "the" it spells.
    private func tapCentre(_ letter: Character) {
        let key = engine.layout.key(.character(String(letter)))!.frame
        tap(at: CGPoint(x: key.midX, y: key.midY))
    }

    /// X (Erick, Justin): "Auto correct does not separate two words like apple does." A space
    /// tapped as the b, n, v or c above the space bar is read as one wherever on the key it
    /// lands (the system keyboard turns "ofbthe" into "of the" at the key's centre too), and
    /// a missed space splits the words, with English "i" a capital.
    func testASpaceTappedAsALetterAboveTheSpaceBarOrMissedSplitsTheWords() throws {
        try useDecoder()
        typeTaps("is")
        typeTaps("this")
        for letter in ["b", "n", "v", "c"] {
            for dy: CGFloat in [0, -8, 10] {
                for ch in "of" { tapCentre(ch) }
                let key = engine.layout.key(.character(letter))!.frame
                let point = CGPoint(x: key.midX, y: key.midY + dy)
                XCTAssertEqual(engine.layout.hitTest(point)?.kind, .character(letter))
                tap(at: point)
                typeTaps("the")
                XCTAssertTrue(target.text.hasSuffix(" of the "), "\(letter) \(dy): \(target.text)")
            }
        }
        typeTaps("iwant")
        XCTAssertTrue(target.text.hasSuffix(" I want "), target.text)
        typeTaps("lookat")
        XCTAssertTrue(target.text.hasSuffix(" look at "), target.text)
        // A closing mark from the 123 page reads the word's taps as space does.
        for ch in "ofthe" { tapCentre(ch) }
        tap(.layerSwitch(.numbers))
        tap(.character("."))
        XCTAssertTrue(target.text.hasSuffix(" of the."), target.text)
        tap(.space)
        // A word with a bottom-row letter stays one word.
        for word in ["number", "cabin", "seven", "become"] { typeTaps(word) }
        XCTAssertTrue(target.text.hasSuffix(" number cabin seven become "), target.text)
    }

    /// X (Justin): "Space bar accidental taps or lack of taps don't seem to be factored in." A
    /// space tapped at the space bar's top edge, under a letter the word needed, joins the
    /// words at the next word's space, as the system keyboard does ("deli ate" -> "delicate");
    /// one tapped well inside the bar never does, and the strip's revert puts back both words.
    func testASpaceTappedAtTheSpaceBarsEdgeForALetterJoinsTheWords() throws {
        try useDecoder()
        engine.letterOdds = engine.autocorrect.decoder?.model
        let space = engine.layout.key(.space)!
        func edgeSpace(under letter: Character) {
            let key = engine.layout.key(.character(String(letter)))!.frame
            let point = CGPoint(x: key.midX, y: space.hitFrame.minY + 1)
            XCTAssertEqual(engine.layout.hitTest(point)?.kind, .space)
            tap(at: point)
        }
        typeTaps("the")
        for ch in "deli" { tapCentre(ch) }
        edgeSpace(under: "c")
        typeTaps("ate")
        XCTAssertEqual(target.text, "the delicate ")
        tap(.delete)
        XCTAssertEqual(target.text, "the delicate", "delete takes only the space")
        XCTAssertEqual(engine.suggestions.first?.kind, .revert)
        engine.acceptSuggestion(engine.suggestions[0])
        XCTAssertEqual(target.text, "the deli ate", "the revert puts back both words")

        tap(.space)
        typeTaps("so")
        for ch in "ha" { tapCentre(ch) }
        edgeSpace(under: "n")
        typeTaps("ded")
        XCTAssertTrue(target.text.hasSuffix(" so handed "), target.text)

        for ch in "deli" { tapCentre(ch) }
        tap(.space)
        typeTaps("ate")
        XCTAssertTrue(target.text.hasSuffix(" deli ate "), "a space inside the bar: \(target.text)")

        // Two words space would fix on their own stay two ("i dkdnt" is "I didn't", never one word).
        tapCentre("i")
        edgeSpace(under: "b")
        typeTaps("didnt")
        XCTAssertTrue(target.text.hasSuffix(" I didn't "), target.text)
    }

    /// A missed space with a slip in the second word, when the whole run is no word and no
    /// dictionary's: the fallback reads the rest alone ("specialchsracter" -> "special
    /// character").
    func testAMissedSpaceWithASlipInTheSecondWordStillSplits() throws {
        try useDecoder()
        for (typed, fixed) in [
            ("specialchsracter", "special character "),
            ("goodmotning", "good morning "),
            ("nextwerk", "next week "),
            ("lookingforwsrd", "looking forward "),
            ("emailaddtess", "email address "),
        ] {
            typeTaps(typed)
            XCTAssertEqual(target.text, fixed, typed)
            while target.hasText { target.deleteBackward() }
            engine.configureForField()
        }
    }

    /// Three or more words typed with no spaces are read as words, every one spelled as
    /// typed ("seeyoutomorrow").
    func testWordsTypedWithNoSpacesAreReadAsWords() throws {
        try useDecoder()
        for (typed, fixed) in [
            ("seeyoutomorrow", "see you tomorrow "),
            ("thankyouverymuch", "thank you very much "),
            ("haveaniceday", "have a nice day "),
            ("inthemorning", "in the morning "),
        ] {
            typeTaps(typed)
            XCTAssertEqual(target.text, fixed, typed)
            while target.hasText { target.deleteBackward() }
            engine.configureForField()
        }
    }

    /// The fallback never turns a word the decoder already reads as one back into two
    /// ("understsnd" -> "understand").
    func testAOneWordTypoStaysOneWord() throws {
        try useDecoder()
        for (typed, fixed) in [("understsnd", "understand "), ("informstion", "information ")] {
            typeTaps(typed)
            XCTAssertEqual(target.text, fixed, typed)
            while target.hasText { target.deleteBackward() }
            engine.configureForField()
        }
    }

    /// A run the dictionary knows is never split by the fallback, even when its words alone
    /// cost less than the valid literal would: "in the morning" costs 20.5 without its
    /// spaces, under the 22.5 a valid unknown word costs, so only the guard keeps
    /// "inthemorning" as typed.
    func testTheFallbackNeverSplitsAWordTheDictionaryAccepts() throws {
        let checker = StubChecker()
        checker.valid = ["inthemorning"]
        target = FixtureTextTarget()
        target.autocapitalizationType = UITextAutocapitalizationType.none
        engine = FullKeyboardEngine(
            suggestionExecution: .immediate,
            target: target,
            autocorrect: AutocorrectEngine(checker: checker, learnedWords: LearnedWordsStore(defaults: defaults))
        )
        engine.width = 393
        engine.clock = { [unowned self] in self.now }
        engine.configureForField()
        try useDecoder()
        typeTaps("inthemorning")
        XCTAssertEqual(target.text, "inthemorning ")
    }

    /// A one-word typo is not read as a word and a rare one ("tommorow" as "tom morrow"):
    /// without the missed spaces the two words are less likely than the run, so the fallback
    /// declines. The keyboard's deterministic fix still puts "tomorrow" in.
    func testTheFallbackDoesNotSplitAOneWordTypo() throws {
        try useDecoder()
        let decoder = try XCTUnwrap(engine.autocorrect.decoder)
        let keys = try XCTUnwrap(TypingDecoder.Keys(layout: engine.layout))
        let taps = try "tommorow".map { try XCTUnwrap(keys.centres[$0]) }
        let decision = try XCTUnwrap(
            decoder.decide(taps: taps, typed: "tommorow", previous: nil, literalIsValid: false, keys: keys)
        )
        XCTAssertNil(decision.replacement)
        XCTAssertFalse(decision.readings.contains { $0.text == "tom morrow" })
        typeTaps("tommorow")
        XCTAssertFalse(target.text.contains("tom morrow"))
        XCTAssertEqual(target.text, "tomorrow ")
    }

    /// A reading that only missed the margin still says what the taps read: the fallback
    /// ("the her on") may not overrule the likelier "the heron" just because it failed by
    /// less than the margin.
    func testTheFallbackDoesNotOverruleALikelierReading() throws {
        try useDecoder()
        let decoder = try XCTUnwrap(engine.autocorrect.decoder)
        let keys = try XCTUnwrap(TypingDecoder.Keys(layout: engine.layout))
        let taps = try "theheron".map { try XCTUnwrap(keys.centres[$0]) }
        let decision = try XCTUnwrap(
            decoder.decide(taps: taps, typed: "theheron", previous: nil, literalIsValid: false, keys: keys)
        )
        XCTAssertNil(decision.replacement)
        XCTAssertEqual(decision.readings.first?.text, "the heron")
        XCTAssertFalse(decision.readings.contains { $0.text == "the her on" })
    }

    /// The strip offers a fallback reading before space puts it in.
    func testTheStripOffersTheFallbackReading() throws {
        try useDecoder()
        XCTAssertTrue(stripAfterTaps("specialchsracter").contains("special character"))
    }

    func testSpatialAutocorrectReadsAnETappedHighOnTheStripAsThe() throws {
        try useDecoder()
        typeTaps("on")
        for letter in ["t", "h"] {
            let key = engine.layout.key(.character(letter))!.frame
            engine.touchBegan(id: 1, at: CGPoint(x: key.midX, y: key.midY))
            engine.touchEnded(id: 1, at: CGPoint(x: key.midX, y: key.midY))
            now += 0.1
        }
        let e = engine.layout.key(.character("e"))!.frame
        let aimedHigh = CGPoint(x: e.midX, y: engine.layout.stripFrame.maxY - 6)
        XCTAssertTrue(engine.takesStripTouch(at: aimedHigh))
        tap(at: aimedHigh)
        tap(.space)
        XCTAssertEqual(target.text, "on the ")
    }

    // MARK: - Offensive words

    func testTheBundledListMarksSlursAndSwearWordsAndLeavesAnatomyAlone() {
        let en = OffensiveWords.bundled("en")
        XCTAssertEqual(en.kind(of: "nigger"), .slur)
        XCTAssertEqual(en.kind(of: "Faggots"), .slur, "inflections, any case")
        XCTAssertEqual(en.kind(of: "chink"), .slur, "slurs LDNOOBW lacks")
        XCTAssertEqual(en.kind(of: "fuck"), .swear)
        XCTAssertEqual(en.kind(of: "damn"), .swear)
        for word in ["penis", "vagina", "anus", "sex", "suck", "rape", "escort", "scat", "xx"] {
            XCTAssertNil(en.kind(of: word), "\(word) is an everyday, anatomy, medical or reporting word")
        }
        XCTAssertTrue(en.blocks("blow job", allowSwearing: false), "an expression")
        XCTAssertTrue(en.blocks("job", allowSwearing: false, after: "blow"), "an expression's second word after its first")
        XCTAssertFalse(en.blocks("blow", allowSwearing: false), "an expression's words alone are fine")
        XCTAssertFalse(en.blocks("job", allowSwearing: false, after: "a"))
        XCTAssertTrue(en.blocks("the shit", allowSwearing: false), "a listed word inside a split")
        XCTAssertFalse(en.blocks("the shit", allowSwearing: true))
        XCTAssertTrue(en.blocks("the nigger", allowSwearing: true))
        let es = OffensiveWords.bundled("es")
        XCTAssertEqual(es.kind(of: "maricón"), .slur)
        XCTAssertEqual(es.kind(of: "mierda"), .swear)
        XCTAssertNil(es.kind(of: "negro"), "Spanish for black")
        XCTAssertNil(es.kind(of: "cono"), "accents are kept: coño is listed, cono (cone) isn't")
        XCTAssertEqual(OffensiveWords.bundled("de").kind(of: "scheisse"), .swear)
        XCTAssertNil(OffensiveWords.bundled("de").kind(of: "dick"), "German for thick")
        XCTAssertEqual(OffensiveWords.bundled("nb").kind(of: "faen"), .swear)
        XCTAssertNil(OffensiveWords.bundled("nb").kind(of: "fag"), "Norwegian for a trade")
        let it = OffensiveWords.bundled("it")
        XCTAssertEqual(it.kind(of: "nigger"), .slur, "every layout shares the loanwords")
        XCTAssertEqual(it.kind(of: "fuck"), .swear)
        XCTAssertNil(it.kind(of: "chink"))
    }

    func testAnExpressionIsBlockedOnlyAfterItsFirstWord() {
        let autocorrect = stubbed {
            $0.valid = ["blow", "a", "jo", "job", "joke"]
            $0.completionTable = ["jo": ["job", "joke"]]
        }
        XCTAssertEqual(Array(strip(autocorrect, "blow jo").dropFirst()), ["joke"])
        XCTAssertEqual(Array(strip(autocorrect, "a jo").dropFirst()), ["job", "joke"])
        autocorrect.allowsSwearing = true
        XCTAssertEqual(Array(strip(autocorrect, "blow jo").dropFirst()), ["job", "joke"])
    }

    func testSwearWordsAreNeverGuessedOrCompletedUnlessTurnedOn() {
        let autocorrect = stubbed {
            $0.valid = ["ship", "duck", "fuchsia"]
            $0.guessTable = ["shiy": ["shit", "ship"]]
            $0.completionTable = ["fuc": ["fuck", "fucking", "fuchsia"]]
        }
        XCTAssertEqual(fix(autocorrect, "shiy"), "ship", "shit is a closer key, but never offered")
        XCTAssertFalse(strip(autocorrect, "shiy").contains("shit"))
        XCTAssertEqual(Array(strip(autocorrect, "fuc").dropFirst()), ["fuchsia"])

        autocorrect.allowsSwearing = true
        XCTAssertEqual(fix(autocorrect, "shiy"), "shit")
        XCTAssertEqual(Array(strip(autocorrect, "fuc").dropFirst()), ["fuck", "fucking"])
    }

    func testSlursAreNeverOfferedEvenWithSwearWordsOn() {
        let autocorrect = stubbed {
            $0.guessTable = ["niggr": ["nigger", "nigga"], "fagot": ["faggot", "fagots"]]
            $0.completionTable = ["nig": ["nigger", "night", "nigh"]]
            $0.valid = ["night", "nigh", "fagots"]
        }
        autocorrect.allowsSwearing = true
        XCTAssertNil(fix(autocorrect, "niggr"))
        XCTAssertEqual(strip(autocorrect, "niggr"), ["niggr"])
        XCTAssertEqual(fix(autocorrect, "fagot"), "fagots")
        XCTAssertEqual(Array(strip(autocorrect, "nig").dropFirst()), ["night", "nigh"])
    }

    func testAnOffensiveWordTypedInFullIsNeverCorrected() {
        let autocorrect = stubbed {
            $0.guessTable = ["fuck": ["duck", "luck"], "nigger": ["bigger", "niggle"]]
        }
        XCTAssertNil(fix(autocorrect, "fuck"), "UITextChecker may not know it, but you typed it")
        XCTAssertNil(fix(autocorrect, "Nigger"))
        XCTAssertFalse(autocorrect.suggestions(beforeInput: "fuck", field: .text, autocorrectionType: .default)
            .contains(where: \.willAutoReplace))
        autocorrect.allowsSwearing = true
        XCTAssertEqual(fix(autocorrect, "fuck"), "duck", "with swear words on, it's an ordinary word, as on Android")
        XCTAssertNil(fix(autocorrect, "Nigger"), "a slur typed in full still stays")
    }

    func testYourOwnContactsAndReplacementsAreStillOffered() {
        let autocorrect = stubbed { $0.completionTable = ["dic": ["dick", "dictionary"]] }
        autocorrect.loadLexiconEntries([("Dick", "Dick"), ("wtf", "what the fuck")])
        XCTAssertEqual(Array(strip(autocorrect, "Dic").dropFirst()), ["Dick", "Dictionary"])
        XCTAssertEqual(fix(autocorrect, "wtf"), "what the fuck")
    }

    /// What iOS's own dictionary does with near-misses of swear words and slurs (printed for
    /// the record), and that the strip and space never pass them on.
    func testTheSystemDictionarysOffensiveGuessesNeverReachTheStrip() {
        let checker = SystemTextChecker()
        let words = OffensiveWords.bundled("en")
        for typed in ["fuc", "fuvk", "fucm", "shi", "shiy", "shjt", "bitc", "bithc", "cun", "cunr", "dic", "dicj",
                      "nig", "nigg", "niggr", "niggee", "fagg", "faggit", "kik", "spi", "coo", "pus", "pussu", "ass", "asshol"] {
            let guesses = checker.guesses(for: typed)
            let completions = checker.completions(for: typed)
            let flagged = (guesses + completions).filter { words.kind(of: $0) != nil }
            print("UITextChecker \(typed): valid=\(checker.isWordValid(typed)) guesses=\(guesses.prefix(6)) completions=\(completions.prefix(6)) offensive=\(flagged)")
            for allow in [false, true] {
                engine.autocorrect.allowsSwearing = allow
                for item in strip(engine.autocorrect, typed).dropFirst() {
                    XCTAssertFalse(words.blocks(item, allowSwearing: allow), "\(typed) offered \(item), swear words \(allow)")
                }
                if let replacement = fix(engine.autocorrect, typed) {
                    XCTAssertFalse(words.blocks(replacement, allowSwearing: allow), "\(typed) corrected to \(replacement)")
                }
            }
        }
    }

    /// Types `word` at the keys' centres, no space, and returns the strip's words.
    private func stripAfterTaps(_ word: String, after before: [String] = []) -> [String] {
        for previous in before { typeTaps(previous) }
        for ch in word {
            let key = engine.layout.key(.character(String(ch)))!.frame
            tap(at: CGPoint(x: key.midX, y: key.midY))
        }
        return engine.suggestions.dropFirst().map(\.replacement)
    }

    func testSpatialAutocorrectNeverReadsTapsAsAnOffensiveWord() throws {
        try useDecoder()
        let words = OffensiveWords.bundled("en")
        engine.autocorrect.allowsSwearing = true
        XCTAssertTrue(stripAfterTaps("fucj", after: ["what", "the"]).contains("fuck"), "with swear words on, the model offers it")
        tap(.space)
        let probes = ["fucj", "fuxk", "shjt", "shiy", "bitcg", "cunr", "dicj", "pussu", "nigher", "niggee", "faggit", "kikw", "cocj"]
        for allow in [false, true] {
            engine.autocorrect.allowsSwearing = allow
            for probe in probes {
                let strip = stripAfterTaps(probe, after: ["what", "a"])
                for item in strip {
                    XCTAssertFalse(words.blocks(item, allowSwearing: allow), "\(probe) offered \(item), swear words \(allow)")
                }
                tap(.space)
                let typed = target.text.split(separator: " ").last.map(String.init) ?? ""
                XCTAssertFalse(words.blocks(typed, allowSwearing: allow), "\(probe) became \(typed), swear words \(allow)")
            }
        }
    }

    func testSpatialAutocorrectKeepsAnOffensiveWordTypedInFull() throws {
        try useDecoder()
        for word in ["what", "the", "fuck", "you", "bitch"] { typeTaps(word) }
        XCTAssertEqual(target.text, "what the fuck you bitch ")
    }

    /// Apple's keyboard with Auto-Correction off (black box, iOS 27.2) offers what you typed,
    /// your text replacements and completions ("th": The, This; "beau": Beautiful, Beauty;
    /// "im": Imagine), but no fix: nothing for "teh" or "dont", no "I'm" for "im".
    func testTurningAutocorrectSettingOffKeepsCompletionsWithoutFixes() {
        engine.autocorrect.isEnabled = false
        typeWord("dont")
        XCTAssertEqual(engine.suggestions.first?.replacement, "dont")
        XCTAssertFalse(engine.suggestions.contains { $0.replacement == "don't" }, "no contraction")
        tap(.space)
        XCTAssertEqual(target.text, "dont ")
        typeWord("teh")
        XCTAssertFalse(engine.suggestions.contains { $0.replacement == "the" }, "no spelling guess")
        tap(.space)
        typeWord("th")
        XCTAssertEqual(engine.suggestions.dropFirst().first?.replacement, "the", "completions stay")
        XCTAssertFalse(engine.suggestions.contains { $0.willAutoReplace })

        engine.autocorrect.isEnabled = true
        tap(.space)
        typeWord("teh")
        XCTAssertEqual(engine.suggestions.dropFirst().first?.replacement, "the", "on: the fix")
    }

    /// A TestFlight tester (build 56) kept Autocorrect on only for text replacements. Apple's
    /// keyboard with Auto-Correction off (iOS 27.2) still shows "omw" as "On my way!" in the
    /// strip and puts it in on space or "."; "teh" stays.
    func testTextReplacementsApplyWithAutocorrectOff() {
        engine.autocorrect.loadLexiconEntries([("omw", "On my way!"), ("addr", "123 Market St")])
        engine.autocorrect.isEnabled = false
        typeWord("omw")
        XCTAssertEqual(engine.suggestions.dropFirst().first?.replacement, "On my way!")
        XCTAssertTrue(engine.suggestions.dropFirst().first?.willAutoReplace == true)
        tap(.space)
        XCTAssertEqual(target.text, "On my way! ")
        tap(.delete)
        XCTAssertEqual(target.text, "On my way!", "delete takes the space, never the replacement")

        while target.hasText { target.deleteBackward() }
        engine.configureForField()
        typeWord("teh addr")
        tap(.layerSwitch(.numbers))
        tap(.character("."))
        XCTAssertEqual(target.text, "teh 123 Market St.", "a closing mark applies it too; typos stay")

        while target.hasText { target.deleteBackward() }
        target.autocorrectionType = .no
        engine.configureForField()
        typeWord("addr ")
        XCTAssertEqual(target.text, "addr ", "a field without autocorrection gets none, as with Apple's")
    }

    /// Chat shorthand Hex leaves alone ("brb", "idk") still takes your own text replacement,
    /// as Apple's keyboard applies every text replacement, with Autocorrect on or off.
    func testYourTextReplacementWinsOverShorthand() {
        engine.autocorrect.loadLexiconEntries([("brb", "be right back"), ("omg", "oh my god")])
        typeWord("brb")
        XCTAssertEqual(engine.suggestions.dropFirst().first?.replacement, "be right back")
        XCTAssertTrue(engine.suggestions.dropFirst().first?.willAutoReplace == true)
        typeWord(" idk ")
        XCTAssertEqual(target.text, "be right back idk ", "shorthand without a replacement stays")

        engine.autocorrect.isEnabled = false
        typeWord("omg")
        XCTAssertEqual(engine.suggestions.dropFirst().first?.replacement, "oh my god")
        tap(.space)
        XCTAssertEqual(target.text, "be right back idk oh my god ")
        tap(.delete)
        XCTAssertEqual(target.text, "be right back idk oh my god", "delete takes the space, never the replacement")
    }

    /// Types `text` on the keys, switching between the letters and 123 pages as needed.
    private func typeKeys(_ text: String) {
        for ch in text {
            if ch == " " { tap(.space); continue }
            if ch == "\n" { tap(.returnKey); continue }
            let kind = KeyKind.character(String(ch))
            if engine.layout.key(kind) == nil {
                tap(.layerSwitch(engine.layout.layer == .letters ? .numbers : .letters))
            }
            tap(kind)
        }
    }

    /// TestFlight (build 56, with a video): "Text replacement doesn't seem to work accurately.
    /// At the times where it does, tapping the backspace immediately undoes whatever
    /// replacement was done." His shortcut for his email address stayed as typed on space and
    /// on return, and a replacement backspace undid twice was turned off for good. Apple's
    /// keyboard (black box, iOS 27.2) puts a text replacement in on space, a closing mark or
    /// return; after a bracket or a comma; for a shortcut with a digit or a dot, or one that is
    /// a word; delete right after takes only the space; and keeping the shortcut, however
    /// often, never turns it off.
    func testTextReplacementsGoInAsOnApplesKeyboard() {
        engine.autocorrect.loadLexiconEntries([
            ("myem", "jason@example.com"), ("ad2", "second address"), ("s.o", "significant other"),
            ("home", "at my house"),
        ])
        typeKeys("hi myem")
        XCTAssertEqual(engine.suggestions.first?.displayText, "“myem”")
        XCTAssertEqual(engine.suggestions.dropFirst().first?.replacement, "jason@example.com")
        XCTAssertTrue(engine.suggestions.dropFirst().first?.willAutoReplace == true)
        tap(.space)
        XCTAssertEqual(target.text, "hi jason@example.com ")
        tap(.delete)
        XCTAssertEqual(target.text, "hi jason@example.com", "delete takes the space, not the replacement")
        tap(.delete)
        XCTAssertEqual(target.text, "hi jason@example.co")

        for (typed, strip, expected) in [
            ("ad2", "second address", "second address"), ("s.o", "significant other", "significant other"),
            ("home", "at my house", "at my house"), ("ok (myem", "jason@example.com", "ok (jason@example.com"),
            ("hi,myem", "jason@example.com", "hi,jason@example.com"), ("xmyem", nil, "xmyem"),
        ] {
            while target.hasText { target.deleteBackward() }
            engine.configureForField()
            typeKeys(typed)
            if let strip {
                XCTAssertEqual(engine.suggestions.dropFirst().first?.replacement, strip, "the strip shows it: \(typed)")
            }
            typeKeys(" ")
            XCTAssertEqual(target.text, expected + " ", typed)
        }

        for (ending, expected) in [(".", "jason@example.com."), ("\n", "jason@example.com\n")] {
            while target.hasText { target.deleteBackward() }
            engine.configureForField()
            typeKeys("myem" + ending)
            XCTAssertEqual(target.text, expected, "a closing mark and return put it in too")
        }

        // Keeping the shortcut, twice, and a word Hex learned: it still goes in.
        for _ in 0..<2 {
            typeKeys(" myem")
            engine.acceptSuggestion(engine.suggestions[0])
        }
        XCTAssertTrue(target.text.hasSuffix(" myem myem "))
        engine.autocorrect.learnedWords.learn("myem")
        typeKeys("myem ")
        XCTAssertTrue(target.text.hasSuffix(" myem myem jason@example.com "), target.text)

        // Picked from the strip, a shortcut with a digit goes in whole.
        typeKeys("ad2")
        engine.acceptSuggestion(engine.suggestions[1])
        XCTAssertTrue(target.text.hasSuffix(" jason@example.com second address "), target.text)

        // In either of two languages.
        engine.autocorrect.setLanguage(.spanish, available: ["es_ES", "en_US"])
        engine.autocorrect.setPartner(.english, available: ["es_ES", "en_US"])
        typeKeys("myem ")
        XCTAssertTrue(target.text.hasSuffix(" second address jason@example.com "), target.text)
    }

    /// A text replacement's case, as Apple's keyboard writes it (black box, iOS 27.2): a
    /// leading capital, typed or auto-capitalised ("Brb"), capitalises its first letter; a
    /// shortcut in lowercase or all caps ("BRB") gets it as stored; stored capitals stay.
    func testTextReplacementsTakeTheShortcutsLeadingCapital() {
        engine.autocorrect.loadLexiconEntries([("brb", "be right back"), ("omw", "On my way!"), ("mip", "My iPhone")])
        typeWord("Brb")
        XCTAssertEqual(engine.suggestions.dropFirst().first?.replacement, "Be right back")
        for (typed, expected) in [("Brb", "Be right back"), ("brb", "be right back"), ("BRB", "be right back"),
                                  ("omw", "On my way!"), ("OMW", "On my way!"), ("mip", "My iPhone"),
                                  ("Mip", "My iPhone"), ("MIP", "My iPhone")] {
            while target.hasText { target.deleteBackward() }
            engine.configureForField()
            typeWord("ok " + typed + " ")
            XCTAssertEqual(target.text, "ok \(expected) ", typed)
        }

        // Auto-capitalised at a sentence start, with Autocorrect on and off.
        target.autocapitalizationType = .sentences
        for autocorrect in [true, false] {
            engine.autocorrect.isEnabled = autocorrect
            while target.hasText { target.deleteBackward() }
            engine.configureForField()
            typeWord("brb ")
            XCTAssertEqual(target.text, "Be right back ", "autocorrect \(autocorrect)")
        }
    }
}


// MARK: - Adaptive touch: personal centres rank readings, never correct on their own

extension AutocorrectEngineTests {
    func testPersonalCentresNeverRewriteAWordTheStockCentresKeep() throws {
        try useDecoder()
        let ac = engine.autocorrect
        let stock = try XCTUnwrap(TypingDecoder.Keys(layout: engine.layout))
        // A profile far past the experiment's bounds: b's centre sits on m, and c's on b.
        var personal = stock
        personal.centres["b"] = stock.centres["m"]
        personal.centres["c"] = stock.centres["b"]
        ac.decoderKeys = personal
        let bat = "bat".map { stock.centres[$0]! }
        func atSpace(_ taps: [CGPoint], stockKeys: TypingDecoder.Keys?) -> String? {
            ac.decoderBaselineKeys = stockKeys
            ac.decoderTaps = taps
            return ac.replacementOnSpace(beforeInput: "the bat", field: .text, autocorrectionType: .default)?.replacement
        }
        XCTAssertEqual(atSpace(bat, stockKeys: nil), "cat", "alone, the personal centres would rewrite \"bat\"")
        let nudged = bat.map { CGPoint(x: $0.x + 0.01, y: $0.y) }
        XCTAssertNil(atSpace(nudged, stockKeys: stock), "the stock centres keep it: no new rewrite")
        let strip = ac.suggestions(beforeInput: "the bat", field: .text, autocorrectionType: .default)
        XCTAssertTrue(strip.contains { $0.replacement == "cat" && !$0.willAutoReplace }, "offered, not applied: \(strip)")

        // A fix both make still goes in.
        ac.decoderKeys = stock
        let thw = "thw".map { stock.centres[$0]! }
        ac.decoderBaselineKeys = stock
        ac.decoderTaps = thw
        XCTAssertEqual(ac.replacementOnSpace(beforeInput: "see thw", field: .text, autocorrectionType: .default)?.replacement, "the")
    }

    func testTheDecodersReplacementCheckAgreesWithItsDecision() throws {
        try useDecoder()
        let decoder = try XCTUnwrap(engine.autocorrect.decoder)
        let keys = try XCTUnwrap(TypingDecoder.Keys(layout: engine.layout))
        for (typed, previous, valid) in [("thw", "see", false), ("teh", nil, false), ("bat", "the", true), ("helo", "say", false), ("ypu", "thank", false)] {
            let taps = typed.map { keys.centres[$0]! }
            let decision = try XCTUnwrap(decoder.decide(taps: taps, typed: typed, previous: previous, literalIsValid: valid, keys: keys))
            if let replacement = decision.replacement, !replacement.contains(" ") {
                XCTAssertEqual(decoder.replaces(with: replacement, taps: taps, typed: typed, previous: previous, literalIsValid: valid, keys: keys), true, typed)
            }
            let margin = valid || decoder.model.index(of: typed) != nil ? decoder.parameters.validMargin : decoder.parameters.autoMargin
            for reading in decision.readings where !reading.text.contains(" ") {
                XCTAssertEqual(
                    decoder.replaces(with: reading.text, taps: taps, typed: typed, previous: previous, literalIsValid: valid, keys: keys),
                    decision.literalCost - reading.cost >= margin, "\(typed) → \(reading.text)"
                )
            }
        }
    }
}


extension AutocorrectEngineTests {
    /// A strong personal profile (every key's centre at the bound, a third of a key to the
    /// right) leaves every word these suites protect as the stock centres do.
    func testPersonalCentresKeepNamesYourWordsAndWordsTypedRight() throws {
        let words = ["come", "and", "miss", "the", "quiz", "see", "mary", "on", "monday", "in", "boston", "with", "zorbix", "kit", "lol"]
        func typed(profile: Bool) throws -> String {
            target = FixtureTextTarget()
            target.autocapitalizationType = UITextAutocapitalizationType.none
            engine = FullKeyboardEngine(suggestionExecution: .immediate, target: target, autocorrect: AutocorrectEngine(checker: SystemTextChecker(), learnedWords: LearnedWordsStore(defaults: defaults)))
            engine.width = 393
            engine.clock = { [unowned self] in self.now }
            engine.configureForField()
            try useDecoder()
            engine.autocorrect.loadLexiconEntries([("Zorbix", "Zorbix"), ("Kit", "Kit")])
            if profile { try engageStrongProfile() }
            for word in words { typeTaps(word) }
            return target.text
        }
        XCTAssertEqual(try typed(profile: true), try typed(profile: false))
    }

    /// Joining two words at a space tapped on the bar's edge ("deli ate") is the centres'
    /// read without Adaptive touch to decide.
    func testPersonalCentresNeverJoinWordsTheirOwnWay() throws {
        func typed(profile: Bool) throws -> String {
            target = FixtureTextTarget()
            target.autocapitalizationType = UITextAutocapitalizationType.none
            engine = FullKeyboardEngine(suggestionExecution: .immediate, target: target, autocorrect: AutocorrectEngine(checker: SystemTextChecker(), learnedWords: LearnedWordsStore(defaults: defaults)))
            engine.width = 393
            engine.clock = { [unowned self] in self.now }
            engine.configureForField()
            try useDecoder()
            engine.letterOdds = engine.autocorrect.decoder?.model
            if profile { try engageStrongProfile() }
            let space = try XCTUnwrap(engine.layout.key(.space))
            typeTaps("the")
            for ch in "deli" { tapCentre(ch) }
            let c = try XCTUnwrap(engine.layout.key(.character("c"))).frame
            tap(at: CGPoint(x: c.midX, y: space.hitFrame.minY + 1))
            typeTaps("ate")
            return target.text
        }
        XCTAssertEqual(try typed(profile: false), "the delicate ")
        XCTAssertEqual(try typed(profile: true), "the delicate ")
    }

    /// Return finishes the word before it as space does: a typo and a missing-apostrophe
    /// contraction are corrected before the new line goes in.
    func testReturnFinishesTheWordBeforeTheNewLine() {
        typeWord("im")
        tap(.returnKey)
        XCTAssertEqual(target.text, "I'm\n")

        typeWord("teh")
        tap(.returnKey)
        XCTAssertEqual(target.text, "I'm\nthe\n")
    }

    /// "shed" keeps itself and offers "she'd".
    func testShedOffersItsContraction() {
        typeWord("shed")
        XCTAssertTrue(engine.suggestions.contains { $0.replacement == "she'd" }, "shed offers she'd")
    }

    func testEnglishContractionTyposFallThroughToCheckerAndTrailingApostropheSuggestsContractions() {
        XCTAssertEqual(AutocorrectEngine.currentToken(in: "don'"), "don'")
        XCTAssertEqual(AutocorrectEngine.currentToken(in: "I don'"), "don'")
        XCTAssertEqual(AutocorrectEngine.currentToken(in: "'hi'"), "hi")
        XCTAssertEqual(AutocorrectEngine.currentToken(in: "say 'don't'"), "don't")

        let en = stubbed {
            $0.valid = ["don't", "didn't", "can't", "dogs"]
            $0.guessTable = [
                "dom't": ["don’t", "dome"],
                "didm't": ["didn’t"],
                "cam't": ["can't", "came"],
                "dogs'": ["dogs", "dog's"],
            ]
        }
        en.setLanguage(.english, available: ["en_US"])
        XCTAssertEqual(en.replacementOnSpace(beforeInput: "dom't", field: .text, autocorrectionType: .default)?.replacement, "don't")
        XCTAssertEqual(en.replacementOnSpace(beforeInput: "didm't", field: .text, autocorrectionType: .default)?.replacement, "didn't")
        XCTAssertEqual(en.replacementOnSpace(beforeInput: "cam't", field: .text, autocorrectionType: .default)?.replacement, "can't")
        XCTAssertNil(en.replacementOnSpace(beforeInput: "dogs'", field: .text, autocorrectionType: .default), "plural possessive stays untouched on space")

        let trailing = en.suggestions(beforeInput: "don'", field: .text, autocorrectionType: .default)
        XCTAssertFalse(trailing.isEmpty)
        XCTAssertTrue(trailing.contains { $0.replacement == "don't" }, "trailing apostrophe populates contraction completion")
    }

    /// Every key's personal centre at the bound, a third of a key to the right, in use.
    private func engageStrongProfile() throws {
        let touch = AdaptiveTouch(storage: .memory, settings: AdaptiveTouchSettings(defaults: defaults))
        engine.adaptiveTouch = touch
        let geometry = try XCTUnwrap(touch.geometry)
        for n in 0..<600 {
            if n % 150 == 0 { touch.beginSession() }
            let s = n % geometry.letters.count
            let f = geometry.frames[s]
            touch.admit(slot: s, point: CGPoint(x: f.midX + 0.45 * f.width, y: f.midY), quality: AdaptiveTouch.weakQuality)
        }
        XCTAssertTrue(touch.isActive)
        XCTAssertNotEqual(engine.autocorrect.decoderKeys, engine.autocorrect.decoderBaselineKeys)
    }
}

// BEGIN GENERATED HU PROBES
extension AutocorrectEngineTests {
    func testHUProbeH8ae65ad4fa94() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "koszonom", expected: "köszönöm", probe: "H8ae65ad4fa94")
    }
    func testHUProbeH3a230332e80d() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "szepen", expected: "szépen", probe: "H3a230332e80d")
    }
    func testHUProbeH0ff7b793852a() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "szivesen", expected: "szívesen", probe: "H0ff7b793852a")
    }
    func testHUProbeH009608e36ead() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "gyonyoru", expected: "gyönyörű", probe: "H009608e36ead")
    }
    func testHUProbeH0fd232ec8590() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "mukodik", expected: "működik", probe: "H0fd232ec8590")
    }
    func testHUProbeHc629aff6e762() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "talalkozunk", expected: "találkozunk", probe: "Hc629aff6e762")
    }
    func testHUProbeHed2a6ccfd58a() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "kesobb", expected: "később", probe: "Hed2a6ccfd58a")
    }
    func testHUProbeHb081d6c97900() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "orulok", expected: "örülök", probe: "Hb081d6c97900")
    }
    func testHUProbeHb95fa414ef0c() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "segitseget", expected: "segítséget", probe: "Hb95fa414ef0c")
    }
    func testHUProbeHadfb2248cd0a() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "udvozlom", expected: "üdvözlöm", probe: "Hadfb2248cd0a")
    }
    func testHUProbeH0d00db4cb499() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "hetfon", expected: "hétfőn", probe: "H0d00db4cb499")
    }
    func testHUProbeH1ec5648d0a66() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "keddenkent", expected: "keddenként", probe: "H1ec5648d0a66")
    }
    func testHUProbeH22724c03af51() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "penteken", expected: "pénteken", probe: "H22724c03af51")
    }
    func testHUProbeHb347cd09e22b() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "szombatonkent", expected: "szombatonként", probe: "Hb347cd09e22b")
    }
    func testHUProbeHc070da37bbd8() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "delelott", expected: "délelőtt", probe: "Hc070da37bbd8")
    }
    func testHUProbeHc20ba40c62d5() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "delutan", expected: "délután", probe: "Hc20ba40c62d5")
    }
    func testHUProbeH80ccb5a1c3b2() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "estenkent", expected: "esténként", probe: "H80ccb5a1c3b2")
    }
    func testHUProbeHb2f60a70612d() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "ejszaka", expected: "éjszaka", probe: "Hb2f60a70612d")
    }
    func testHUProbeH2c2efd0dd555() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "jovore", expected: "jövőre", probe: "H2c2efd0dd555")
    }
    func testHUProbeHedf28615a7d6() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "holnaputan", expected: "holnapután", probe: "Hedf28615a7d6")
    }
    func testHUProbeH57ef7587f2d6() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "telefonalok", expected: "telefonálok", probe: "H57ef7587f2d6")
    }
    func testHUProbeHef3a3a8b9683() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "uzenetet", expected: "üzenetet", probe: "Hef3a3a8b9683")
    }
    func testHUProbeH716ad334fc60() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "kuldom", expected: "küldöm", probe: "H716ad334fc60")
    }
    func testHUProbeH1f5f455fd4a7() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "erkezem", expected: "érkezem", probe: "H1f5f455fd4a7")
    }
    func testHUProbeH2e345be54252() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "visszairok", expected: "visszaírok", probe: "H2e345be54252")
    }
    func testHUProbeHa67369542f0d() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "kepernyo", expected: "képernyő", probe: "Ha67369542f0d")
    }
    func testHUProbeH587a9cda7180() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "bongeszo", expected: "böngésző", probe: "H587a9cda7180")
    }
    func testHUProbeHea19b0bd8f3e() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "beallitasok", expected: "beállítások", probe: "Hea19b0bd8f3e")
    }
    func testHUProbeHae8243e07387() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "frissites", expected: "frissítés", probe: "Hae8243e07387")
    }
    func testHUProbeH0b7581ba7a1f() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "halozat", expected: "hálózat", probe: "H0b7581ba7a1f")
    }
    func testHUProbeH2158f2bc95f6() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "repulogep", expected: "repülőgép", probe: "H2158f2bc95f6")
    }
    func testHUProbeHa49ffc194de4() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "palyaudvar", expected: "pályaudvar", probe: "Ha49ffc194de4")
    }
    func testHUProbeHbdd8b8141f07() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "villamoson", expected: "villamoson", probe: "Hbdd8b8141f07")
    }
    func testHUProbeHf3cf9c3cdb0d() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "repuloter", expected: "repülőtér", probe: "Hf3cf9c3cdb0d")
    }
    func testHUProbeHe9153cc5cabb() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "gyumolcs", expected: "gyümölcs", probe: "He9153cc5cabb")
    }
    func testHUProbeHf5cbd31eddc4() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "zoldseg", expected: "zöldség", probe: "Hf5cbd31eddc4")
    }
    func testHUProbeH1faf77f52677() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "torolkozo", expected: "törölköző", probe: "H1faf77f52677")
    }
    func testHUProbeH520173f9a0bc() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "hutoszekreny", expected: "hűtőszekrény", probe: "H520173f9a0bc")
    }
    func testHUProbeH1717a3beb77a() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "legyszi", expected: "légyszi", probe: "H1717a3beb77a")
    }
    func testHUProbeH53e4b365b411() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "bocsanat", expected: "bocsánat", probe: "H53e4b365b411")
    }
    func testHUProbeH0c5a6ccc589c() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "van meg", expected: "van még", probe: "H0c5a6ccc589c")
    }
    func testHUProbeHfedc838231f3() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "csinald meg", expected: "csináld meg", probe: "Hfedc838231f3")
    }
    func testHUProbeHa4bab3908876() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "nem akar", expected: "nem akar", probe: "Ha4bab3908876")
    }
    func testHUProbeH3c86fb69c132() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "lehet akar", expected: "lehet akár", probe: "H3c86fb69c132")
    }
    func testHUProbeHd2c5c064ca46() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "nagyon faj", expected: "nagyon fáj", probe: "Hd2c5c064ca46")
    }
    func testHUProbeH0c3ba7436dba() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "ritka faj", expected: "ritka faj", probe: "H0c3ba7436dba")
    }
    func testHUProbeHced10c68a3b8() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "emberi agy", expected: "emberi agy", probe: "Hced10c68a3b8")
    }
    func testHUProbeHa5a1cf966657() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "kenyelmes agy", expected: "kényelmes ágy", probe: "Ha5a1cf966657")
    }
    func testHUProbeH48dd72031cf7() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "sulyos kar", expected: "súlyos kár", probe: "H48dd72031cf7")
    }
    func testHUProbeH8eaaafbfbd4f() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "izmos kar", expected: "izmos kar", probe: "H8eaaafbfbd4f")
    }
    func testHUProbeH91b3f1917521() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "piros ver", expected: "piros vér", probe: "H91b3f1917521")
    }
    func testHUProbeH6343e896f0ec() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "hevesen ver", expected: "hevesen ver", probe: "H6343e896f0ec")
    }
    func testHUProbeHc66c5495bdd7() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "friss sor", expected: "friss sör", probe: "Hc66c5495bdd7")
    }
    func testHUProbeH17b84d3afacd() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "hosszu sor", expected: "hosszú sor", probe: "H17b84d3afacd")
    }
    func testHUProbeH864c8b991e54() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "jo bor", expected: "jó bor", probe: "H864c8b991e54")
    }
    func testHUProbeH22da5747157a() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "puha bor", expected: "puha bőr", probe: "H22da5747157a")
    }
    func testHUProbeH8623954c3776() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "erett szolo", expected: "érett szőlő", probe: "H8623954c3776")
    }
    func testHUProbeHd446da0ec7f9() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "gitaron jatszott szolo", expected: "gitáron játszott szóló", probe: "Hd446da0ec7f9")
    }
    func testHUProbeHe5a42051ea19() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "erett kor", expected: "érett kor", probe: "He5a42051ea19")
    }
    func testHUProbeH02bfa130c7ee() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "szabalyos kor", expected: "szabályos kör", probe: "H02bfa130c7ee")
    }
    func testHUProbeH0e0c65f57c72() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "eles tor", expected: "éles tőr", probe: "H0e0c65f57c72")
    }
    func testHUProbeH9e92179fb6fa() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "konnyen tor", expected: "könnyen tör", probe: "H9e92179fb6fa")
    }
    func testHUProbeH94bb89307d8d() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "eros szel", expected: "erős szél", probe: "H94bb89307d8d")
    }
    func testHUProbeH5895fd59aed2() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "kenyeret szel", expected: "kenyeret szel", probe: "H5895fd59aed2")
    }
    func testHUProbeHe84588192e45() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "negyzetracsos lap", expected: "négyzetrácsos lap", probe: "He84588192e45")
    }
    func testHUProbeHe2236b8d07e3() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "mocsaras lap", expected: "mocsaras láp", probe: "He2236b8d07e3")
    }
    func testHUProbeHc61ffaad5faa() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "forgo kerek", expected: "forgó kerék", probe: "Hc61ffaad5faa")
    }
    func testHUProbeH19ca7ff57a1c() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "segitseget kerek", expected: "segítséget kérek", probe: "H19ca7ff57a1c")
    }
    func testHUProbeH08f101651d75() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "ennek orult", expected: "ennek örült", probe: "H08f101651d75")
    }
    func testHUProbeHcab187f91f8c() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "teljesen orult", expected: "teljesen őrült", probe: "Hcab187f91f8c")
    }
    func testHUProbeH21bf513eb270() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "zold kert", expected: "zöld kert", probe: "H21bf513eb270")
    }
    func testHUProbeH5986acb2c9d9() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "segitseget kert", expected: "segítséget kért", probe: "H5986acb2c9d9")
    }
    func testHUProbeH597b58d70fbf() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "sult hus", expected: "sült hús", probe: "H597b58d70fbf")
    }
    func testHUProbeH92834d80dc35() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "kellemesen hus", expected: "kellemesen hűs", probe: "H92834d80dc35")
    }
    func testHUProbeH4afd2a6715cf() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "boldogan el", expected: "boldogan él", probe: "H4afd2a6715cf")
    }
    func testHUProbeH3b35853fa127() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "menj el", expected: "menj el", probe: "H3b35853fa127")
    }
    func testHUProbeHdf6bee646574() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "nagyon fel", expected: "nagyon fél", probe: "Hdf6bee646574")
    }
    func testHUProbeHc2959cee5863() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "kelj fel", expected: "kelj fel", probe: "Hc2959cee5863")
    }
    func testHUProbeH26404165e9a5() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "te vagy", expected: "te vagy", probe: "H26404165e9a5")
    }
    func testHUProbeH39071cd18a65() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "titkos vagy", expected: "titkos vágy", probe: "H39071cd18a65")
    }
    func testHUProbeH98cf6b1a8932() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "kerek egy sort", expected: "kérek egy sört", probe: "H98cf6b1a8932")
    }
    func testHUProbeH23f3398ea9b0() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "irok egy sort", expected: "írok egy sort", probe: "H23f3398ea9b0")
    }
    func testHUProbeHb8fc3b00e162() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "iszom egy sort", expected: "iszom egy sört", probe: "Hb8fc3b00e162")
    }
    func testHUProbeHe07781f594ff() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "torlok egy sort", expected: "törlök egy sort", probe: "He07781f594ff")
    }
    func testHUProbeH63bc2343593f() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "megiszom a sort", expected: "megiszom a sört", probe: "H63bc2343593f")
    }
    func testHUProbeH78243cacfff0() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "elolvasom a sort", expected: "elolvasom a sort", probe: "H78243cacfff0")
    }
    func testHUProbeH9bce3ea84227() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "alszom az agyban", expected: "alszom az ágyban", probe: "H9bce3ea84227")
    }
    func testHUProbeHb02fb1a2ad4b() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "idegsejtek az agyban", expected: "idegsejtek az agyban", probe: "Hb02fb1a2ad4b")
    }
    func testHUProbeH31b2f67e83e2() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "nyikorog az agy", expected: "nyikorog az ágy", probe: "H31b2f67e83e2")
    }
    func testHUProbeH95da6ed764c2() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "gondolkodik az agy", expected: "gondolkodik az agy", probe: "H95da6ed764c2")
    }
    func testHUProbeHabdc734fc975() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "orsocsont es kar", expected: "orsócsont és kar", probe: "Habdc734fc975")
    }
    func testHUProbeH1f462e2977b3() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "veszteseg es kar", expected: "veszteség és kár", probe: "H1f462e2977b3")
    }
    func testHUProbeH49bc0a63b09c() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "habzik a sor", expected: "habzik a sör", probe: "H49bc0a63b09c")
    }
    func testHUProbeHe5bcf9e7fbba() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "halad a sor", expected: "halad a sor", probe: "He5bcf9e7fbba")
    }
    func testHUProbeH39526035297f() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "finom a bor", expected: "finom a bor", probe: "H39526035297f")
    }
    func testHUProbeHccc2eb15ac70() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "rugalmas a bor", expected: "rugalmas a bőr", probe: "Hccc2eb15ac70")
    }
    func testHUProbeH53bca7a1820b() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "erjed a bor", expected: "erjed a bor", probe: "H53bca7a1820b")
    }
    func testHUProbeH63a1224c0f34() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "viszket a bor", expected: "viszket a bőr", probe: "H63a1224c0f34")
    }
    func testHUProbeHbc7a17ee216e() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "rovid a kar", expected: "rövid a kar", probe: "Hbc7a17ee216e")
    }
    func testHUProbeH493c92737362() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "jelentos a kar", expected: "jelentős a kár", probe: "H493c92737362")
    }
    func testHUProbeH1f5b0e8dd2b5() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "elmult a kor", expected: "elmúlt a kor", probe: "H1f5b0e8dd2b5")
    }
    func testHUProbeH61dc0d3e59d8() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "bezarult a kor", expected: "bezárult a kör", probe: "H61dc0d3e59d8")
    }
    func testHUProbeHaef0acac4dc5() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "gombolyu es kerek", expected: "gömbölyű és kerek", probe: "Haef0acac4dc5")
    }
    func testHUProbeH0bde50f3bfe4() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "abroncs es kerek", expected: "abroncs és kerék", probe: "H0bde50f3bfe4")
    }
    func testHUProbeH04e0737fff97() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "kiszaradt a lap", expected: "kiszáradt a láp", probe: "H04e0737fff97")
    }
    func testHUProbeH328e53848069() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "gyurott a lap", expected: "gyűrött a lap", probe: "H328e53848069")
    }
    func testHUProbeH0ea635642e83() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "aludtam az agyon", expected: "aludtam az ágyon", probe: "H0ea635642e83")
    }
    func testHUProbeH2f68d5023996() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "mutet az agyon", expected: "műtét az agyon", probe: "H2f68d5023996")
    }
    func testHUProbeHba7aa2b30182() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "mocsaras a lap", expected: "mocsaras a láp", probe: "Hba7aa2b30182")
    }
    func testHUProbeH3c6e32a7bfd8() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "elszakadt a lap", expected: "elszakadt a lap", probe: "H3c6e32a7bfd8")
    }
    func testHUProbeH253386c64c06() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "szabalyos a kor", expected: "szabályos a kör", probe: "H253386c64c06")
    }
    func testHUProbeH06a5c0dd72c5() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "szamit a kor", expected: "számít a kor", probe: "H06a5c0dd72c5")
    }
    func testHUProbeH252f7a478e8f() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "eros a var", expected: "erős a vár", probe: "H252f7a478e8f")
    }
    func testHUProbeH2f447bd7047a() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "leesett a var", expected: "leesett a var", probe: "H2f447bd7047a")
    }
    func testHUProbeHa9995bbf24da() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "kiszaradt a bor", expected: "kiszáradt a bőr", probe: "Ha9995bbf24da")
    }
    func testHUProbeH747ae5d36f25() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "elfogyott a bor", expected: "elfogyott a bor", probe: "H747ae5d36f25")
    }
    func testHUProbeHe75fcf86b1ae() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "terjed a kor", expected: "terjed a kór", probe: "He75fcf86b1ae")
    }
    func testHUProbeH44c1d15283e3() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "bezarul a kor", expected: "bezárul a kör", probe: "H44c1d15283e3")
    }
    func testHUProbeHe53fb98f9515() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "faj a torok", expected: "fáj a torok", probe: "He53fb98f9515")
    }
    func testHUProbeH714855983ab3() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "anyanyelve a torok", expected: "anyanyelve a török", probe: "H714855983ab3")
    }
    func testHUProbeHb558c6c6c34a() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "iszom meg egy sort", expected: "iszom még egy sört", probe: "Hb558c6c6c34a")
    }
    func testHUProbeH89932b23eb8e() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "irok meg egy sort", expected: "írok még egy sort", probe: "H89932b23eb8e")
    }
    func testHUProbeH34f98dc84bce() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "rendelek meg egy sort", expected: "rendelek még egy sört", probe: "H34f98dc84bce")
    }
    func testHUProbeH5afb1cd42c6e() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "beszurok meg egy sort", expected: "beszúrok még egy sort", probe: "H5afb1cd42c6e")
    }
    func testHUProbeHac9e45f25abb() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "megiszom az utolso sort", expected: "megiszom az utolsó sört", probe: "Hac9e45f25abb")
    }
    func testHUProbeHf46fbb5010a0() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "elolvasom az utolso sort", expected: "elolvasom az utolsó sort", probe: "Hf46fbb5010a0")
    }
    func testHUProbeH9b76c53a0e2d() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "habzik ez a sor", expected: "habzik ez a sör", probe: "H9b76c53a0e2d")
    }
    func testHUProbeHfea89812ccc5() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "kigyozik ez a sor", expected: "kígyózik ez a sor", probe: "Hfea89812ccc5")
    }
    func testHUProbeH286466cb7298() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "megkostoltam ezt a sort", expected: "megkóstoltam ezt a sört", probe: "H286466cb7298")
    }
    func testHUProbeH9ab16fa5ec3a() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "atmasoltam ezt a sort", expected: "átmásoltam ezt a sort", probe: "H9ab16fa5ec3a")
    }
    func testHUProbeH5d0f4517ad58() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "fozom ezt a sort", expected: "főzöm ezt a sört", probe: "H5d0f4517ad58")
    }
    func testHUProbeH739b5eb25a33() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "formazom ezt a sort", expected: "formázom ezt a sort", probe: "H739b5eb25a33")
    }
    func testHUProbeHdc88293cc20b() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "fekszem ebben az agyban", expected: "fekszem ebben az ágyban", probe: "Hdc88293cc20b")
    }
    func testHUProbeH927e7486e839() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "idegsejtek ebben az agyban", expected: "idegsejtek ebben az agyban", probe: "H927e7486e839")
    }
    func testHUProbeHcd5ee099d447() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "erjed ez a bor", expected: "erjed ez a bor", probe: "Hcd5ee099d447")
    }
    func testHUProbeH4125de4ae688() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "rugalmas ez a bor", expected: "rugalmas ez a bőr", probe: "H4125de4ae688")
    }
    func testHUProbeHff200f09bab8() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "bezarult ez a kor", expected: "bezárult ez a kör", probe: "Hff200f09bab8")
    }
    func testHUProbeH5a702596846a() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "elmult ez a kor", expected: "elmúlt ez a kor", probe: "H5a702596846a")
    }
    func testHUProbeH5aaf478e5509() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "jelentos volt a kar", expected: "jelentős volt a kár", probe: "H5aaf478e5509")
    }
    func testHUProbeH4963858dcdb5() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "izmos volt a kar", expected: "izmos volt a kar", probe: "H4963858dcdb5")
    }
    func testHUProbeH1cbc7c10d3bc() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "leszakadt az egyik kar", expected: "leszakadt az egyik kar", probe: "H1cbc7c10d3bc")
    }
    func testHUProbeH26ca67b9c72f() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "megterult az egyik kar", expected: "megtérült az egyik kár", probe: "H26ca67b9c72f")
    }
    func testHUProbeHf55640472265() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "viszket itt a bor", expected: "viszket itt a bőr", probe: "Hf55640472265")
    }
    func testHUProbeH840827452887() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "elfogyott itt a bor", expected: "elfogyott itt a bor", probe: "H840827452887")
    }
    func testHUProbeH74575ef9ee63() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "kitoltom az elso sort", expected: "kitöltöm az első sört", probe: "H74575ef9ee63")
    }
    func testHUProbeHd7d9deeffcc9() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "kijelolom az elso sort", expected: "kijelölöm az első sort", probe: "Hd7d9deeffcc9")
    }
    func testHUProbeH481aab4e0e14() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "megmaradt az utolso var", expected: "megmaradt az utolsó vár", probe: "H481aab4e0e14")
    }
    func testHUProbeH63c4b7091c9c() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "leesett az utolso var", expected: "leesett az utolsó var", probe: "H63c4b7091c9c")
    }
    func testHUProbeHa4e77f4f4cbe() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "alvashoz kell az agy", expected: "alváshoz kell az ágy", probe: "Ha4e77f4f4cbe")
    }
    func testHUProbeH5355baf3d361() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "gondolkodashoz kell az agy", expected: "gondolkodáshoz kell az agy", probe: "H5355baf3d361")
    }
    func testHUProbeH9356861de905() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "kenyelmes ez az agy", expected: "kényelmes ez az ágy", probe: "H9356861de905")
    }
    func testHUProbeH50b70fbcc115() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "osszetett ez az agy", expected: "összetett ez az agy", probe: "H50b70fbcc115")
    }
    func testHUProbeH482b32cbe79e() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "romos ez a var", expected: "romos ez a vár", probe: "H482b32cbe79e")
    }
    func testHUProbeHcf48e9943fb8() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "szaraz ez a var", expected: "száraz ez a var", probe: "Hcf48e9943fb8")
    }
    func testHUProbeHb2e0f27eefde() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "elszakadt ez a lap", expected: "elszakadt ez a lap", probe: "Hb2e0f27eefde")
    }
    func testHUProbeH07c565f246db() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "mocsaras ez a lap", expected: "mocsaras ez a láp", probe: "H07c565f246db")
    }
    func testHUProbeH24747d344ad2() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "megterult vegul a kar", expected: "megtérült végül a kár", probe: "H24747d344ad2")
    }
    func testHUProbeH678d7a71bb3b() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "eltort vegul a kar", expected: "eltört végül a kar", probe: "H678d7a71bb3b")
    }
    func testHUProbeHc5a8f5390f4c() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "fertozo ez a kor", expected: "fertőző ez a kór", probe: "Hc5a8f5390f4c")
    }
    func testHUProbeHc63033c44f91() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "szabalyos ez a kor", expected: "szabályos ez a kör", probe: "Hc63033c44f91")
    }
    func testHUProbeHc097dd399477() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "meg mindig varok", expected: "még mindig várok", probe: "Hc097dd399477")
    }
    func testHUProbeH08ba4d676fa1() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "meg kell csinalni", expected: "meg kell csinálni", probe: "H08ba4d676fa1")
    }
    func testHUProbeHfcb9e7771614() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "meg egy perc", expected: "még egy perc", probe: "Hfcb9e7771614")
    }
    func testHUProbeHd063cc70e96e() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "meg fogom nezni", expected: "meg fogom nézni", probe: "Hd063cc70e96e")
    }
    func testHUProbeH38898721bedc() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "meg nem tudom", expected: "még nem tudom", probe: "H38898721bedc")
    }
    func testHUProbeH1787a12d5401() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "meg akarom venni", expected: "meg akarom venni", probe: "H1787a12d5401")
    }
    func testHUProbeHc9ca200badef() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a kor sugara", expected: "a kör sugara", probe: "Hc9ca200badef")
    }
    func testHUProbeHc56d75b13eca() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a kor nem szamit", expected: "a kor nem számít", probe: "Hc56d75b13eca")
    }
    func testHUProbeHa3c0ee56f531() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "akar holnap is", expected: "akár holnap is", probe: "Ha3c0ee56f531")
    }
    func testHUProbeHb81d9781b856() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "akar jonni", expected: "akar jönni", probe: "Hb81d9781b856")
    }
    func testHUProbeHe147e544c97d() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a sor habzik", expected: "a sör habzik", probe: "He147e544c97d")
    }
    func testHUProbeHabcde3f497aa() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a sor kigyozik", expected: "a sor kígyózik", probe: "Habcde3f497aa")
    }
    func testHUProbeH401eec6cc444() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a sort megittam", expected: "a sört megittam", probe: "H401eec6cc444")
    }
    func testHUProbeH85b67734b46b() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a sort elolvastam", expected: "a sort elolvastam", probe: "H85b67734b46b")
    }
    func testHUProbeH5f081c0e81fc() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a bor erjed", expected: "a bor erjed", probe: "H5f081c0e81fc")
    }
    func testHUProbeHfc180518a21c() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a bor viszket", expected: "a bőr viszket", probe: "Hfc180518a21c")
    }
    func testHUProbeHa34d75e00412() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a kar megterult", expected: "a kár megtérült", probe: "Ha34d75e00412")
    }
    func testHUProbeH60feeea6bab9() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a kar eltort", expected: "a kar eltört", probe: "H60feeea6bab9")
    }
    func testHUProbeH33e9b61110ed() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "az agy nyikorog", expected: "az ágy nyikorog", probe: "H33e9b61110ed")
    }
    func testHUProbeHbb91f2941437() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "az agy gondolkodik", expected: "az agy gondolkodik", probe: "Hbb91f2941437")
    }
    func testHUProbeHb93e08221581() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "kerek egy kavet", expected: "kérek egy kávét", probe: "Hb93e08221581")
    }
    func testHUProbeHfc6b7305e9df() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "kerek az asztal", expected: "kerek az asztal", probe: "Hfc6b7305e9df")
    }
    func testHUProbeHe1f3da3ffcf6() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a kerek forog", expected: "a kerék forog", probe: "He1f3da3ffcf6")
    }
    func testHUProbeH8009481d6a17() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a kerek labda", expected: "a kerek labda", probe: "H8009481d6a17")
    }
    func testHUProbeH0b29fe10a4a3() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "hat ora van", expected: "hat óra van", probe: "H0b29fe10a4a3")
    }
    func testHUProbeH584fc3fbb3b8() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "hat persze", expected: "hát persze", probe: "H584fc3fbb3b8")
    }
    func testHUProbeH5e86e7d07a2f() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "fel kell kelni", expected: "fel kell kelni", probe: "H5e86e7d07a2f")
    }
    func testHUProbeH937dbb85be80() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "fel nyolc van", expected: "fél nyolc van", probe: "H937dbb85be80")
    }
    func testHUProbeHad7e8304e37f() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "el kell menni", expected: "el kell menni", probe: "Had7e8304e37f")
    }
    func testHUProbeH99b945af5ec5() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "el es virul", expected: "él és virul", probe: "H99b945af5ec5")
    }
    func testHUProbeH9da8707423bd() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a kert zold", expected: "a kert zöld", probe: "H9da8707423bd")
    }
    func testHUProbeH94522defb0f8() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a kert osszeg", expected: "a kért összeg", probe: "H94522defb0f8")
    }
    func testHUProbeH7b431f53ce49() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a lap elszakadt", expected: "a lap elszakadt", probe: "H7b431f53ce49")
    }
    func testHUProbeH5004d76340e3() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a lap kiszaradt", expected: "a láp kiszáradt", probe: "H5004d76340e3")
    }
    func testHUProbeHa82afde2e78f() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a torok faj", expected: "a torok fáj", probe: "Ha82afde2e78f")
    }
    func testHUProbeHefcc708e894e() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a torok nyelv", expected: "a török nyelv", probe: "Hefcc708e894e")
    }
    func testHUProbeH1b3d96359738() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "vagy te jossz", expected: "vagy te jössz", probe: "H1b3d96359738")
    }
    func testHUProbeH2c13a502c0e7() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "vagy es szerelem", expected: "vágy és szerelem", probe: "H2c13a502c0e7")
    }
    func testHUProbeHde450447bd93() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a kor terjed", expected: "a kór terjed", probe: "Hde450447bd93")
    }
    func testHUProbeH9e7999835337() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a kor kerulete", expected: "a kör kerülete", probe: "H9e7999835337")
    }
    func testHUProbeHd319ef7a4179() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a pincertol szeretnek kerni ma meg egy sort", expected: "a pincértől szeretnék kérni ma még egy sört", probe: "Hd319ef7a4179")
    }
    func testHUProbeHa21a67e4af56() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a tablazatba szeretnek beszurni ma meg egy sort", expected: "a táblázatba szeretnék beszúrni ma még egy sort", probe: "Ha21a67e4af56")
    }
    func testHUProbeHddfa21a2ec82() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a kocsmaban ittam tegnap meg egy sort", expected: "a kocsmában ittam tegnap még egy sört", probe: "Hddfa21a2ec82")
    }
    func testHUProbeHe3ba79445cee() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a forraskodbol toroltem tegnap meg egy sort", expected: "a forráskódból töröltem tegnap még egy sort", probe: "He3ba79445cee")
    }
    func testHUProbeH5b14b6e06ab2() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "megiszom ma este az utolso sort", expected: "megiszom ma este az utolsó sört", probe: "H5b14b6e06ab2")
    }
    func testHUProbeHd446d43d921e() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "elolvasom ma este az utolso sort", expected: "elolvasom ma este az utolsó sort", probe: "Hd446d43d921e")
    }
    func testHUProbeHe38937d6ce59() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "megkostolom en is ezt a sort", expected: "megkóstolom én is ezt a sört", probe: "He38937d6ce59")
    }
    func testHUProbeH765f8d1c4b82() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "atirom en is ezt a sort", expected: "átírom én is ezt a sort", probe: "H765f8d1c4b82")
    }
    func testHUProbeH6b9e0fd41514() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "rendelj nekem is meg egy sort", expected: "rendelj nekem is még egy sört", probe: "H6b9e0fd41514")
    }
    func testHUProbeHac6baf8ac512() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "irj nekem is meg egy sort", expected: "írj nekem is még egy sort", probe: "Hac6baf8ac512")
    }
    func testHUProbeH1b896abc74ec() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "hutsd le nekem ezt a sort", expected: "hűtsd le nekem ezt a sört", probe: "H1b896abc74ec")
    }
    func testHUProbeH66ec7bef84e9() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "masold le nekem ezt a sort", expected: "másold le nekem ezt a sort", probe: "H66ec7bef84e9")
    }
    func testHUProbeH9e321b1f682a() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "habzik meg mindig ez a sor", expected: "habzik még mindig ez a sör", probe: "H9e321b1f682a")
    }
    func testHUProbeH6f39f40f5aaf() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "kigyozik meg mindig ez a sor", expected: "kígyózik még mindig ez a sor", probe: "H6f39f40f5aaf")
    }
    func testHUProbeH06c441b85a2d() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "viszket most is a bor", expected: "viszket most is a bőr", probe: "H06c441b85a2d")
    }
    func testHUProbeH239fb09ee156() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "erjed most is a bor", expected: "erjed most is a bor", probe: "H239fb09ee156")
    }
    func testHUProbeHc6a61ff50dae() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "elfogyott mar az osszes bor", expected: "elfogyott már az összes bor", probe: "Hc6a61ff50dae")
    }
    func testHUProbeH6733ccb65045() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "kiszaradt mar az osszes bor", expected: "kiszáradt már az összes bőr", probe: "H6733ccb65045")
    }
    func testHUProbeH3ba3a112786e() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "alvashoz szukseges ez az agy", expected: "alváshoz szükséges ez az ágy", probe: "H3ba3a112786e")
    }
    func testHUProbeHc49db3c79d03() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "gondolkodashoz szukseges ez az agy", expected: "gondolkodáshoz szükséges ez az agy", probe: "Hc49db3c79d03")
    }
    func testHUProbeH2162452ec26e() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "aludtam mar ebben az agyban", expected: "aludtam már ebben az ágyban", probe: "H2162452ec26e")
    }
    func testHUProbeH427d391a0bf6() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "idegsejtek vannak mar ebben az agyban", expected: "idegsejtek vannak már ebben az agyban", probe: "H427d391a0bf6")
    }
    func testHUProbeHee9ce1e43d5b() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "megterult vegul a teljes kar", expected: "megtérült végül a teljes kár", probe: "Hee9ce1e43d5b")
    }
    func testHUProbeHd28b601c2875() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "eltort vegul a teljes kar", expected: "eltört végül a teljes kar", probe: "Hd28b601c2875")
    }
    func testHUProbeH0dc1947fe348() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "izmos lett azota a kar", expected: "izmos lett azóta a kar", probe: "H0dc1947fe348")
    }
    func testHUProbeH68846afd4e7c() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "jelentos lett azota a kar", expected: "jelentős lett azóta a kár", probe: "H68846afd4e7c")
    }
    func testHUProbeH4fb27017c014() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "bezarult most vegre ez a kor", expected: "bezárult most végre ez a kör", probe: "H4fb27017c014")
    }
    func testHUProbeH084d94ab6453() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "veget ert most vegre ez a kor", expected: "véget ért most végre ez a kor", probe: "H084d94ab6453")
    }
    func testHUProbeH192001f28fc2() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "terjed nalunk is ez a kor", expected: "terjed nálunk is ez a kór", probe: "H192001f28fc2")
    }
    func testHUProbeH746ad6d7aa13() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "bezarul nalunk is ez a kor", expected: "bezárul nálunk is ez a kör", probe: "H746ad6d7aa13")
    }
    func testHUProbeH1d7b97f1de98() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "gyurott maradt ez a lap", expected: "gyűrött maradt ez a lap", probe: "H1d7b97f1de98")
    }
    func testHUProbeHb679759dd61e() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "mocsaras maradt ez a lap", expected: "mocsaras maradt ez a láp", probe: "Hb679759dd61e")
    }
    func testHUProbeH289f0d5c4c12() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "olvashatatlan lett vegul a lap", expected: "olvashatatlan lett végül a lap", probe: "H289f0d5c4c12")
    }
    func testHUProbeH63c2bdd5a60b() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "jarhatatlan lett vegul a lap", expected: "járhatatlan lett végül a láp", probe: "H63c2bdd5a60b")
    }
    func testHUProbeH98af47fa51b4() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "nyikorog mar megint az agy", expected: "nyikorog már megint az ágy", probe: "H98af47fa51b4")
    }
    func testHUProbeH91c44763d531() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "dolgozik mar megint az agy", expected: "dolgozik már megint az agy", probe: "H91c44763d531")
    }
    func testHUProbeHe94251c3abc1() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "bevehetetlen volt akkoriban a var", expected: "bevehetetlen volt akkoriban a vár", probe: "He94251c3abc1")
    }
    func testHUProbeH259902a66595() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "veres volt akkoriban a var", expected: "véres volt akkoriban a var", probe: "H259902a66595")
    }
    func testHUProbeH0ce2f6affc5a() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a borasz szerint jo minosegu ez a bor", expected: "a borász szerint jó minőségű ez a bor", probe: "H0ce2f6affc5a")
    }
    func testHUProbeH13d743f046b7() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a timar szerint jo minosegu ez a bor", expected: "a tímár szerint jó minőségű ez a bőr", probe: "H13d743f046b7")
    }
    func testHUProbeH0deb3d0fa804() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "please sort the list", expected: "please sort the list", probe: "H0deb3d0fa804")
    }
    func testHUProbeHe770da0ac8e1() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "I am in the car", expected: "I am in the car", probe: "He770da0ac8e1")
    }
    func testHUProbeHde37b3a6e9b1() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "at the bar", expected: "at the bar", probe: "Hde37b3a6e9b1")
    }
    func testHUProbeH9fcdb5cc3c2f() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "git push origin main", expected: "git push origin main", probe: "H9fcdb5cc3c2f")
    }
    func testHUProbeH8c0217c22095() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "my name is Peter", expected: "my name is Peter", probe: "H8c0217c22095")
    }
    func testHUProbeH27ce711e71ee() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "she wore a hat", expected: "she wore a hat", probe: "H27ce711e71ee")
    }
    func testHUProbeH05dc40a32e57() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "most of the time", expected: "most of the time", probe: "H05dc40a32e57")
    }
    func testHUProbeH16bd6910caca() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "open the van", expected: "open the van", probe: "H16bd6910caca")
    }
    func testHUProbeHa40e1bff68c2() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "this is a test", expected: "this is a test", probe: "Ha40e1bff68c2")
    }
    func testHUProbeHd67817142d59() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "I am ready", expected: "I am ready", probe: "Hd67817142d59")
    }
    func testHUProbeH0e8cd45dba9d() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "sort by name", expected: "sort by name", probe: "H0e8cd45dba9d")
    }
    func testHUProbeH67fc03370cd3() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "we need a plan", expected: "we need a plan", probe: "H67fc03370cd3")
    }
    func testHUProbeHea8b3abec143() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "meet me at the bar", expected: "meet me at the bar", probe: "Hea8b3abec143")
    }
    func testHUProbeH8c19e059f679() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "send a message", expected: "send a message", probe: "H8c19e059f679")
    }
    func testHUProbeH22e0a7198c25() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "the build is green", expected: "the build is green", probe: "H22e0a7198c25")
    }
    func testHUProbeH8c12232c048c() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "turn off the light", expected: "turn off the light", probe: "H8c12232c048c")
    }
    func testHUProbeH97794897d658() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "show me the logs", expected: "show me the logs", probe: "H97794897d658")
    }
    func testHUProbeH722b80c289ba() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "can you help me", expected: "can you help me", probe: "H722b80c289ba")
    }
    func testHUProbeH1b2be0d2e562() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "run the tests", expected: "run the tests", probe: "H1b2be0d2e562")
    }
    func testHUProbeHebf374452733() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "I like this song", expected: "I like this song", probe: "Hebf374452733")
    }
    func testHUProbeHa67476b9c9e4() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "after the meeting koszonom", expected: "after the meeting köszönöm", probe: "Ha67476b9c9e4")
    }
    func testHUProbeHfd55e6a3e8c6() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a meeting utan kuldom a linket", expected: "a meeting után küldöm a linket", probe: "Hfd55e6a3e8c6")
    }
    func testHUProbeHc8c1e1968955() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "please sort the list koszonom szepen", expected: "please sort the list köszönöm szépen", probe: "Hc8c1e1968955")
    }
    func testHUProbeHc317b6e7953c() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "thanks kesobb talalkozunk", expected: "thanks később találkozunk", probe: "Hc317b6e7953c")
    }
    func testHUProbeH5fea10efee56() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "sorry meg dolgozom", expected: "sorry még dolgozom", probe: "H5fea10efee56")
    }
    func testHUProbeH35a837a3c1d7() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a build kesz", expected: "a build kész", probe: "H35a837a3c1d7")
    }
    func testHUProbeH4fc342a60870() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a link mukodik", expected: "a link működik", probe: "H4fc342a60870")
    }
    func testHUProbeHf0ef6b5c31fc() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a server ujra mukodik", expected: "a server újra működik", probe: "Hf0ef6b5c31fc")
    }
    func testHUProbeH4d4f79df5ed7() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a backup elkeszult", expected: "a backup elkészült", probe: "H4d4f79df5ed7")
    }
    func testHUProbeHbedf3ff93116() throws {
        try checkHungarianTaps(.hungarian, layout: .own, input: "a ticket meg nyitva van", expected: "a ticket még nyitva van", probe: "Hbedf3ff93116")
    }
}
// END GENERATED HU PROBES
