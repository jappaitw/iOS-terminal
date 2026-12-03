import XCTest
@testable import PocketCode

/// The wasm v0 acceptance, as a test: a prebuilt WASI module runs offline with
/// its stdout reaching the shell, and bad input fails with a message (no crash).
final class WasmRuntimeTests: XCTestCase {

    private func runShell(_ line: String, in dir: URL) async -> (Int32, String) {
        let state = ShellState(root: dir)
        var services = ShellServices()
        services.runWasm = WasmRuntime.shellCommand
        let out = ShellOutput(), err = ShellOutput()
        let status = await ShellExecutor.run(try! ShellParser.parse(line), state: state,
                                             terminal: out, terminalError: err,
                                             input: nil, services: services)
        return (status, String(decoding: out.data + err.data, as: UTF8.self))
    }

    private func makeWorkspace() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wasm-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testHelloWasmRunsOffline() async throws {
        let dir = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (status, output) = await runShell("wasm run hello.wasm world", in: dir)
        XCTAssertEqual(status, 0, "output: \(output)")
        XCTAssertTrue(output.contains("hello, world"), "output: \(output)")
    }

    func testMissingFileFailsCleanly() async throws {
        let dir = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (status, output) = await runShell("wasm run nope.wasm", in: dir)
        XCTAssertNotEqual(status, 0)
        XCTAssertTrue(output.contains("no such file"), "output: \(output)")
    }

    func testGarbageFileFailsCleanly() async throws {
        let dir = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("not wasm at all".utf8).write(to: dir.appendingPathComponent("bad.wasm"))
        let (status, output) = await runShell("wasm run bad.wasm", in: dir)
        XCTAssertNotEqual(status, 0)
        XCTAssertTrue(output.contains("wasm:"), "output: \(output)")
    }
}
