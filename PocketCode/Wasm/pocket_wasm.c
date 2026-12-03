#include "pocket_wasm.h"
#include "wasm_export.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// One-time runtime init (WAMR's global state). Not thread-safe to re-enter,
// which matches the shell's one-job-at-a-time execution model.
static int ensure_runtime(char *errbuf, int errbuf_size) {
    static int initialised = 0;
    if (initialised) return 0;
    RuntimeInitArgs init_args;
    memset(&init_args, 0, sizeof(init_args));
    init_args.mem_alloc_type = Alloc_With_System_Allocator;
    if (!wasm_runtime_full_init(&init_args)) {
        snprintf(errbuf, errbuf_size, "could not initialise the wasm runtime");
        return -1;
    }
    initialised = 1;
    return 0;
}

int pocket_wasm_run(const char *wasm_path, char *argv[], int argc,
                    const char *preopen_dir, const char *cwd_env,
                    int stdout_fd, int stderr_fd,
                    char *errbuf, int errbuf_size) {
    if (ensure_runtime(errbuf, errbuf_size) != 0) return -1;
    // Each calling thread needs WAMR's signal/bound-check env.
    wasm_runtime_init_thread_env();

    FILE *f = fopen(wasm_path, "rb");
    if (!f) {
        snprintf(errbuf, errbuf_size, "cannot open %s", wasm_path);
        return -1;
    }
    fseek(f, 0, SEEK_END);
    long size = ftell(f);
    fseek(f, 0, SEEK_SET);
    if (size <= 0 || size > 256 * 1024 * 1024) {
        fclose(f);
        snprintf(errbuf, errbuf_size, "not a usable wasm file (size %ld)", size);
        return -1;
    }
    uint8_t *bytes = malloc((size_t)size);
    if (!bytes || fread(bytes, 1, (size_t)size, f) != (size_t)size) {
        fclose(f);
        free(bytes);
        snprintf(errbuf, errbuf_size, "could not read %s", wasm_path);
        return -1;
    }
    fclose(f);

    char load_err[128] = {0};
    wasm_module_t module =
        wasm_runtime_load(bytes, (uint32_t)size, load_err, sizeof(load_err));
    if (!module) {
        free(bytes);
        snprintf(errbuf, errbuf_size, "load failed: %s", load_err);
        return -1;
    }

    // WASI: the workspace root is the module's whole visible filesystem.
    const char *dirs[1] = { preopen_dir };
    char pwd_env[1024];
    snprintf(pwd_env, sizeof(pwd_env), "PWD=%s", cwd_env ? cwd_env : "/");
    const char *env[1] = { pwd_env };
    wasm_runtime_set_wasi_args_ex(module, dirs, 1, NULL, 0, env, 1, argv, argc,
                                  /*stdin*/ -1, (int64_t)stdout_fd,
                                  (int64_t)stderr_fd);

    wasm_module_inst_t inst = wasm_runtime_instantiate(
        module, /*stack*/ 512 * 1024, /*heap*/ 16 * 1024 * 1024, load_err,
        sizeof(load_err));
    if (!inst) {
        wasm_runtime_unload(module);
        free(bytes);
        snprintf(errbuf, errbuf_size, "instantiate failed: %s", load_err);
        return -1;
    }

    int exit_code = 0;
    if (!wasm_application_execute_main(inst, 0, NULL)) {
        const char *ex = wasm_runtime_get_exception(inst);
        // A clean wasi proc_exit also surfaces as an "exception"; the real
        // exit code is retrievable, so only report genuine traps.
        exit_code = (int)wasm_runtime_get_wasi_exit_code(inst);
        if (ex && !strstr(ex, "wasi proc exit")) {
            snprintf(errbuf, errbuf_size, "%s", ex);
            wasm_runtime_deinstantiate(inst);
            wasm_runtime_unload(module);
            free(bytes);
            return exit_code != 0 ? exit_code : 1;
        }
    } else {
        exit_code = (int)wasm_runtime_get_wasi_exit_code(inst);
    }

    wasm_runtime_deinstantiate(inst);
    wasm_runtime_unload(module);
    free(bytes);
    return exit_code;
}
