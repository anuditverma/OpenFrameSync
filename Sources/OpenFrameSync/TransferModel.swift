import Combine
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct SelectedPhoto: Sendable {
    let url: URL
    let thumbnail: CGImage
    private let digest: SHA256.Digest

    static func load(_ url: URL) throws -> Self {
        let jpeg = try readFile(url)
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let type = CGImageSourceGetType(source), UTType(type as String) == .jpeg,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 280,
              ] as CFDictionary)
        else { throw NativePexarError.invalidPhoto }
        return Self(url: url, thumbnail: image, digest: SHA256.hash(data: jpeg))
    }

    func readUnchangedJPEG() throws -> Data {
        let jpeg = try Self.readFile(url)
        guard SHA256.hash(data: jpeg) == digest else { throw PhotoChanged() }
        return jpeg
    }

    private static func readFile(_ url: URL) throws -> Data {
        guard url.isFileURL else { throw NativePexarError.invalidPhoto }
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }

        let limit = 32 * 1024 * 1024
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, (1...limit).contains(size)
        else { throw NativePexarError.invalidPhoto }

        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let jpeg = try file.read(upToCount: limit + 1), jpeg.count == size
        else { throw NativePexarError.invalidPhoto }
        return jpeg
    }
}

struct PhotoChanged: LocalizedError {
    var errorDescription: String? { "Photo changed. Remove it and add it again." }
}

enum QueueState: Equatable {
    case pending
    case sending
    case sent
    case failed(String)
    case unconfirmed

    var label: String {
        switch self {
        case .pending: "Ready"
        case .sending: "Sending…"
        case .sent: "Sent"
        case .failed(let reason): reason
        case .unconfirmed: "Check frame before retrying"
        }
    }
}

struct QueueEntry: Identifiable {
    let id = UUID()
    let photo: SelectedPhoto
    var state: QueueState = .pending

    var fileKey: URL { Self.fileKey(for: photo.url) }

    static func fileKey(for url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }
}

@MainActor
final class TransferModel: ObservableObject {
    private let backend: any PexarTransfer
    private var incomingURLs: [URL] = []
    @Published private(set) var queue: [QueueEntry] = []
    @Published private(set) var location: String?
    @Published private(set) var isWorking = false
    @Published private(set) var isLoadingPhotos = false
    @Published private(set) var isSendingQueue = false
    @Published private(set) var stopRequested = false
    @Published private(set) var status = "Connect your frame to get started."
    @Published private(set) var selectionMessage: String?
    @Published var showsPicker = false
    @Published var showsFrameBrowser = false
    @Published var isDropTarget = false

    init(backend: any PexarTransfer = NativePexar()) {
        self.backend = backend
    }

    var isBusy: Bool { isWorking || isLoadingPhotos }
    var pendingCount: Int { queue.filter { $0.state == .pending }.count }

    func addPhotos(from urls: [URL]) async {
        guard !isWorking, !urls.isEmpty else { return }
        incomingURLs.append(contentsOf: urls)
        guard !isLoadingPhotos else { return }
        isLoadingPhotos = true
        selectionMessage = "Opening photos…"
        defer { isLoadingPhotos = false }

        var existingFiles = Set(queue.map(\.fileKey))
        var invalidCount = 0
        var duplicateCount = 0
        while !incomingURLs.isEmpty {
            let batch = incomingURLs
            incomingURLs.removeAll(keepingCapacity: true)
            for url in batch {
                guard url.isFileURL else {
                    invalidCount += 1
                    continue
                }
                let key = QueueEntry.fileKey(for: url)
                guard !existingFiles.contains(key) else {
                    duplicateCount += 1
                    continue
                }
                do {
                    let photo = try await Task.detached(priority: .userInitiated) { try SelectedPhoto.load(url) }.value
                    queue.append(QueueEntry(photo: photo))
                    existingFiles.insert(key)
                } catch {
                    invalidCount += 1
                }
            }
        }

        var messages: [String] = []
        if invalidCount > 0 {
            messages.append("Couldn’t add \(invalidCount) \(invalidCount == 1 ? "file" : "files"). Choose JPEGs up to 32 MiB.")
        }
        if duplicateCount > 0 {
            messages.append("\(duplicateCount) already in the queue.")
        }
        selectionMessage = messages.isEmpty ? nil : messages.joined(separator: " ")
    }

