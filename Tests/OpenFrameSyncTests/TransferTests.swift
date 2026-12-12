import Testing
@testable import OpenFrameSync

@Test func testNativeResultOnlyAcceptsACompleteMarker() {
    let output = "SENDING 1234ABCD\nSENT 12broken\nSENT ABCD1234\n"
    #expect(NativePexar.marker("SENT", in: output) == "ABCD1234")
    #expect(NativePexar.marker("READY", in: output) == nil)
}
