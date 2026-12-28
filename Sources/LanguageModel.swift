import Foundation

/// Talks to the language model helper (Model/predict.py), which runs on this Mac only.
/// If the helper or its model is missing, slow or broken, the keyboard falls back to its simpler suggestions.
final class LanguageModel {
    struct Answer { var words: [(String, Double)], phrase: (String, Double)?, fit: Double, ms: Int }      // fit: how likely anything starting with the typed letters is

    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Friendly Keyboard")
    static let python = "/opt/homebrew/opt/mlx-lm/libexec/bin/python"
    static var modelURL: URL {
        ProcessInfo.processInfo.environment["FK_MODEL"].map { URL(fileURLWithPath: $0) } ?? folder.appendingPathComponent("model")
    }
    static var script: String? { Bundle.main.path(forResource: "predict", ofType: "py") }
    static var isInstalled: Bool {
        script != nil && FileManager.default.isExecutableFile(atPath: python) && FileManager.default.fileExists(atPath: modelURL.appendingPathComponent("config.json").path)
    }

    private let queue: DispatchQueue            // everything here runs on this queue
    init(queue: DispatchQueue) { self.queue = queue }
    private(set) var ready = false
    private var process: Process?, input: FileHandle?, pending = Data()
    private var next = 0, busy: Int?, failures = 0
    private var waiting: (id: Int, line: Data)?                         // only the newest question matters
    private var handlers: [Int: (Answer?) -> Void] = [:]
    private var startedAt = Date(), stopped = false
    var onReady: () -> Void = {}
    var neighbors: [String: String] = [:]           // letters next to each other on the keyboard

    func start() {
        guard process == nil, !stopped, failures < 3, Self.isInstalled else { return }
        let p = Process(), i = Pipe(), o = Pipe()
        p.executableURL = URL(fileURLWithPath: Self.python)
        p.arguments = ["-I", Self.script!, Self.modelURL.path]
        p.environment = ["HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1", "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "PYTHONDONTWRITEBYTECODE": "1"]
        p.standardInput = i; p.standardOutput = o; p.standardError = FileHandle.nullDevice
        p.qualityOfService = .userInteractive
        o.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            self?.queue.async { self?.received(d) }
        }
        p.terminationHandler = { [weak self] _ in self?.queue.async { self?.ended() } }
        signal(SIGPIPE, SIG_IGN)
        do { try p.run() } catch { failures = 3; return }
        process = p; input = i.fileHandleForWriting
    }
    func stop() { stopped = true; try? input?.close(); process?.terminate() }

    private func ended() {
        if ready, Date().timeIntervalSince(startedAt) > 300 { failures = 0 }        // it worked for a while: not a broken installation
        process = nil; input = nil; ready = false; busy = nil; waiting = nil; pending = Data(); failures += 1
        let h = handlers; handlers = [:]; h.values.forEach { $0(nil) }
        queue.asyncAfter(deadline: .now() + 5) { [weak self] in self?.start() }
    }
    private func received(_ d: Data) {
        pending.append(d)
        while let end = pending.firstIndex(of: 10) {
            let line = pending[pending.startIndex..<end]; pending = Data(pending[(end + 1)...])
            guard let j = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            if j["ready"] != nil { ready = true; startedAt = Date(); onReady(); continue }
            guard let id = j["id"] as? Int else { continue }
            busy = nil
            func pair(_ v: Any?) -> (String, Double)? { (v as? [Any]).flatMap { a in a.count == 2 ? (a[0] as? String).flatMap { s in (a[1] as? Double).map { (s, $0) } } : nil } }
            let words = (j["words"] as? [Any] ?? []).compactMap(pair)
            handlers.removeValue(forKey: id)?(words.isEmpty ? nil : Answer(words: words, phrase: pair(j["phrase"]), fit: j["fit"] as? Double ?? 1, ms: j["ms"] as? Int ?? 0))
            if let w = waiting { waiting = nil; send(w.id, w.line) }
        }
    }
    private func send(_ id: Int, _ line: Data) {
        busy = id
        queue.asyncAfter(deadline: .now() + 10) { [weak self] in if let self, self.busy == id { self.process?.terminate() } }     // it hangs
        do { try input?.write(contentsOf: line) } catch { process?.terminate() }
    }
    /// Asks for predictions. The answer is nil if it takes longer than `timeout` or a newer question replaces this one.
    func ask(text: String, prefix: String, extra: [String], limit: Int, timeout: Double, _ done: @escaping (Answer?) -> Void) {
        guard ready else { return done(nil) }
        next += 1
        let id = next
        guard var line = try? JSONSerialization.data(withJSONObject: ["id": id, "text": text, "prefix": prefix, "extra": extra, "n": limit, "near": neighbors]) else { return done(nil) }
        line.append(10)
        handlers[id] = done
        queue.asyncAfter(deadline: .now() + timeout) { [weak self] in self?.handlers.removeValue(forKey: id)?(nil) }
        if busy == nil { send(id, line) } else {
            if let old = waiting { handlers.removeValue(forKey: old.id)?(nil) }
            waiting = (id, line)
        }
    }
}
