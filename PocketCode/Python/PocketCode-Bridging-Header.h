#include "pocket_python.h"
#include "../../native/pocket-codex/include/pocket_codex.h"
#include "../../native/pocket-llama/include/pocket_llama.h"
#include <git2.h>  // embedded libgit2 (ThirdParty/libgit2) for the `git` command
#include "../Wasm/pocket_wasm.h"  // WAMR interpreter for the `wasm` command
