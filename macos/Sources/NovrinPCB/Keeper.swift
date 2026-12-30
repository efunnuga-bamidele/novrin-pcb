import PCBCore
import Foundation
import Observation

private final class Box<T>: @unchecked Sendable { var value: T? }

/// Keeps one board safe: first in the app's own folder, then in its file.
/// The two have queues of their own: a server that does not answer cannot hold up the copy.
@MainActor @Observable final class Keeper {
    /// Something the user has to decide.
    struct Problem: Equatable { let kind: Trouble.Kind; let text: String }

    private(set) var url: URL?
    private(set) var problem: Problem?
    /// Changes since the last safe copy anywhere.
    private(set) var isWaiting = false
    /// Changes that are not in a file.
    private(set) var hasUnsaved: Bool
    let slot: String
    /// Proposed when there is no file yet.
    var proposal: String
    private let model: BoardModel
    private let copy: Copy
    private var file: File?
    private var timer: Task<Void, Never>?
    /// The first and the last change that are not kept yet.
    private var first: Date?
    private var last = Date()
    private(set) var revision = 0
    /// Every try to save in the file has a number: an older answer says nothing any more.
    private var asked = 0
    private var answered = 0
    /// One automatic save at a time; what came meanwhile goes with the next one.
    private var isSaving = false
    private var again = false
    @ObservationIgnored var pause = 2.0
    @ObservationIgnored var latest = 5.0
    /// How long a file may take to answer.
    @ObservationIgnored var patience = 10.0

    init(_ model: BoardModel, url: URL? = nil, stamp: Store.Stamp? = nil, recovery: Recovery?, slot: String = Recovery.newSlot(), proposal: String = "Board", unsaved: Bool = false) {
        self.model = model
        self.url = url
        self.slot = slot
        self.proposal = proposal
        hasUnsaved = unsaved
        copy = Copy(recovery, slot)
        if let url, let stamp { file = File(url, .known(stamp)) }
        model.onChange = { [weak self] in self?.changed() }
    }
    var name: String { url?.deletingPathExtension().lastPathComponent ?? proposal }

    // MARK: By itself

    func changed() {
        hasUnsaved = true
        isWaiting = true
        revision += 1
        last = Date()
        guard first == nil else { return }
        first = last
        // One timer until the save; a new change moves its end but never stops it
        timer = Task { [weak self] in
            while true {
                guard !Task.isCancelled, let self, let first else { return }
                let wait = min(last.addingTimeInterval(pause), first.addingTimeInterval(latest)).timeIntervalSinceNow
                guard wait > 0 else { break }
                try? await Task.sleep(for: .seconds(wait))
            }
            guard !Task.isCancelled, let self else { return }
            first = nil
            keepCopy()
            saveInFile()
        }
    }
    private func keepCopy() {
        let d = model.board, n = revision, path = url?.path
        copy.queue.async { [weak self, copy] in
            let r = copy.keep(d, path, n)
            Task { @MainActor in self?.kept(r, n) }
        }
    }
    private func kept(_ r: Trouble?, _ n: Int) {
        if let r { problem = problem ?? Problem(kind: r.kind, text: r.text) } else {
            if url == nil { problem = nil }
            if n == revision { isWaiting = false }
        }
    }
    private func saveInFile() {
        // Once something else has changed the file, only the user can decide about it
        guard let file, problem?.kind != .changedOutside, problem?.kind != .gone else { return }
        guard !isSaving else { again = true; return }
        isSaving = true
        again = false
        asked += 1
        let d = model.board, n = revision, number = asked
        file.queue.async { [weak self] in
            let r = file.save(d)
            Task { @MainActor in self?.saved(r, n, number, in: file) }
        }
        Task { [weak self, patience] in
            try? await Task.sleep(for: .seconds(patience))
            guard let self, isSaving, asked == number, self.file === file else { return }
            problem = problem ?? slow
        }
    }
    private var slow: Problem { Problem(kind: .slow, text: "“\(url?.lastPathComponent ?? "The file")” does not answer. Your board is kept safe in the app’s own folder meanwhile.") }
    private func saved(_ r: Trouble?, _ n: Int, _ number: Int, in f: File) {
        guard f === file, number > answered else { return }
        answered = number
        isSaving = false
        problem = r.map { Problem(kind: $0.kind, text: $0.text) }
        if r == nil {
            // An older copy is not needed any more; a newer one stays
            copy.queue.async { [copy] in copy.forget(upTo: n) }
            if n == revision { hasUnsaved = false; isWaiting = false }
        }
        if again, r == nil { saveInFile() }
    }

    // MARK: Asked for

