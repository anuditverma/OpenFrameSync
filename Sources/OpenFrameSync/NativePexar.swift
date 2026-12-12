import Foundation

enum NativePexarError: LocalizedError {
    case helperMissing
    case noFrame
    case multipleFrames
    case notReady
    case listingUnavailable
    case fileChanged
    case copyFailed
    case deleteUnconfirmed
    case copyTooLarge
    case fileProtected
    case changedFrame
    case invalidPhoto
    case photoNotSent
    case unconfirmed(String?)

    var errorDescription: String? {
        switch self {
        case .helperMissing:
            "The transfer component is missing. Reopen a complete copy of OpenFrameSync."
        case .noFrame:
            "No Pexar frame in transfer mode was found. Check the cable and the frame’s transfer setting."
        case .multipleFrames:
            "More than one Pexar frame was found. Connect only the frame you want to test."
        case .notReady:
            "The Mac couldn’t prepare the frame for transfer. Reconnect your frame and check again."
        case .listingUnavailable:
            "OpenFrameSync couldn’t finish reading the frame’s file list. Try Refresh."
        case .fileChanged:
            "The frame or selected file changed. Refresh the list and select it again."
        case .copyFailed:
            "OpenFrameSync couldn’t copy the complete file. Try again."
        case .deleteUnconfirmed:
            "The deletion couldn’t be confirmed. Refresh the list before trying again."
        case .copyTooLarge:
            "This prototype can copy files up to 128 MiB from the frame."
        case .fileProtected:
            "The frame doesn’t allow this file to be deleted."
        case .changedFrame:
            "The frame’s connection changed before sending. Check the connection again."
        case .invalidPhoto:
            "OpenFrameSync couldn’t read that photo. Choose a JPEG up to 32 MiB."
        case .photoNotSent:
            "The frame didn’t confirm the destination. The photo wasn’t sent."
        case .unconfirmed(let code):
            code.map { "The transfer couldn’t be confirmed. Check the frame for the photo from this transfer (\($0)) before retrying." }
                ?? "The transfer couldn’t be confirmed. Check the frame for the photo before retrying."
        }
    }
}

protocol PexarTransfer: Sendable {
    func checkConnection() async throws -> String
    func sendPhoto(location: String, jpeg: Data?) async throws -> String
}

actor NativePexar: PexarTransfer {
    func checkConnection() throws -> String {
        let result = try run(["--check-connection"])
        try Self.requireSuccess(result, sending: false)
        guard let location = Self.marker("READY", in: result.output) else {
            throw NativePexarError.notReady
        }
        return location
    }

    func listFrameFiles(location: String) throws -> FrameFileListing {
        let result = try run(["--list-files", location])
        try Self.requireSuccess(result, sending: false)
        return try FrameFileListing.parse(result.output)
    }

    func copyFrameFile(location: String, connectionID: String, entry: FrameFileListing.Entry,
                       to folder: URL) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenFrameSync-copy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        let staging = directory.appendingPathComponent("download")
        let result = try run(["--copy-file", location, connectionID, String(entry.id),
                              entry.fingerprint, staging.path])
        try Self.requireSuccess(result, sending: false)
        guard result.output.split(whereSeparator: \.isNewline).contains("COPIED")
        else { throw NativePexarError.copyFailed }

        let hasAccess = folder.startAccessingSecurityScopedResource()
        defer { if hasAccess { folder.stopAccessingSecurityScopedResource() } }
        return try Self.saveCopy(staging, named: entry.name, to: folder)
    }

    func deleteFrameFile(location: String, connectionID: String, entry: FrameFileListing.Entry) throws {
        let result: LocalCommand
        do {
            result = try run(["--delete-file", location, connectionID, String(entry.id), entry.fingerprint])
        } catch {
            throw NativePexarError.deleteUnconfirmed
        }
        guard result.status != -1 else { throw NativePexarError.deleteUnconfirmed }
        try Self.requireSuccess(result, sending: false)
        guard result.output.split(whereSeparator: \.isNewline).contains("DELETED")
        else { throw NativePexarError.deleteUnconfirmed }
    }

    static func saveCopy(_ source: URL, named remoteName: String, to folder: URL) throws -> URL {
        let invalid = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        let cleaned = remoteName.components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = cleaned.isEmpty || cleaned.hasPrefix(".") ? "Frame file" : cleaned
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        for index in 1...1000 {
            let suffix = index == 1 ? "" : " (\(index))"
            let filename = index == 1 ? name : base + suffix + (ext.isEmpty ? "" : ".\(ext)")
            let target = folder.appendingPathComponent(filename, isDirectory: false)
            do {
                try FileManager.default.copyItem(at: source, to: target)
                return target
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    func sendPhoto(location: String, jpeg: Data?) throws -> String {
        guard let jpeg else { return try send(["--send-test-photo", location]) }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenFrameSync-photo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(at: directory) }

        let file = directory.appendingPathComponent("photo.jpg")
        try jpeg.write(to: file, options: .withoutOverwriting)
        return try send(["--send-photo", location, file.path])
    }

    private func send(_ arguments: [String]) throws -> String {
        let result: LocalCommand
        do {
            result = try run(arguments)
        } catch LocalCommandError.timedOut {
            throw NativePexarError.unconfirmed(nil)
        }
        try Self.requireSuccess(result, sending: true)
        guard let code = Self.marker("SENT", in: result.output) else {
            throw NativePexarError.unconfirmed(Self.marker("SENDING", in: result.output))
        }
        return code
    }

    static func marker(_ name: String, in output: String) -> String? {
        let prefix = "\(name) "
        return output.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            guard line.hasPrefix(prefix) else { return nil }
            let value = line.dropFirst(prefix.count)
            return value.wholeMatch(of: /[0-9A-F]{8}/) == nil ? nil : String(value)
        }.first
    }

    static func requireSuccess(_ result: LocalCommand, sending: Bool) throws {
        switch result.status {
        case 0: return
        case 6: throw NativePexarError.changedFrame
        case 7: throw NativePexarError.noFrame
        case 8: throw NativePexarError.multipleFrames
        case 9: throw NativePexarError.invalidPhoto
        case 10: throw NativePexarError.listingUnavailable
        case 11: throw NativePexarError.fileChanged
        case 12: throw NativePexarError.copyFailed
        case 13: throw NativePexarError.deleteUnconfirmed
        case 14: throw NativePexarError.copyTooLarge
        case 15: throw NativePexarError.fileProtected
        case 4: throw NativePexarError.photoNotSent
        case 5 where sending, -1 where sending:
            throw NativePexarError.unconfirmed(marker("SENDING", in: result.output))
        default: throw NativePexarError.notReady
        }
    }

    private func run(_ arguments: [String]) throws -> LocalCommand {
        guard let executable = Bundle.main.url(forAuxiliaryExecutable: "PexarPTP"),
              FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw NativePexarError.helperMissing
        }
        return try LocalCommand.run(executable: executable.path, arguments: arguments, timeout: 80)
    }
}
