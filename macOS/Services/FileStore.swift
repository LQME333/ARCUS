import Darwin
import Foundation

enum FileStore {
    static var downloads: URL {
        URL.downloadsDirectory
    }

    static func validName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && name.utf8.count <= 220
            && !name.unicodeScalars.contains(where: {
                $0 == "/" || $0 == "\\" || CharacterSet.controlCharacters.contains($0)
            })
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

    final class Partial {
        private let scopeActive: Bool
        private let directory: URL
        private let staging: URL
        private let name: String
        private var lockedFD: Int32
        private var handle: FileHandle?
        private var ownsStaging = false

        init(directory: URL, name: String, owner: UUID) throws {
            guard FileStore.validName(name) else { throw HTTPFailure(400) }
            self.directory = directory
            self.name = name
            let scope = directory.startAccessingSecurityScopedResource()
            let area = FileStore.stagingArea(in: directory, owner: owner)
            do {
                let areaFD = try FileStore.lock(area, create: true)
                FileStore.removeOrphans(in: area, lockedFD: areaFD)
                let temporary = UUID().uuidString + ".part"
                let flags = O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC
                let descriptor = openat(areaFD, temporary, flags, 0o600)
                guard descriptor >= 0 else {
                    let error = errno
                    close(areaFD)
                    throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO)
                }
                lockedFD = areaFD
                scopeActive = scope
                staging = area.appendingPathComponent(temporary, isDirectory: false)
                handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
                ownsStaging = true
            } catch {
                if scope { directory.stopAccessingSecurityScopedResource() }
                throw error
            }
        }

        deinit {
            discard()
            if scopeActive { directory.stopAccessingSecurityScopedResource() }
        }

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
                let target = directory.appendingPathComponent(candidate, isDirectory: false)
                if renamex_np(staging.path, target.path, UInt32(RENAME_EXCL)) == 0 {
                    ownsStaging = false
                    releaseLock()
                    return target
                }
                let error = errno
                guard error == EEXIST else { throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO) }
            }
            throw HTTPFailure(500)
        }

        func discard() {
            try? handle?.close()
            handle = nil
            guard lockedFD >= 0 else { return }
            if ownsStaging { _ = unlinkat(lockedFD, staging.lastPathComponent, 0) }
            ownsStaging = false
            releaseLock()
        }

        private func releaseLock() {
            close(lockedFD)
            lockedFD = -1
        }
    }
}
