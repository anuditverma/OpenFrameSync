import Darwin
import Foundation

enum LocalCommandError: Error {
    case timedOut
}

struct LocalCommand {
    let status: Int32
    let output: String

    static func run(executable: String, arguments: [String], timeout: TimeInterval) throws -> Self {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenFrameSync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        let outputURL = directory.appendingPathComponent("output")
        try Data().write(to: outputURL)
        let output = try FileHandle(forUpdating: outputURL)
        defer { try? output.close() }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = ["LC_ALL": "C", "PATH": "/usr/bin:/bin"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        try process.run()
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            if process.isRunning { process.terminate() }
            if exited.wait(timeout: .now() + 2) == .timedOut && process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
            process.waitUntilExit()
            throw LocalCommandError.timedOut
        }
        try output.seek(toOffset: 0)
        let result = String(decoding: try output.read(upToCount: 256 * 1024) ?? Data(), as: UTF8.self)
        let status = process.terminationReason == .exit ? process.terminationStatus : -1
        return LocalCommand(status: status, output: result)
    }
}
