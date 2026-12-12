import Foundation
import Testing
@testable import OpenFrameSync

private let samplePhoto = URL(fileURLWithPath: "/tmp/OpenFrameSync test photo.jpg")
private let summary = """
    Camera summary:
    Manufacturer: Lexar
    Model: Pexar Frame
    Device Capabilities:
        File Download, File Deletion, File Upload
    Storage Devices Summary:
    store_00010001:
        StorageDescription: Internal shared storage
        Access Capability: Read-Write
    """

private let folderOutput = """
    There is 1 folder in folder '/store_00010001'.
     - DCIM
    There are 0 folders in folder '/store_00010001/DCIM'.
    """

private let frame = Frame(port: "usb:001,002", destination: "/store_00010001/DCIM")

@Test func testUploadIsBoundToProbedPortAndFolder() async throws {
    let backend = GPhoto { arguments, _ in
        switch arguments {
        case ["--auto-detect"]:
            return "USB PTP Camera                 usb:001,002"
        case ["--port", frame.port, "--summary"]:
            return summary
        case ["--port", frame.port, "--folder", "/store_00010001", "--list-folders"]:
            return folderOutput
        default:
            #expect(arguments == [
                "--port", frame.port, "--folder", frame.destination, "--upload-file", samplePhoto.path,
            ])
            return ""
        }
    }
    let detected = try await backend.findFrame()
    #expect(detected == frame)
    try await backend.sendTestPhoto(samplePhoto, to: frame)
}

@Test func testDifferentPortIsNeverWrittenTo() async {
    let backend = GPhoto { arguments, _ in
        switch arguments.last {
        case "--auto-detect": return "USB PTP Camera                 usb:001,003"
        case "--summary": return summary
        case "--list-folders": return folderOutput
        default:
            Issue.record("An unselected frame must not receive a write")
            return ""
        }
    }
    do {
        try await backend.sendTestPhoto(samplePhoto, to: frame)
        Issue.record("The frame changed before the upload")
    } catch {
        #expect(error as? TransferError == .changedFrame)
    }
}

@Test func testDetectionWithoutFrameDoesNotWrite() async {
    let backend = GPhoto { arguments, _ in
        #expect(arguments == ["--auto-detect"])
        return "Model                          Port"
    }
    do {
        _ = try await backend.findFrame()
        Issue.record("No frame was connected")
    } catch {
        #expect(error as? TransferError == .noFrame)
    }
}

@Test func testNestedDCIMIsNotTheStoreDestination() {
    let nested = """
        There is 1 folder in folder '/store_00010001'.
         - Pictures
        There is 1 folder in folder '/store_00010001/Pictures'.
         - DCIM
        """
    #expect(!GPhoto.hasDCIM(in: nested, store: "store_00010001"))
}

@Test func testNativeResultOnlyAcceptsACompleteMarker() {
    let output = "SENDING 1234ABCD\nSENT 12broken\nSENT ABCD1234\n"
    #expect(NativePexar.marker("SENT", in: output) == "ABCD1234")
    #expect(NativePexar.marker("READY", in: output) == nil)
}
