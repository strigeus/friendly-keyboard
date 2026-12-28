import AppKit

/// What the user has written before, kept only on this Mac.
final class PersonalModel: Codable {
    var words: [String: Int] = [:]
    var pairs: [String: Int] = [:]
    var triples: [String: Int] = [:]
    var blocked: Set<String> = []

    static let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Friendly Keyboard/learned.json")
    static func load(_ url: URL = url) -> PersonalModel {
        (try? JSONDecoder().decode(PersonalModel.self, from: Data(contentsOf: url))) ?? PersonalModel()
    }
    func save(_ url: URL = url) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    private static let disk = DispatchQueue(label: "learned-words", qos: .utility)
    func saveInBackground() {
        let copy = PersonalModel(); copy.words = words; copy.pairs = pairs; copy.triples = triples; copy.blocked = blocked
        Self.disk.async { copy.save() }
    }
    /// `history` holds the preceding words of the same sentence, lowercased.
    func learn(_ word: String, after history: [String]) {
        guard Self.isLearnable(word) else { return }
        // "The" at the start of a sentence is the same word as "the".
        let w = history.isEmpty && word.dropFirst() == word.dropFirst().lowercased()[...] && words[word] == nil ? word.lowercased() : word
        words[w, default: 0] += 1
        if let a = history.last { pairs["\(a) \(w)", default: 0] += 1 }
        if history.count > 1 { triples["\(history[history.count - 2]) \(history[history.count - 1]) \(w)", default: 0] += 1 }
        if words.count > 30_000 { words = words.filter { $0.value > 1 } }
        if pairs.count > 80_000 { pairs = pairs.filter { $0.value > 1 } }
        if triples.count > 80_000 { triples = triples.filter { $0.value > 1 } }
    }
    func unlearn(_ word: String, after history: [String]) {
        let w = words[word] != nil ? word : word.lowercased()
        func less(_ t: inout [String: Int], _ k: String) { if let n = t[k] { t[k] = n > 1 ? n - 1 : nil } }
        less(&words, w)
        if let a = history.last { less(&pairs, "\(a) \(w)") }
        if history.count > 1 { less(&triples, "\(history[history.count - 2]) \(history[history.count - 1]) \(w)") }
    }
    static func isLearnable(_ w: String) -> Bool {
        !w.isEmpty && w.count <= 30 && w.first!.isLetter && w.allSatisfy { $0.isLetter || "'’-".contains($0) }
    }
    func forget() { words = [:]; pairs = [:]; triples = [:]; blocked = [] }
}

/// Splits the text before the cursor into the sentence's finished words and the word being typed.
struct TypingContext: Equatable {
    var recent: [String]        // last finished words, for language detection
    var sentence: [String]      // finished words in this sentence, lowercased
    var prefix: String
    var startsSentence: Bool { sentence.isEmpty }
    let text: String            // the last part, for the spell checker
    let full: String            // more of it, for the language model
    var window = ""             // where it is

    static func isWordCharacter(_ c: Character) -> Bool { c.isLetter || c.isNumber || "'’-_".contains(c) }

    init(_ raw: String) {
        full = String(raw.suffix(2000)); text = String(full.suffix(400))
        prefix = String(text.reversed().prefix(while: Self.isWordCharacter).reversed())
        let done = text.dropLast(prefix.count)
        func words(_ s: Substring) -> [String] {
            s.split(whereSeparator: { !Self.isWordCharacter($0) }).map { $0.lowercased().replacingOccurrences(of: "’", with: "'") }
        }
        recent = Array(words(done).suffix(14))
        let tail = done.split(omittingEmptySubsequences: false, whereSeparator: { ".!?\n\r".contains($0) }).last ?? ""
        sentence = words(tail)
    }
}

