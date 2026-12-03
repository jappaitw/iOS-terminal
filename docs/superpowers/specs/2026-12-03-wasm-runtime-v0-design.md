# WebAssembly Runtime v0 — 設計

日期:2026-12-03 · 狀態:已核准(Jimmy)

## 目標(一句話)

讓一個**現成的 WASI .wasm 模組在 iPhone 上離線執行**,並接成 shell 指令
`wasm run foo.wasm [args…]` —— 終端可用、AI agent 的 run_command 也能呼叫。

## 為什麼

產品論點:「手機是任何機器的開發端 —— 零安裝 SSH attach + 離線也能繼續」。
離線執行目前只有內嵌 CPython。Wasm 把離線可跑的範圍擴到所有能編成
WASI wasm 的語言(C/C++/Rust/Go/Zig…),**不必**造 ViSH 式 Linux 模擬器
(單人不可行、慢、脆)。「先求通」:v0 是最終架構的地基層,之後的
「手機上編譯 C/Rust→wasm」是在其上疊加編譯層,不需 rework 本層。

## 範圍

### 做
- WAMR(wasm-micro-runtime)**解譯模式**(無 JIT,App Store 合規)+ WASI
  (libc-wasi),以靜態庫編進 app(device + simulator,比照 libgit2)。
- C shim `pocket_wasm.{c,h}`:`pocket_wasm_run(wasm_path, argv, cwd,
  stdout_fd, stderr_fd) -> exit code`;WASI preopen = 工作區根(沙箱邊界
  與 shell 相同);stdio 接到呼叫者給的 fd。
- Swift `WasmRuntime.shellCommand`:解析 `wasm run <file> [args…]`,
  pipe 串流輸出到終端;接進 `ShellServices.runWasm` 與 `ShellExecutor`
  的指令分派(與 python/git 同位)。
- 內建小 demo `hello.wasm`(資源),供驗收與使用者第一次體驗。

### 不做(v0)
- 內建編譯器(clang/wasi-sdk)— 之後的「強」層。
- wasm 的網路 socket、長駐程序、套件管理。
- 多模組連結 / component model。

## 架構

```
終端 / agent run_command
        │  "wasm run tool.wasm arg"
        ▼
ShellExecutor ── services.runWasm ──▶ WasmRuntime.swift(Swift,pipe/串流)
                                            │ pocket_wasm_run()
                                            ▼
                                    pocket_wasm.c(C shim)
                                            │ wasm_runtime_* API
                                            ▼
                                  WAMR 靜態庫(interp + libc-wasi)
                                      preopen: 工作區根
```

## 驗收標準

在 **James16pro 實機、飛航模式**:
`wasm run hello.wasm world` 輸出 `hello, world`,exit 0。
錯誤情境:檔案不存在 / 非 wasm 檔 → 清楚錯誤訊息,不 crash。

## 風險

- WAMR 的 iOS 交叉編譯(CMake flags、平台層)— 與已完成的 libgit2/CPython
  同類工作,可控;解譯模式明確支援無 JIT 平台。
- stdout 擷取:用 `wasm_runtime_set_wasi_args_ex` 的 stdio fd 參數;若該
  API 形狀不符,退回 dup2 pipe 方案(PythonRuntime 已有同款基礎設施)。
