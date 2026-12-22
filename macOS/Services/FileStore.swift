import Darwin
import Foundation

enum FileStore {
    static var downloads: URL {
        URL.downloadsDirectory
    }

    static func validName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && name.utf8.count <= LocalSend.maxNameBytes
            && !name.unicodeScalars.contains(where: {
                // Joiners and other invisible marks are part of emoji and some scripts; marks that reverse the
                // text could disguise an extension.
                $0 == "/" || $0 == "\\" || $0.properties.generalCategory == .control
                    || (0x202A...0x202E).contains($0.value) || (0x2066...0x2069).contains($0.value)
            })
    }

    /// The name announced to the other device: longer ones are shortened, keeping the extension.
    static func wireName(_ name: String) -> String {
        guard name.utf8.count > LocalSend.maxNameBytes else { return name }
        let ext = (name as NSString).pathExtension
        let suffix = ext.isEmpty || ext.utf8.count > 32 ? "" : "." + ext
        var stem = name.dropLast(suffix.count)
        while stem.utf8.count + suffix.utf8.count > LocalSend.maxNameBytes { stem.removeLast() }
        return stem + suffix
    }

    /// The name for a web device: the service refuses invisible format characters, today even the joiners used in emoji.
    static func webName(_ name: String) -> String {
        let kept = name.unicodeScalars.filter { $0.properties.generalCategory != .format }
        let clean = String(String.UnicodeScalarView(kept))
        return wireName(["", ".", ".."].contains(clean) ? "file" : clean)
    }

    /// Whether a file can be sent: a regular file (not a folder or a link) without control characters in its name.
    static func canSend(_ url: URL) -> Bool {
        let scope = url.startAccessingSecurityScopedResource()
        defer { if scope { url.stopAccessingSecurityScopedResource() } }
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        return values?.isRegularFile == true && values?.isSymbolicLink != true && validName(wireName(url.lastPathComponent))
    }

    /// Explains an error that comes from writing on this Mac; nil for the rest (the connection was lost, …).
    static func problem(_ error: Error) -> String? {
        let error = error as NSError
        let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError ?? error
        let code = cause.domain == NSPOSIXErrorDomain ? Int32(cause.code) : 0
        if code == ENOSPC || code == EDQUOT || (error.domain == NSCocoaErrorDomain && error.code == NSFileWriteOutOfSpaceError) {
            return "transfer_disk_full"
        }
        return [ENOENT, ENOTDIR, EACCES, EPERM, EROFS, ENXIO].contains(code) ? "settings_directory_error" : nil
    }

    private static func stagingArea(in directory: URL, owner: UUID) -> URL {
        directory.appendingPathComponent(".arcus-staging-\(owner.uuidString.lowercased())", isDirectory: true)
    }

    private static func lock(_ area: URL, create: Bool) throws -> Int32 {
        if create, mkdir(area.path, 0o700) != 0, errno != EEXIST {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let fd = open(area.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o077 == 0,
              flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw HTTPFailure(500)
        }
        return fd
    }

    private static func removeOrphans(in area: URL, lockedFD: Int32) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: area.path) else { return }
        for name in names where name.hasSuffix(".part") && UUID(uuidString: String(name.dropLast(5))) != nil {
            _ = unlinkat(lockedFD, name, 0)
        }
    }

    static func recover(in directory: URL, owner: UUID) {
        let scope = directory.startAccessingSecurityScopedResource()
        defer { if scope { directory.stopAccessingSecurityScopedResource() } }
        let area = stagingArea(in: directory, owner: owner)
        guard let fd = try? lock(area, create: false) else { return }
        defer { close(fd) }
        removeOrphans(in: area, lockedFD: fd)
    }

    /// The hidden folder for unfinished files inside a save folder, locked while a transfer uses it.
    final class Area {
        let directory: URL
        fileprivate let url: URL
        fileprivate private(set) var fd: Int32
        private let scopeActive: Bool

        init(directory: URL, owner: UUID) throws {
            self.directory = directory
            let scope = directory.startAccessingSecurityScopedResource()
            url = FileStore.stagingArea(in: directory, owner: owner)
            do { fd = try FileStore.lock(url, create: true) }
            catch {
                if scope { directory.stopAccessingSecurityScopedResource() }
                throw error
            }
            scopeActive = scope
            FileStore.removeOrphans(in: url, lockedFD: fd)
        }

        deinit { close() }

        func close() {
            guard fd >= 0 else { return }
            Darwin.close(fd)
            fd = -1
            if scopeActive { directory.stopAccessingSecurityScopedResource() }
        }
    }

    final class Partial {
        private let area: Area
        private let staging: URL
        private let name: String
        private var handle: FileHandle?
        private var ownsStaging = true

        init(in area: Area, name: String) throws {
            guard FileStore.validName(name) else { throw HTTPFailure(400) }
            let temporary = UUID().uuidString + ".part"
            let flags = O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC
            let descriptor = openat(area.fd, temporary, flags, 0o600)
            guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            self.area = area
            self.name = name
            staging = area.url.appendingPathComponent(temporary, isDirectory: false)
            handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        }

        deinit { discard() }

        func write(_ data: Data) throws {
            guard let handle else { throw HTTPFailure(500) }
            try handle.write(contentsOf: data)
        }

        func seal() throws -> URL {
            guard let handle else { throw HTTPFailure(500) }
            try handle.close()
            self.handle = nil
            return staging
        }

        func finish() throws -> URL {
            _ = try seal()
            let file = name as NSString
            let ext = file.pathExtension
            let stem = file.deletingPathExtension
            for index in 0..<10_000 {
                let candidate = index == 0 ? name : "\(stem) (\(index))" + (ext.isEmpty ? "" : ".\(ext)")
                let target = area.directory.appendingPathComponent(candidate, isDirectory: false)
                var error: Int32 = renamex_np(staging.path, target.path, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
                if error == ENOTSUP { error = Self.renameReserving(staging, as: target) }
                if error == 0 {
                    ownsStaging = false
                    return target
                }
                guard error == EEXIST else { throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO) }
            }
            throw HTTPFailure(500)
        }

        /// For drives without an exclusive rename (exFAT, FAT32, most network shares): creates the name first, which
        /// fails when it is taken, and then replaces that empty file. Returns 0 or the error number.
        private static func renameReserving(_ source: URL, as target: URL) -> Int32 {
            let reserved = open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard reserved >= 0 else { return errno }
            close(reserved)
            guard rename(source.path, target.path) != 0 else { return 0 }
            let error = errno
            unlink(target.path)
            return error
        }

        func discard() {
            try? handle?.close()
            handle = nil
            if ownsStaging, area.fd >= 0 { _ = unlinkat(area.fd, staging.lastPathComponent, 0) }
            ownsStaging = false
        }
    }
}
