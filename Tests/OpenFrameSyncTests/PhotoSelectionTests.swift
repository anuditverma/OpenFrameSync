import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import OpenFrameSync

@Test func selectedJPEGKeepsTheOriginalBytes() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("photo with spaces.jpg")

    let original = try fixtureJPEG()
    try original.write(to: url)

    let selected = try SelectedPhoto.load(url)
    #expect(selected.url == url)
    #expect(selected.thumbnail.width == 8)
    #expect(try selected.readUnchangedJPEG() == original)
}

@Test func aJPEGExtensionAloneDoesNotMakeAFileAPhoto() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).jpg")
    try Data("Not a photo".utf8).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }

    #expect(throws: NativePexarError.self) {
        _ = try SelectedPhoto.load(url)
    }
}

private func fixtureJPEG() throws -> Data {
    let context = try #require(CGContext(
        data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ))
    let image = try #require(context.makeImage())
    let output = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(
        output, UTType.jpeg.identifier as CFString, 1, nil
    ))
    CGImageDestinationAddImage(destination, image, nil)
    try #require(CGImageDestinationFinalize(destination))
    return output as Data
}

@Test @MainActor func additionsAppendAndIgnoreAlreadyQueuedFiles() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let files = ["one.jpg", "two.jpg", "three.jpg"].map { directory.appendingPathComponent($0) }
    let jpeg = try fixtureJPEG()
    for url in files { try jpeg.write(to: url) }

    let model = TransferModel()
    await model.addPhotos(from: [files[0]])
    await model.addPhotos(from: [files[1], files[2], files[0]])
    #expect(model.queue.map(\.photo.url) == files)
    #expect(model.pendingCount == 3)

    let first = try #require(model.queue.first)
    model.removePhoto(first.id)
    #expect(model.queue.map(\.photo.url) == Array(files.dropFirst()))
}

@Test @MainActor func anUnconfirmedTransferPreservesCompletedAndPendingPhotos() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let files = ["one.jpg", "two.jpg", "three.jpg"].map { directory.appendingPathComponent($0) }
    let jpeg = try fixtureJPEG()
    for url in files { try jpeg.write(to: url) }

    let backend = InterruptingTransfer()
    let model = TransferModel(backend: backend)
    await model.addPhotos(from: files)
    await model.checkConnection()
    await model.sendQueue()
    #expect(model.queue.map(\.state) == [.sent, .unconfirmed, .pending])
    #expect(model.location == nil)

    await model.checkConnection()
    await model.sendQueue()
    #expect(model.queue.map(\.state) == [.sent, .unconfirmed, .sent])
    #expect(await backend.attempts == 3)
}

private actor InterruptingTransfer: PexarTransfer {
    private(set) var attempts = 0
    private let interruption: NativePexarError

    init(interruption: NativePexarError = .unconfirmed("1234ABCD")) {
        self.interruption = interruption
    }

    func checkConnection() -> String { "00100000" }

    func sendPhoto(location: String, jpeg: Data?) throws -> String {
        #expect(location == "00100000")
        #expect(jpeg != nil)
        attempts += 1
        if attempts == 2 { throw interruption }
        return "1234ABCD"
    }
}

@Test @MainActor func aLostConnectionBeforeSendKeepsThePhotoReadyToResume() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let files = ["one.jpg", "two.jpg"].map { directory.appendingPathComponent($0) }
    let jpeg = try fixtureJPEG()
    for url in files { try jpeg.write(to: url) }

    let backend = InterruptingTransfer(interruption: .noFrame)
    let model = TransferModel(backend: backend)
    await model.addPhotos(from: files)
    await model.checkConnection()
    await model.sendQueue()
    #expect(model.queue.map(\.state) == [.sent, .pending])
    #expect(model.location == nil)

    await model.checkConnection()
    await model.sendQueue()
    #expect(model.queue.map(\.state) == [.sent, .sent])
    #expect(await backend.attempts == 3)
}
