// Embedded WebAssembly runtime (WAMR interpreter + WASI).
// Runs a prebuilt WASI .wasm module with the workspace as its filesystem root —
// offline, in-process, App Store compliant (pure interpreter, no JIT).
#ifndef POCKET_WASM_H
#define POCKET_WASM_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Runs `wasm_path` as a WASI command module.
///  - argv/argc: program arguments (argv[0] should be the program name)
///  - preopen_dir: host directory the module may access (the workspace root);
///    it is mapped to "/" inside the module
///  - cwd_env: value for the PWD environment variable (informational)
///  - stdout_fd/stderr_fd: host fds that receive the module's output
/// Returns the module's exit code, or a negative value with a message in
/// `errbuf` when loading/instantiation fails.
int pocket_wasm_run(const char *wasm_path, char *argv[], int argc,
                    const char *preopen_dir, const char *cwd_env,
                    int stdout_fd, int stderr_fd,
                    char *errbuf, int errbuf_size);

#ifdef __cplusplus
}
#endif

#endif