/// A language of Apple's spell checker, such as "en", "sv" or "pt_BR".
struct Language: Hashable {
    var code: String
    init(_ code: String) { self.code = code }
    static let english = Language("en"), swedish = Language("sv")
    /// "en" for "en_GB": the built-in word lists serve every variety.
    var base: String { String(code.prefix { $0 != "_" }) }
    /// Letters that tell a language from others which do not have them.
    var letters: Set<Character> {
        Set(["sv": "åäö", "fi": "åäö", "da": "åæø", "nb": "åæø", "nn": "åæø", "is": "áðéíóúýþæö", "de": "äöüß", "nl": "ëï", "fr": "àâçéèêëîïôùûœ", "es": "áéíñóúü", "pt": "áâãàçéêíóôõú",
             "it": "àèéìòù", "pl": "ąćęłńóśźż", "cs": "áčďéěíňóřšťúůýž", "tr": "çğıöşü", "ro": "ăâîșț", "hu": "áéíóöőúüű", "lt": "ąčęėįšųūž", "sl": "čšž", "ga": "áéíóú"][base] ?? "")
    }
    var name: String { Locale.current.localizedString(forIdentifier: code) ?? code }

    /// Everything this Mac can check, without the regional varieties of a language that is there itself.
    static let available: [String] = NSSpellChecker.shared.availableLanguages
    static var offered: [Language] {
        available.map { Language($0) }.filter { !$0.code.contains("_") || !available.contains($0.base) }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    /// The languages chosen for this Mac, as far as they can be checked: "sv-SE" is "sv" and "pt-BR" is "pt_BR".
    static func matching(_ preferred: [String], in available: [String]) -> [String] {
        var out: [String] = []
        for p in preferred {
            let parts = p.split(whereSeparator: { "-_".contains($0) }).map(String.init), region = parts.count > 1 ? parts.last! : ""
            let found = [parts[0] + "_" + region, parts[0]].first(where: available.contains) ?? available.first { $0.hasPrefix(parts[0] + "_") }
            if let found, !out.contains(found) { out.append(found) }
        }
        return out.isEmpty ? ["en"] : Array(out.prefix(3))
    }
}

/// Remembers which language is written in each window, until the keyboard quits.
struct WindowLanguages {
    private struct Habit { var signs: [Language: Double] = [:], language: Language?, used = 0 }
    private var habits: [String: Habit] = [:], clock = 0
    /// One foreign word changes nothing; after a couple every language is offered, and soon only the new one.
    mutating func update(_ window: String, _ signs: [Language: Double]) -> Language? {
        var h = habits[window] ?? Habit()
        clock += 1; h.used = clock
        let fresh = signs.values.reduce(0, +)
        // Little text here yet: what was written in this window before still counts.
        let old = max(0, 1 - fresh / 3)
        let sum = signs.merging(h.signs.mapValues { $0 * old }, uniquingKeysWith: +), total = sum.values.reduce(0, +)
        if total > 0 {
            if let l = h.language, sum[l, default: 0] / total < 0.6 { h.language = nil }
            if h.language == nil, total >= 1.5, let top = sum.max(by: { $0.value < $1.value }) { h.language = top.value / total >= 0.8 ? top.key : nil }
        }
        if fresh >= 1.5 { h.signs = signs.mapValues { 2 * $0 / fresh } }
        habits[window] = h
        if habits.count > 300, let oldest = habits.min(by: { $0.value.used < $1.value.used })?.key { habits[oldest] = nil }
        return h.language
    }
}

final class SuggestionEngine {
    var model: PersonalModel
    var languages: [Language] = [.english, .swedish]
    var allowsEmoji = false
    var keepsWindowLanguage = true
    private var habits = WindowLanguages()
    private var only: Language?                 // the language of this window, once it is clear
    private var active: [Language] { only.map { [$0] } ?? languages }
    private let checker = NSSpellChecker.shared
    // Built-in lists of ordinary words, by base language. Other languages do without.
    private let core: [String: [String]] = ["en": WordData.english, "sv": WordData.swedish]
    private let coreRank: [String: [String: Int]]
    private let next: [String: [String: [String]]]
    private var validity: [String: Bool] = [:]