    /// Saves now and waits for it, but not forever. True when the board is in its file.
    @discardableResult func saveNow() -> Bool {
        guard let file else { return false }
        timer?.cancel()
        first = nil
        // Without its file, what is in the window is the only copy
        if !hasUnsaved, let isThere = wait(on: file.queue, { file.isThere }), !isThere { hasUnsaved = true }
        guard hasUnsaved || problem != nil else { return true }
        return save(in: file)
    }
    /// The user has chosen this place, and agreed to replace what is there.
    @discardableResult func save(as new: URL) -> Bool {
        timer?.cancel()
        first = nil
        // A queue of its own: the old place may not answer
        let f = File(new, .anything), old = (file, url)
        file = f
        url = new
        isSaving = false
        if save(in: f) { return true }
        // The board stays with its old file, and the user sees why
        (file, url) = old
        // The late answer of the other place says nothing about the old file, which goes on being saved by itself
        isSaving = false
        if file != nil, hasUnsaved { changed() }
        return false
    }
    private func save(in f: File) -> Bool {
        let d = model.board, n = revision, path = url?.path
        // The copy first: whatever happens now, nothing is lost
        let safe = wait(on: copy.queue) { [copy] in copy.keep(d, path, n) }
        if case .some(.none) = safe { isWaiting = false }
        asked += 1
        let number = asked
        isSaving = true
        guard let r = wait(on: f.queue, { [weak self] in
            let r = f.save(d)
            // When nobody waits any more, the answer still counts
            Task { @MainActor in self?.saved(r, n, number, in: f) }
            return r
        }) else { problem = slow; return false }
        saved(r, n, number, in: f)
        return r == nil && n == revision
    }
    /// Nil when there was no answer in time.
    private func wait<T: Sendable>(on queue: DispatchQueue, _ work: @escaping @Sendable () -> T) -> T? {
        let box = Box<T>(), done = DispatchSemaphore(value: 0)
        queue.async { box.value = work(); done.signal() }
        return done.wait(timeout: .now() + patience) == .success ? box.value : nil
    }
    /// Takes the version in the file; what was here can be brought back with undo.
    func readAgain() throws(Trouble) {
        guard let url else { return }
        let f = File(url, .anything)
        guard let r = wait(on: f.queue, { f.load() }) else { throw Trouble(.slow, "The file does not answer.") }
        let d = try r.get()
        timer?.cancel()
        model.replace(d)
        timer?.cancel()
        file = f
        answered = asked
        isSaving = false
        again = false
        first = nil
        problem = nil
        hasUnsaved = false
        isWaiting = false
        // What was in the window was newer than the file: it is kept until the next safe save
    }
    /// The window closes: nothing is needed any more after a crash.
    func finish() {
        timer?.cancel()
        let n = revision
        _ = wait(on: copy.queue) { [copy] in copy.forget(upTo: n) }
    }
    func waitForDisk() { copy.queue.sync {}; file?.queue.sync {} }

    /// The copy in the app's own folder. Used only on its queue.
    private final class Copy: @unchecked Sendable {
        let queue = DispatchQueue(label: "org.novrin.pcb.copy", qos: .userInitiated)
        private let recovery: Recovery?, slot: String
        private var newest = -1
        init(_ recovery: Recovery?, _ slot: String) { self.recovery = recovery; self.slot = slot }
        func keep(_ d: Board, _ path: String?, _ n: Int) -> Trouble? {
            guard let recovery else { return Trouble(.disk, "This board is not kept safe by itself, because Novrin PCB is running twice or cannot use its own folder. Please save it in a file.") }
            guard n >= newest else { return nil }
            do throws(Trouble) { try recovery.keep(d, path: path, slot: slot); newest = n; return nil }
            catch { return Trouble(.disk, "The board could not be kept safe. \(error.text) Please save it now.") }
        }
        func forget(upTo n: Int) { if newest <= n { recovery?.forget(slot) } }
    }
    /// The file of the user. Used only on its queue.
    private final class File: @unchecked Sendable {
        let queue = DispatchQueue(label: "org.novrin.pcb.file", qos: .userInitiated)
        private let url: URL
        private var over: Store.Over
        init(_ url: URL, _ over: Store.Over) { self.url = url; self.over = over }
        var isThere: Bool { FileManager.default.fileExists(atPath: url.path) }
        func save(_ d: Board) -> Trouble? {
            do throws(Trouble) { over = .known(try Store.save(d, to: url, over: over)); return nil } catch { return error }
        }
        func load() -> Result<Board, Trouble> {
            do throws(Trouble) { let (p, s) = try Store.load(url); over = .known(s); return .success(p) } catch { return .failure(error) }
        }
    }
}
