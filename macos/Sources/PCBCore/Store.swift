import CryptoKit
import Foundation

/// Safe reading and writing of boards.
public enum Store {
    /// What was in the file when the app last read or wrote it.
    public struct Stamp: Equatable, Sendable { let digest: SHA256Digest; init(_ data: Data) { digest = SHA256.hash(data: data) } }

    public static func load(_ url: URL) throws(Trouble) -> (Board, Stamp) {
        let data = try bytes(url)
        return (try FileFormat.read(data), Stamp(data))
    }
    private static func bytes(_ url: URL) throws(Trouble) -> Data {
        do {
            if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > FileFormat.largest { throw Trouble(.damaged, "The file is too big for a board.") }
            return try Data(contentsOf: url)
        } catch let t as Trouble { throw t } catch {
            throw Trouble((error as? CocoaError)?.code == .fileReadNoSuchFile ? .gone : .disk, "The file could not be read: \(error.localizedDescription)")
        }
    }

    public enum Over: Sendable {
        /// The file is still what the app last saw there.
        case known(Stamp)
        /// The user has agreed to replace whatever is there.
        case anything
    }

    /// Writes a new file beside the old one, checks it, and swaps them. When something else changed the old one, it stays.
    @discardableResult public static func save(_ board: Board, to place: URL, over: Over) throws(Trouble) -> Stamp {
        let data = FileFormat.write(board), url = place.resolvingSymlinksInPath()
        // Never write what could not be opened again
        guard let again = try? FileFormat.read(data), FileFormat.write(again) == data else { throw Trouble(.disk, "The board was not saved, because the app could not read it back. This is a mistake in the app. Please export a PDF and tell us.") }
        let new = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).saving")
        func failed(_ code: Int32) -> Trouble { Trouble(.disk, "The board could not be saved in “\(url.deletingLastPathComponent().lastPathComponent)”: \(String(cString: strerror(code))).") }

        let fd = Darwin.open(new.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
        guard fd >= 0 else { throw failed(errno) }
        var problem: Int32 = 0
        data.withUnsafeBytes { raw in
            var done = 0
            while done < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + done, raw.count - done)
                if n < 0 { if errno == EINTR { continue }; problem = errno; break }
                done += n
            }
        }
        if problem == 0, fcntl(fd, F_FULLFSYNC) != 0, fsync(fd) != 0 { problem = errno }
        if close(fd) != 0, problem == 0 { problem = errno }
        var keep = false
        defer { if !keep { unlink(new.path) } }
        if problem != 0 { throw failed(problem) }
        guard (try? Data(contentsOf: new)) == data else { throw failed(EIO) }

        // Rights, tags and the like stay as they were
        var info = stat()
        let isThere = lstat(url.path, &info) == 0
        if isThere {
            guard info.st_mode & S_IFMT == S_IFREG else { throw Trouble(.disk, "“\(url.lastPathComponent)” is not a normal file, so the board was not saved there.") }
            guard access(url.path, W_OK) == 0, info.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE) == 0 else { throw Trouble(.disk, "“\(url.lastPathComponent)” is locked or may not be changed.") }
            copyfile(url.path, new.path, nil, copyfile_flags_t(COPYFILE_XATTR | COPYFILE_ACL))
            chmod(new.path, info.st_mode & 0o7777)
        }
        let changed = Trouble(.changedOutside, "“\(url.lastPathComponent)” was changed by something else since you opened it. Your board was not saved over it.")
        switch over {
        case .known(let stamp):
            guard isThere else { throw Trouble(.gone, "“\(url.lastPathComponent)” is not where it was. It was moved, renamed or deleted.") }
            guard let now = try? Data(contentsOf: url), Stamp(now) == stamp else { throw changed }
            if renamex_np(new.path, url.path, UInt32(RENAME_SWAP)) == 0 {
                // `new` is the old one now. Somebody may have written to it just before the swap.
                if let old = try? Data(contentsOf: new), Stamp(old) == stamp { break }
                keep = renamex_np(new.path, url.path, UInt32(RENAME_SWAP)) != 0
                throw changed
            }
            guard errno == ENOTSUP || errno == EINVAL else { throw failed(errno) }
            if rename(new.path, url.path) != 0 { throw failed(errno) }
        case .anything:
            if rename(new.path, url.path) != 0 { throw failed(errno) }
        }
        // The new name is on the disk too
        let folder = Darwin.open(url.deletingLastPathComponent().path, O_RDONLY)
        if folder >= 0 { fsync(folder); close(folder) }
        return Stamp(data)
    }
}

/// Boards without a file, or whose file cannot be written, for after a crash.
/// One file for each open board, in a folder only the user can read.
public final class Recovery: @unchecked Sendable {
    public struct Kept: Sendable {
        public let board: Board
        /// Where the board belonged.
        public let path: String?
        /// The place in the folder. Goes on being used until the board is safe.
        public let slot: String
    }
    private let folder: URL
    private let lock: Int32

    /// Nil when another copy of the app uses the folder.
    public init?(_ folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        lock = Darwin.open(folder.appendingPathComponent("in use").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { if lock >= 0 { close(lock) }; return nil }
    }
    deinit { close(lock) }

    public static func newSlot() -> String { UUID().uuidString }
    private func file(_ slot: String) -> URL { folder.appendingPathComponent(slot + ".npcb") }
    private func note(_ slot: String) -> URL { folder.appendingPathComponent(slot + ".path") }

    public func keep(_ board: Board, path: String?, slot: String) throws(Trouble) {
        if let path { try? Data(path.utf8).write(to: note(slot), options: .atomic) } else { try? FileManager.default.removeItem(at: note(slot)) }
        try Store.save(board, to: file(slot), over: .anything)
    }
    /// The board is safe elsewhere, or the user does not want it.
    public func forget(_ slot: String) {
        try? FileManager.default.removeItem(at: file(slot))
        try? FileManager.default.removeItem(at: note(slot))
    }
    /// What an earlier run has left. Damaged files stay, under another name, and are counted. One that only cannot be read now is tried again next time.
    public func left() -> (kept: [Kept], unreadable: [URL]) {
        var kept: [(Date, Kept)] = [], bad: [URL] = []
        for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where url.pathExtension == FileFormat.ending {
            let slot = url.deletingPathExtension().lastPathComponent
            do {
                let board = try Store.load(url).0
                let path = (try? Data(contentsOf: note(slot))).map { String(decoding: $0, as: UTF8.self) }
                kept.append(((try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast, Kept(board: board, path: path, slot: slot)))
            } catch let t where t.kind == .disk || t.kind == .newer || t.kind == .gone { bad.append(url) } catch {
                let aside = url.deletingPathExtension().appendingPathExtension("unreadable")
                try? FileManager.default.moveItem(at: url, to: aside)
                bad.append(aside)
            }
        }
        return (kept.sorted { $0.0 < $1.0 }.map(\.1), bad)
    }
}