    func reportSelectionFailure() {
        selectionMessage = "Couldn’t open the photo selection. Try choosing photos again."
    }

    func removePhoto(_ id: QueueEntry.ID) {
        guard !isBusy else { return }
        queue.removeAll { $0.id == id }
        selectionMessage = nil
    }

    func checkConnection() async {
        guard !isBusy else { return }
        isWorking = true
        location = nil
        status = "Looking for your frame…"
        defer { isWorking = false }
        do {
            location = try await backend.checkConnection()
            status = "Pexar Frame is ready."
        } catch NativePexarError.noFrame {
            switch PexarUSB.detectedMode() {
            case .transferOff:
                status = "Your Pexar is connected. Turn on Transfer from computer on the frame, then check again."
            case .transferOn:
                status = "The Mac sees your Pexar in transfer mode, but the photo-transfer service can’t open it. Reconnect it and check again."
            case .absent:
                status = NativePexarError.noFrame.localizedDescription
            }
        } catch {
            status = error.localizedDescription
        }
    }

    func sendTestPhoto() async {
        guard !isBusy, let location else { return }
        isWorking = true
        status = "Sending the test photo…"
        defer { isWorking = false }
        do {
            let code = try await backend.sendPhoto(location: location, jpeg: nil)
            status = "Test photo sent. Look for the blue OpenFrameSync image marked \(code)."
        } catch {
            self.location = nil
            status = error.localizedDescription
        }
    }

    func stopAfterCurrent() {
        guard isSendingQueue else { return }
        stopRequested = true
    }

    func sendQueue() async {
        guard !isBusy, let location else { return }
        let pending = queue.indices.filter { queue[$0].state == .pending }
        guard !pending.isEmpty else { return }

        isWorking = true
        isSendingQueue = true
        stopRequested = false
        defer {
            isWorking = false
            isSendingQueue = false
            stopRequested = false
        }

        var sent = 0
        for (offset, index) in pending.enumerated() {
            if stopRequested { break }
            queue[index].state = .sending
            status = "Sending \(offset + 1) of \(pending.count) · \(sent) sent"

            let photo = queue[index].photo
            let jpeg: Data
            do {
                jpeg = try await Task.detached(priority: .userInitiated) { try photo.readUnchangedJPEG() }.value
            } catch let error as PhotoChanged {
                queue[index].state = .failed(error.localizedDescription)
                continue
            } catch {
                queue[index].state = .failed("Photo is unavailable. Remove it and add it again.")
                continue
            }
            do {
                _ = try await backend.sendPhoto(location: location, jpeg: jpeg)
                queue[index].state = .sent
                sent += 1
            } catch let error as NativePexarError {
                switch error {
                case .noFrame, .changedFrame, .multipleFrames:
                    queue[index].state = .pending
                    status = "Sent \(sent) of \(pending.count). \(error.localizedDescription) Check Connection to continue."
                case .unconfirmed:
                    queue[index].state = .unconfirmed
                    status = "Stopped after sending \(sent) of \(pending.count). \(error.localizedDescription)"
                default:
                    queue[index].state = .failed(error.localizedDescription)
                    status = "Stopped after sending \(sent) of \(pending.count). \(error.localizedDescription)"
                }
                self.location = nil
                return
            } catch {
                queue[index].state = .unconfirmed
                self.location = nil
                status = "Stopped after sending \(sent) of \(pending.count). Check the frame before retrying."
                return
            }
        }

        if stopRequested && pendingCount > 0 {
            status = "Stopped after sending \(sent) of \(pending.count). Remaining photos are still queued."
        } else {
            status = "Sent \(sent) of \(pending.count) \(pending.count == 1 ? "photo" : "photos")."
        }
    }
}
