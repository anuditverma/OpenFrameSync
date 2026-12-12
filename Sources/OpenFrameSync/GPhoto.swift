import Foundation

struct Frame: Equatable, Sendable {
    let port: String
    let destination: String
}

enum TransferError: LocalizedError {
    case dependencyMissing
    case noFrame
    case severalFrames
    case noDestination
    case changedFrame
    case usbAccess
    case commandFailed
    case timedOut
    case unconfirmed

    var errorDescription: String? {
        switch self {
        case .dependencyMissing:
            "gPhoto2 is needed for this prototype. Install it with Homebrew, then check again."
        case .noFrame:
            "No supported Pexar frame found. Use a USB data cable and enable Transfer from computer on the frame."
        case .severalFrames:
            "More than one Pexar frame was found. Connect just the frame you want to test."
        case .noDestination:
            "The app couldn’t find a single writable photo folder on the frame."
        case .changedFrame:
            "The connection changed before sending. Check the frame again."
        case .usbAccess:
            "The Mac couldn’t open the frame’s USB connection. Close Image Capture and other transfer apps, reconnect the cable, and allow the accessory if macOS asks."
        case .commandFailed:
            "The Mac couldn’t communicate with the frame. Check the cable and try checking the connection again."
        case .timedOut:
            "The frame took too long to respond. Reconnect it and check again."
        case .unconfirmed:
            "The app couldn’t confirm the transfer. Check the frame for the test photo before sending another."
        }
    }
}

actor GPhoto {
    typealias Command = @Sendable ([String], TimeInterval) throws -> String
    private let run: Command

    init(run: @escaping Command = GPhoto.runCommand) {
        self.run = run
    }

    func findFrame() throws -> Frame {
        let detected = try run(["--auto-detect"], 15)
        var candidates: [Frame] = []
        for port in Self.usbPorts(in: detected) {
            let targeting = ["--port", port]
            let summary = try run(targeting + ["--summary"], 15)
            guard Self.isPexar(summary) else { continue }
            let writableStores = Self.writableStores(in: summary)
            let destinations = try writableStores.compactMap { store -> String? in
                let folders = try run(targeting + ["--folder", "/\(store)", "--list-folders"], 15)
                return Self.hasDCIM(in: folders, store: store) ? "/\(store)/DCIM" : nil
            }
            guard destinations.count == 1, let destination = destinations.first else {
                throw TransferError.noDestination
            }
            candidates.append(Frame(port: port, destination: destination))
        }
        guard candidates.count <= 1 else { throw TransferError.severalFrames }
        guard let frame = candidates.first else { throw TransferError.noFrame }
        return frame
    }

    func sendTestPhoto(_ photo: URL, to selectedFrame: Frame) throws {
        guard try findFrame() == selectedFrame else { throw TransferError.changedFrame }
        do {
            _ = try run([
                "--port", selectedFrame.port,
                "--folder", selectedFrame.destination,
                "--upload-file", photo.path,
            ], 30)
        } catch TransferError.usbAccess {
            throw TransferError.usbAccess
        } catch {
            throw TransferError.unconfirmed
        }
    }

    static func usbPorts(in output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            guard let port = line.split(whereSeparator: \.isWhitespace).last,
                  port.wholeMatch(of: /usb:[0-9]+,[0-9]+/) != nil else { return nil }
            return String(port)
        }
    }

    static func isPexar(_ summary: String) -> Bool {
        let lines = summary.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.contains("Manufacturer: Lexar")
            && lines.contains("Model: Pexar Frame")
            && lines.contains { $0.contains("File Upload") }
    }

    static func writableStores(in summary: String) -> [String] {
        var store: String?
        var writable: [String] = []
        for line in summary.split(whereSeparator: \.isNewline) {
            let value = line.trimmingCharacters(in: .whitespaces)
            if let match = value.wholeMatch(of: /(store_[0-9a-fA-F]{8}):/) {
                store = String(match.1)
            } else if value == "Access Capability: Read-Write", let store {
                writable.append(store)
            }
        }
        return writable
    }

    static func hasDCIM(in output: String, store: String) -> Bool {
        var inStore = false
        for line in output.split(whereSeparator: \.isNewline) {
            let value = line.trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("There ") {
                inStore = value.contains("folder '/\(store)'")
            } else if inStore && value == "- DCIM" {
                return true
            }
        }
        return false
    }

    private static func runCommand(_ arguments: [String], _ timeout: TimeInterval) throws -> String {
        guard let executable = ["/opt/homebrew/bin/gphoto2", "/usr/local/bin/gphoto2"]
            .first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw TransferError.dependencyMissing
        }
        let result: LocalCommand
        do {
            result = try LocalCommand.run(executable: executable, arguments: arguments, timeout: timeout)
        } catch LocalCommandError.timedOut {
            throw TransferError.timedOut
        }
        guard result.status == 0 else {
            if result.output.localizedCaseInsensitiveContains("could not claim the USB device") {
                throw TransferError.usbAccess
            }
            throw TransferError.commandFailed
        }
        return result.output
    }
}
