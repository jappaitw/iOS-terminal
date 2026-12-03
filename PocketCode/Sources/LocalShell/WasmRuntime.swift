import Foundation

/// The `wasm` shell command: runs a prebuilt WASI .wasm module on-device via the
/// embedded WAMR interpreter — offline, sandboxed to the workspace.
///
///   wasm run tool.wasm [args…]
///
/// This is the "runs anywhere" half of local execution: anything compiled to
/// WASI (C/C++/Rust/Go/Zig…) executes without a toolchain on the phone.
enum WasmRuntime {
    static let shellCommand: (@Sendable (ShellContext) async -> Int32)? = { ctx in
        await run(ctx)
    }

    private static func run(_ ctx: ShellContext) async -> Int32 {
        let args = Array(ctx.args.dropFirst())
        guard args.first == "run", args.count >= 2 else {
            ctx.stdout.line("usage: wasm run <file.wasm> [args…]")
            ctx.stdout.line("Runs a WASI WebAssembly module offline (workspace is its filesystem).")
            return args.isEmpty || args.first == "help" || args.first == "--help" ? 0 : 2
        }

        var file: URL
        do {
            file = try ctx.resolve(args[1])
        } catch {
            return ctx.fail("\(args[1]): \(error.localizedDescription)")
        }
        if !FileManager.default.fileExists(atPath: file.path) {
            // Bundled demo modules (e.g. hello.wasm) work out of the box.
            let name = (args[1] as NSString).lastPathComponent
            let base = (name as NSString).deletingPathExtension
            if let bundled = Bundle.main.url(forResource: base, withExtension: "wasm", subdirectory: "wasm")
                ?? Bundle.main.url(forResource: base, withExtension: "wasm") {
                file = bundled
            } else {
                return ctx.fail("\(args[1]): no such file")
            }
        }

        // Module argv: program name + its arguments.
        let moduleArgs = [file.lastPathComponent] + args.dropFirst(2)

        // Pipe the module's stdout/stderr straight to the terminal.
        var fds: [Int32] = [0, 0]
        guard pipe(&fds) == 0 else { return ctx.fail("could not create a pipe") }
        let readFD = fds[0], writeFD = fds[1]

        let reader = Thread {
            let handle = FileHandle(fileDescriptor: readFD, closeOnDealloc: true)
            while true {
                let data = handle.availableData
                if data.isEmpty { break }
                ctx.stdout.write(data)
            }
        }
        reader.start()

        let root = ctx.state.sandbox.root.path
        let cwd = ctx.state.cwd.path
        let exit: Int32 = await withCheckedContinuation { cont in
            Thread.detachNewThread {
                var errbuf = [CChar](repeating: 0, count: 512)
                // C argv: stable mutable strings for the call's duration.
                var cArgs: [UnsafeMutablePointer<CChar>?] = moduleArgs.map { strdup($0) }
                let code = pocket_wasm_run(file.path, &cArgs, Int32(moduleArgs.count),
                                           root, cwd, writeFD, writeFD,
                                           &errbuf, Int32(errbuf.count))
                cArgs.forEach { free($0) }
                close(writeFD) // EOF for the reader
                let message = String(cString: errbuf)
                if !message.isEmpty { ctx.stderr.line("wasm: \(message)") }
                cont.resume(returning: Int32(code))
            }
        }
        // Reader drains to EOF after the write end closes.
        while !reader.isFinished { usleep(10_000) }
        return exit
    }
}
