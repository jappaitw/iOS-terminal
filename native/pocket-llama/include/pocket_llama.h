// Minimal C interface to the embedded llama.cpp server (local models).
// The server exposes OpenAI-compatible routes on loopback — including
// /v1/responses, which the codex engine speaks natively.
#ifndef POCKET_LLAMA_H
#define POCKET_LLAMA_H

#ifdef __cplusplus
extern "C" {
#endif

/// Starts the llama server on 127.0.0.1:port serving the GGUF at model_path.
/// `chat_template_path` (may be NULL) overrides the model's embedded chat
/// template — needed for models (e.g. Qwen2.5-Coder) whose baked-in template
/// lacks the <tool_call> markup llama's parser detects.
/// `kv_f16`: 1 keeps the KV cache at f16 (faster decode); 0 uses q8_0
/// quantization (~half the KV memory, but slower). The caller picks based on
/// device RAM and model size. Returns 0 if the server thread launched; the
/// model loads async (poll GET /health).
/// `ngl`: how many layers go to the Metal GPU. 999 = all; LESS on tight
/// devices on purpose — the UI renders on the same GPU, and a fully
/// saturated GPU makes the whole phone lag and throttle.
/// `batch`: prefill batch size; smaller caps peak power (heat) at some
/// prompt-processing speed cost.
/// `cpu_moe`: 1 keeps MoE expert weights on the CPU (mmap'd from storage, only
/// the active experts paged in per token) while attention/shared layers go to
/// the GPU — this is what lets a 30B-A3B-class MoE run on a phone's RAM budget.
int pll_start(const char *model_path, int port, int context_size, const char *chat_template_path, int kv_f16, int ngl, int batch, int cpu_moe);

#ifdef __cplusplus
}
#endif

#endif