    private let queue: DispatchQueue

    /// All calls must come from `queue`.
    init(model: PersonalModel, queue: DispatchQueue = .main) {
        self.model = model; self.queue = queue; lm = LanguageModel(queue: queue)
        func rank(_ l: [String]) -> [String: Int] { Dictionary(l.enumerated().map { ($1.lowercased(), $0) }, uniquingKeysWith: min) }
        coreRank = ["en": rank(WordData.english), "sv": rank(WordData.swedish)]
        func split(_ d: [String: String]) -> [String: [String]] { d.mapValues { $0.split(separator: " ").map(String.init) } }
        next = ["en": split(WordData.englishNext), "sv": split(WordData.swedishNext)]
        checker.automaticallyIdentifiesLanguages = false
    }

    func isWord(_ w: String, _ l: Language) -> Bool {
        let key = l.code + " " + w
        if let v = validity[key] { return v }
        if validity.count > 5000 { validity.removeAll() }
        let v = checker.checkSpelling(of: w, startingAt: 0, language: l.code, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        validity[key] = v
        return v
    }

    private func isOrdinary(_ w: String, _ l: Language) -> Bool { coreRank[l.base]?[w] != nil }
    /// Which languages a word points to, and how strongly. Nothing if it fits all of them, or none.
    private func signs(_ w: String, longerThan n: Int) -> (languages: [Language], strength: Double) {
        let own = languages.filter { l in w.contains(where: l.letters.contains) }
        if !own.isEmpty, own.count < languages.count { return (own, 1) }
        func telling(_ found: [Language], _ s: Double) -> ([Language], Double) { found.count < languages.count ? (found, s) : ([], 0) }
        // A language without a word list is judged by its dictionary.
        let ordinary = languages.filter { coreRank[$0.base] != nil ? isOrdinary(w, $0) : w.count == 1 || isWord(w, $0) }
        if !ordinary.isEmpty { return telling(ordinary, 1) }
        guard w.count > n else { return ([], 0) }
        return telling(languages.filter { isWord(w, $0) }, 0.7)
    }
    /// Signs of each language in the last words, the newest counting most.
    func evidence(_ c: TypingContext) -> [Language: Double] {
        var out: [Language: Double] = [:], weight = 1.0
        for w in c.recent.reversed() where !w.contains(where: \.isNumber) {
            let (found, s) = signs(w, longerThan: 3)
            for l in found { out[l, default: 0] += s * weight / Double(found.count) }
            weight *= 0.75
        }
        return out
    }
    func findWindowLanguage(_ c: TypingContext) -> Language? {
        guard keepsWindowLanguage, languages.count > 1 else { return nil }
        let l = habits.update(c.window, evidence(c))
        return l.flatMap { languages.contains($0) ? $0 : nil }          // it may have been turned off since
    }
    /// Whether a word suits the language of this window. Names and words in both languages do.
    private func suits(_ w: String, _ p: Double, _ c: TypingContext) -> Bool {
        guard let l = only else { return true }
        let k = w.lowercased(), others = languages.filter { $0 != l }
        if isOrdinary(k, l) { return true }
        if k.contains(where: { ch in !l.letters.contains(ch) && others.contains { $0.letters.contains(ch) } }) { return false }
        if others.contains(where: { isOrdinary(k, $0) }) { return !c.sentence.isEmpty && p > 0.02 && isWord(k, l) }
        return isWord(w, l) || !others.contains { isWord(w, $0) }
    }

    /// How much each language should count, judged from the last few words.
    func weights(_ c: TypingContext) -> [Language: Double] {
        guard active.count > 1 else { return Dictionary(uniqueKeysWithValues: active.map { ($0, 1) }) }
        var score: [Language: Double] = Dictionary(uniqueKeysWithValues: active.map { ($0, 0.4) })
        var weight = 1.0
        for w in c.recent.reversed() {
            let (found, s) = signs(w, longerThan: 2), letters = found.contains { l in w.contains(where: l.letters.contains) }
            for l in found { score[l]! += s * weight * (letters ? 2 : 1) }
            weight *= 0.85
        }
        let typed = c.prefix.lowercased(), own = active.filter { l in typed.contains(where: l.letters.contains) }
        if own.count < active.count { for l in own { score[l]! += 4 } }
        let sharpened = score.mapValues { pow($0, 1.8) }
        let total = sharpened.values.reduce(0, +)
        return sharpened.mapValues { $0 / total }
    }

    // MARK: Ranking
    /// A fixed order: the spelling used most decides between "Solo" and "solo", never chance.
    private static func oftenFirst(_ a: (key: String, value: Int), _ b: (key: String, value: Int)) -> Bool { a.value == b.value ? a.key < b.key : a.value > b.value }

    private struct Pool {
        var scores: [String: Double] = [:], display: [String: String] = [:]
        mutating func add(_ word: String, _ s: Double) {
            let w = word.replacingOccurrences(of: "’", with: "'"), k = w.lowercased()
            guard !k.isEmpty else { return }
            scores[k, default: 0] += s
            // Prefer the spelling with capitals (names, "I'm") only if nothing else has been offered.
            if display[k] == nil { display[k] = w }
        }
        func ranked() -> [String] { scores.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map { display[$0.key]! } }
    }

    private func addPersonalNext(_ pool: inout Pool, _ c: TypingContext, prefix: String = "") {
        guard let last = c.sentence.last else { return }
        func scan(_ table: [String: Int], _ head: String, _ factor: Double) {
            let start = (head + " " + prefix).lowercased()
            for (k, n) in table.filter({ $0.key.hasPrefix(head + " ") && $0.key.lowercased().hasPrefix(start) }).sorted(by: Self.oftenFirst) {
                pool.add(String(k.dropFirst(head.count + 1)), factor * log2(1 + Double(n)))
            }
        }
        scan(model.pairs, last, 1.6)
        if c.sentence.count > 1 { scan(model.triples, c.sentence.suffix(2).joined(separator: " "), 2.6) }
    }

    private func knownNext(_ l: Language, _ c: TypingContext) -> [(String, Double)] {
        guard let table = next[l.base] else { return [] }
        var out: [(String, Double)] = []
        func add(_ key: String, _ s: Double) { for (i, w) in (table[key] ?? []).enumerated() { out.append((w, s / (1 + 0.25 * Double(i)))) } }
        if c.sentence.count > 1 { add(c.sentence.suffix(2).joined(separator: " "), 2.4) }
        if let w = c.sentence.last { add(w, 1.5) } else { add("", 1) }
        return out
    }

    /// Completions and corrections for the word being typed. Synchronous; a few milliseconds.
    func completions(_ c: TypingContext, limit: Int = 12) -> [String] {
        let typed = c.prefix.replacingOccurrences(of: "’", with: "'"), prefix = typed.lowercased()
        let w = weights(c)
        var pool = Pool()
        let ns = c.text as NSString
        let range = NSRange(location: ns.length - (c.prefix as NSString).length, length: (c.prefix as NSString).length)
        var found: [Language: Int] = [:]
        for l in active {
            let p = w[l]!
            let list = checker.completions(forPartialWordRange: range, in: c.text, language: l.code, inSpellDocumentWithTag: 0) ?? []
            var i = 0
            var stems = Set<String>()
            for word in list where !word.hasSuffix("'s") && !word.hasSuffix("’s") && word.lowercased().hasPrefix(prefix) {
                // Rare words that only repeat an earlier one with another ending should not fill the bar.
                let k = word.lowercased(), rare = !isOrdinary(k, l)
                let repeats = rare && !stems.insert(String(k.prefix(prefix.count + 2))).inserted
                pool.add(word, p * (repeats ? 0.25 : 1.1) / (1 + 0.3 * Double(i))); i += 1
            }
            found[l, default: 0] += i
            let common = core[l.base] ?? [], total = Double(common.count)
            var n = 0
            for (r, word) in common.enumerated() where n < 12 {
                let k = word.lowercased()
                if k.hasPrefix(prefix) { pool.add(word, p * (2.4 - 1.3 * Double(r) / total) / (1 + 0.12 * Double(n))); n += 1 }
                // "trad" should still find "träd"
                else if prefix.count > 1, k.folding(options: .diacriticInsensitive, locale: nil).hasPrefix(prefix) { pool.add(word, p * 0.7 / (1 + 0.2 * Double(n))); n += 1 }
            }
            found[l, default: 0] += n
            for (word, s) in knownNext(l, c) where word.lowercased().hasPrefix(prefix) { pool.add(word, p * s * 2.2) }
        }
        for (word, n) in model.words.filter({ $0.key.count > prefix.count && $0.key.lowercased().hasPrefix(prefix) }).sorted(by: Self.oftenFirst) {
            // One-off words that no dictionary knows are probably typos.
            if n > 1 || languages.contains(where: { isWord(word, $0) }) { pool.add(word, min(3.2, 0.7 * log2(1 + Double(n)))) }
        }
        addPersonalNext(&pool, c, prefix: prefix)

        let known = model.words[prefix, default: 0] > 1 || languages.contains { isWord(typed, $0) }
        if prefix.count > 2, !known, !prefix.contains(where: \.isNumber) {
            for l in active {
                for (i, g) in (checker.guesses(forWordRange: range, in: c.text, language: l.code, inSpellDocumentWithTag: 0) ?? []).prefix(4).enumerated() {
                    let common = isOrdinary(g.lowercased(), l)
                    pool.add(g, (common ? max(w[l]!, 0.35) * 1.6 : w[l]!) * (found[l] == 0 ? 2 : 0.5) / (1 + 0.5 * Double(i)))
                }
            }
        }
        return finish(pool, c, limit)
    }

    /// macOS stops the app if this one request, which looks up the keyboard layout, comes from another thread.
    /// The engine waits meanwhile, so the spell checker is never used from two threads at once.
    private func onMain(_ body: () -> Void) { if Thread.isMainThread { body() } else { DispatchQueue.main.sync(execute: body) } }

    /// Next-word predictions. The system's own predictions arrive asynchronously; they are waited for briefly, so the bar changes once and not twice.
    func nextWords(_ c: TypingContext, limit: Int = 12, completion: @escaping ([String]) -> Void) {
        let w = weights(c)
        var pool = Pool()
        addPersonalNext(&pool, c)
        for l in active {
            for (word, s) in knownNext(l, c) { pool.add(word, w[l]! * s) }
            for (i, word) in (core[l.base] ?? []).prefix(12).enumerated() { pool.add(word, w[l]! * 0.12 / (1 + 0.2 * Double(i))) }
        }
        let enough = min(0.25, 0.6 / Double(active.count))
        var pending = active.filter { w[$0]! > enough }
        var done = false
        func finishOnce() { if !done { done = true; completion(self.finish(pool, c, limit)) } }
        func ask() {
            guard !done, !pending.isEmpty else { return finishOnce() }
            let l = pending.removeFirst()
            onMain { [checker] in
            checker.setLanguage(l.code)
            checker.requestCandidates(forSelectedRange: NSRange(location: (c.text as NSString).length, length: 0), in: c.text,
                                      types: NSTextCheckingResult.CheckingType.spelling.rawValue | NSTextCheckingResult.CheckingType.correction.rawValue
                                        | NSTextCheckingResult.CheckingType.replacement.rawValue,
                                      options: nil, inSpellDocumentWithTag: 0) { _, results in
                let words = results.compactMap { $0.replacementString?.trimmingCharacters(in: .whitespaces) }
                self.queue.async {
                    for (i, word) in words.enumerated() { pool.add(word, w[l]! * 1.5 / (1 + 0.25 * Double(i))) }
                    ask()
                }
            }
            }
        }
        queue.asyncAfter(deadline: .now() + 0.15) { finishOnce() }
        ask()
    }

    private func finish(_ pool: Pool, _ c: TypingContext, _ limit: Int) -> [String] {
        let typed = c.prefix
        let allCaps = typed.count > 1 && typed == typed.uppercased() && typed != typed.lowercased()
        let capital = typed.isEmpty ? c.startsSentence : typed.first!.isUppercase
        var seen = Set<String>(), out: [String] = []
        for var word in pool.ranked() {
            let k = word.lowercased()
            if k == typed.lowercased().replacingOccurrences(of: "’", with: "'") || model.blocked.contains(k) { continue }
            if !allowsEmoji && !word.contains(where: \.isLetter) { continue }
            if allCaps { word = word.uppercased() } else if capital { word = word.prefix(1).uppercased() + word.dropFirst() }
            if seen.insert(word.lowercased()).inserted { out.append(word) }
            if out.count == limit { break }
        }
        return out
    }

    // MARK: Language model

    let lm: LanguageModel
    var suggestsPhrases = true
    private var turn = 0

    /// Suggestions for the text before the cursor. The language model reads the preceding text and judges whole words;
    /// what was learned recently is mixed in, and the simpler ranking fills up or takes over if the model is not available.
    func suggest(_ c: TypingContext, limit: Int = 12, timeout: Double = 0.4, completion: @escaping ([String]) -> Void) {
        turn += 1
        let mine = turn
        only = findWindowLanguage(c)
        guard lm.ready else { return simple(c, limit, completion) }
        let typed = c.prefix
        // The model reads finished text; an unfinished word is handled letter by letter.
        let before = leadIn(c, typed) + c.full.dropLast(typed.count)
        let known = typed.isEmpty ? [] : learnedCompletions(typed)
        lm.ask(text: before, prefix: typed, extra: known, limit: limit + 8, timeout: timeout) { [weak self] a in
            guard let self else { return }
            guard let a else { return mine == self.turn ? self.simple(c, limit, completion) : completion([]) }
            // Nothing likely starts this way: probably a typing mistake. Only then is the slower spell checker asked.
            guard typed.count > 1, a.fit < 0.0005 else { return completion(self.combine(a, c, limit)) }
            self.lm.ask(text: before, prefix: typed, extra: known + self.guesses(c), limit: limit + 8, timeout: timeout) { b in completion(self.combine(b ?? a, c, limit)) }
        }
    }
    /// The model predicts nonsense for the very first words of a text, so short texts get a neutral sentence in front.
    private func leadIn(_ c: TypingContext, _ typed: String) -> String {
        let length = c.full.count - typed.count
        guard length < 40 else { return "" }
        let openings = ["en": "Okay, that sounds good. ", "sv": "Okej, det låter bra. "]
        if let only { return openings[only.base] ?? ". " }
        return length == 0 ? ". " : languages.compactMap { openings[$0.base] }.joined()
    }
    /// Possible corrections of the word being typed.
    func guesses(_ c: TypingContext) -> [String] {
        let typed = c.prefix, plain = typed.lowercased().replacingOccurrences(of: "’", with: "'")
        var guesses: [String] = []
        if plain.count > 1, !plain.contains(where: \.isNumber) {
            let ns = c.text as NSString, n = (typed as NSString).length, range = NSRange(location: ns.length - n, length: n)
            for l in active { guesses += (checker.guesses(forWordRange: range, in: c.text, language: l.code, inSpellDocumentWithTag: 0) ?? []).prefix(5) }
        }
        return guesses.filter { !$0.contains(" ") }
    }
    private func learnedCompletions(_ typed: String) -> [String] {
        let plain = typed.lowercased().replacingOccurrences(of: "’", with: "'")
        return model.words.filter { $0.value > 1 && $0.key.count > plain.count && $0.key.lowercased().hasPrefix(plain) }.sorted(by: Self.oftenFirst).prefix(4).map(\.key)
    }
    func simpleForTest(_ c: TypingContext, _ completion: @escaping ([String]) -> Void) { only = nil; simple(c, 12, completion) }
    private func simple(_ c: TypingContext, _ limit: Int, _ completion: @escaping ([String]) -> Void) {
        if c.prefix.isEmpty { nextWords(c, limit: limit, completion: completion) } else { completion(completions(c, limit: limit)) }
    }

    private func combine(_ a: LanguageModel.Answer, _ c: TypingContext, _ limit: Int) -> [String] {
        var pool = Pool()
        var others = Pool()
        for (w, p) in a.words where usable(w, p) { if suits(w, p, c) { pool.add(w, p) } else { others.add(w, p) } }
        for (w, p) in recentlyLearned(c) where suits(w, 0.12 * p, c) { pool.add(w, 0.12 * p) }
        var out = finish(pool, c, limit)
        // The letters fit hardly anything in this window's language, so it may be a word from the other one after all.
        if out.count < 3, !c.prefix.isEmpty { out += finish(others, c, limit).filter { !out.contains($0) }.prefix(limit - out.count) }
        if out.count < 3, !c.prefix.isEmpty {
            let have = Set(out.map { $0.lowercased() })
            out += completions(c, limit: limit).filter { !have.contains($0.lowercased()) }.prefix(limit - out.count)
        }
        if suggestsPhrases, let (text, _) = a.phrase {
            let parts = text.split(separator: " ").map { $0.lowercased() }
            if parts.count > 1, !model.blocked.contains(text.lowercased()), !parts.contains(where: model.blocked.contains), parts.allSatisfy({ suits($0, 0, c) }) {
                out.insert(c.prefix.isEmpty && c.startsSentence || c.prefix.first?.isUppercase == true ? text.prefix(1).uppercased() + text.dropFirst() : text, at: 0)
                out = Array(out.prefix(limit))
            }
        }
        return out
    }
    /// Unlikely fragments and words of a language that is turned off are left out.
    private func usable(_ w: String, _ p: Double) -> Bool {
        // The model was made for English and Swedish.
        let off = [Language.english, .swedish].filter { m in !languages.contains { $0.base == m.base } }
        if p > 0.05 { return off.isEmpty || languages.contains { isWord(w, $0) } }
        let k = w.lowercased()
        if model.words[k, default: 0] > 1 { return true }
        if languages.contains(where: { isWord(w, $0) }) { return true }
        if off.contains(where: { isWord(w, $0) }) { return false }
        return p > 0.02
    }
    /// How often each word followed the last ones in what was typed since the model was trained.
    private func recentlyLearned(_ c: TypingContext) -> [(String, Double)] {
        guard let last = c.sentence.last else { return [] }
        let prefix = c.prefix.lowercased()
        func scan(_ table: [String: Int], _ head: String, _ weight: Double) -> [(String, Double)] {
            let start = head + " " + prefix
            let hits = table.filter { $0.key.hasPrefix(head + " ") && $0.key.lowercased().hasPrefix(start) }
            let total = Double(hits.values.reduce(0, +))
            return hits.sorted(by: Self.oftenFirst).map { (String($0.key.dropFirst(head.count + 1)), weight * Double($0.value) / (total + 2)) }
        }
        return scan(model.pairs, last, 1) + (c.sentence.count > 1 ? scan(model.triples, c.sentence.suffix(2).joined(separator: " "), 2) : [])
    }

    func warmUp() { lm.start(); loadLanguages() }
    func loadLanguages() {
        // The data of a language can take a couple of seconds to load the first time; do it before it is needed.
        for (i, l) in languages.enumerated() {
            queue.asyncAfter(deadline: .now() + 0.2 * Double(i + 1)) { [self] in
                onMain {
                    checker.setLanguage(l.code)
                    checker.requestCandidates(forSelectedRange: NSRange(location: 3, length: 0), in: "hej", types: NSTextCheckingAllTypes, options: nil,
                                              inSpellDocumentWithTag: 0, completionHandler: nil)
                }
            }
        }
    }
}
