import Foundation

/// Runs the suggestion engine on its own thread, so spell checking and prediction never delay the keyboard.
/// The engine and Apple's spell checker are only ever used from this one queue; answers arrive on the main thread.
final class BackgroundEngine {
    private let queue = DispatchQueue(label: "suggestions", qos: .userInitiated)
    private var engine: SuggestionEngine!           // used on `queue` only
    private let lock = NSLock()
    private var newest = 0
    var onReady: () -> Void = {}

    func start() {
        queue.async { [self] in
            engine = SuggestionEngine(model: PersonalModel.load(), queue: queue)
            engine.lm.onReady = { DispatchQueue.main.async { self.onReady() } }
            engine.warmUp()
        }
    }
    func stop() { queue.async { [self] in engine?.lm.stop() } }

    /// Only the answer to the newest question is delivered; older ones are skipped if they have not started.
    func suggest(_ c: TypingContext, limit: Int, _ done: @escaping ([String]) -> Void) {
        lock.lock(); newest += 1; let id = newest; lock.unlock()
        queue.async { [self] in
            guard let engine, isNewest(id) else { return }
            engine.suggest(c, limit: limit) { out in DispatchQueue.main.async { if self.isNewest(id) { done(out) } } }
        }
    }
    func suggestSimple(_ c: TypingContext, _ done: @escaping ([String]) -> Void) {
        queue.async { [self] in engine.simpleForTest(c) { out in DispatchQueue.main.async { done(out) } } }
    }
    private func isNewest(_ id: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return id == newest }

    func configure(languages: [String], emoji: Bool, phrases: Bool, windowLanguage: Bool = true) {
        queue.async { [self] in
            guard let engine else { return }
            let wanted = languages.isEmpty ? [.english] : languages.map { Language($0) }
            if wanted != engine.languages { engine.languages = wanted; engine.loadLanguages() }
            engine.allowsEmoji = emoji; engine.suggestsPhrases = phrases; engine.keepsWindowLanguage = windowLanguage
        }
    }
    func learn(_ w: String, after h: [String]) { queue.async { [self] in engine?.model.learn(w, after: h) } }
    func unlearn(_ w: String, after h: [String]) { queue.async { [self] in engine?.model.unlearn(w, after: h) } }
    func setNeighbors(_ n: [String: String]) { queue.async { [self] in engine?.lm.neighbors = n } }
    func block(_ w: String) { queue.async { [self] in _ = engine?.model.blocked.insert(w) } }
    /// After everything was forgotten or a file was read.
    func reload() { queue.async { [self] in engine?.model = PersonalModel.load() } }
}
