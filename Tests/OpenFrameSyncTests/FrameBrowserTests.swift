import Foundation
import Testing
@testable import OpenFrameSync

@Test func frameListingDecodesNamesAndOptionalSizes() throws {
    let output = """
        PTP 0x1007 → 0x2001
        FILES {"totalCount":3,"canDelete":true,"connectionID":"00000000000000FF","entries":[{"id":5,"name":"été photo.jpg","isFolder":false,"bytes":4096,"fingerprint":"one","isProtected":false},{"id":6,"name":"Album","isFolder":true,"bytes":null,"fingerprint":"two","isProtected":true}]}
        """
    let listing = try FrameFileListing.parse(output)
    #expect(listing.totalCount == 3)
    #expect(listing.canDelete)
    #expect(listing.connectionID == "00000000000000FF")
    #expect(listing.entries.map(\.name) == ["été photo.jpg", "Album"])
    #expect(listing.entries.map(\.bytes) == [4096, nil])
}

@Test func anIncompleteHelperResponseIsNotAnEmptyFrame() {
    #expect(throws: NativePexarError.self) {
        _ = try FrameFileListing.parse("PTP 0x1007 → 0x2001")
    }
}

@Test func copyingAFrameFileKeepsAnExistingMacFile() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let existing = folder.appendingPathComponent("test.jpg")
    let staging = folder.appendingPathComponent("staging")
    let original = Data("existing file".utf8)
    let downloaded = Data("downloaded copy".utf8)
    try original.write(to: existing)
    try downloaded.write(to: staging)

    let saved = try NativePexar.saveCopy(staging, named: "test.jpg", to: folder)
    #expect(saved.lastPathComponent == "test (2).jpg")
    #expect(try Data(contentsOf: existing) == original)
    #expect(try Data(contentsOf: saved) == downloaded)
}

@Test @MainActor func batchCopyUsesTheSelectedFilesInListOrder() async throws {
    let backend = BrowserTestBackend()
    let model = FrameBrowserModel(backend: backend)
    await model.refresh(location: "00100000")
    model.selectAllFiles()
    #expect(model.selectedIDs == [1, 2, 3])
    model.selectedIDs = [3, 1]
    await model.copy(location: "00100000", entries: model.selected, to: URL(fileURLWithPath: "/tmp"))
    #expect(await backend.copiedIDs == [1, 3])
    #expect(model.status == "Copied 2 files to Mac.")
}

@Test @MainActor func batchDeleteStopsAfterAnUnconfirmedFileAndRefreshes() async {
    let backend = BrowserTestBackend()
    let model = FrameBrowserModel(backend: backend)
    await model.refresh(location: "00100000")
    model.selectAllFiles()
    await model.delete(location: "00100000", entries: model.selected)
    #expect(await backend.deleteAttempts == [1, 2])
    #expect(model.listing?.entries.map(\.id) == [2, 3, 4])
    #expect(model.selectedIDs.isEmpty)
    #expect(model.status?.hasPrefix("Deleted 1 of 3 files.") == true)
}

private actor BrowserTestBackend: FrameFileAccess {
    private(set) var copiedIDs: [UInt32] = []
    private(set) var deleteAttempts: [UInt32] = []
    private var remaining: [UInt32] = [1, 2, 3, 4]

    func listFrameFiles(location: String) -> FrameFileListing {
        let entries = remaining.map {
            FrameFileListing.Entry(
                id: $0, name: "File \($0)", isFolder: $0 == 4, bytes: 100,
                fingerprint: "Fingerprint \($0)", isProtected: false
            )
        }
        return FrameFileListing(entries: entries, totalCount: entries.count, connectionID: "verified", canDelete: true)
    }

    func copyFrameFile(location: String, connectionID: String, entry: FrameFileListing.Entry,
                       to folder: URL) -> URL {
        copiedIDs.append(entry.id)
        return folder.appendingPathComponent(entry.name)
    }

    func deleteFrameFile(location: String, connectionID: String, entry: FrameFileListing.Entry) throws {
        deleteAttempts.append(entry.id)
        if entry.id == 2 { throw NativePexarError.deleteUnconfirmed }
        remaining.removeAll { $0 == entry.id }
    }
}
