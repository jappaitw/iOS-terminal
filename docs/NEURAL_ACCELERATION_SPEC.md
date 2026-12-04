# 神經網路加速:理論與規格(iOS / Pocode)

日期:2026-12-04 · 狀態:理論與規格基線(實作前必讀)
關聯:docs/LOCAL_AI_PROGRESS.md、build 32(Metal offload)

---

## 1. iPhone 上的三顆運算引擎(理論)

| 引擎 | 擅長 | 程式介面 | LLM 適用性 |
|---|---|---|---|
| **CPU**(+AMX/Accelerate) | 低延遲小矩陣、控制流 | 直接 / Accelerate BLAS | 後備;**發熱大戶**(build 31 以前我們全在這裡推論) |
| **GPU**(Metal) | 大規模平行 GEMM、頻寬飽和 | Metal / MPS;llama.cpp **原生支援** | **LLM 的實用主力**(build 32 起 `-ngl 999`) |
| **ANE**(Apple Neural Engine) | 定型的 int8/fp16 張量圖,**能效比最高**(~10× perf/W vs CPU) | **只能經 Core ML**;無公開低階 API | ⚠️ 受限,見 §3 |

### 關鍵理論:LLM 推論的兩個階段,瓶頸不同

```
prompt 處理(prefill) :一次吃整段上下文 → 計算密集(compute-bound)→ GPU/ANE 有大效
token 生成(decode)  :一次一個 token,每個 token 要掃過全部權重
                      → 記憶體頻寬密集(bandwidth-bound)→ 頻寬 ≈ 速度上限
```

**decode 速度的理論天花板 ≈ 記憶體頻寬 ÷ 每 token 需讀的位元組(≈ 模型大小)**:

| 裝置 | 頻寬(est.) | 4B Q4(2.4GB)上限 | MoE A3B(active ~1.8GB)上限 |
|---|---|---|---|
| 16 Pro(A18 Pro) | ~60 GB/s | **~25 tok/s** | ~33 tok/s |
| Duo(A20 Pro,+50%) | ~90 GB/s | **~37 tok/s** | ~50 tok/s |

> 推論一:**換什麼加速器都繞不過頻寬** —— Duo 的 +50% 頻寬比任何軟體優化都值錢。
> 推論二:**MoE 的價值** = 每 token 只讀 active experts → 同頻寬下更快、或同速下跑更大的模型(§5)。
> (以上為理論上限;實測通常達 60–80%。數字待 James16pro / Duo 實測校正。)

---

## 2. 晶片規格(本專案兩台目標機)

| | **A18 Pro(16 Pro,現役 floor 機)** | **A20 Pro(iPhone Duo,開發機)** |
|---|---|---|
| 製程 | 3nm (N3E) | **2nm** |
| CPU | 6 核(2P+4E) | 6 核 |
| GPU | 6 核 | **7 核** |
| ANE | 16 核,~35 TOPS | **雙 16 核(32 核)** |
| RAM | 8 GB LPDDR5X | **12 GB LPDDR5X**(多方報導,非官方) |
| 頻寬 | ~60 GB/s | **+50%(~90 GB/s,報導值)** |
| 散熱 | 被動 | **vapor chamber(持續推論不降頻)** |
| jetsam 預算(app 可用) | ~4 GB | ~6 GB+ |

---

## 3. ANE:為什麼誘人、為什麼難(誠實評估)

**誘人**:perf/W 最高 → 同樣推論最省電最不熱;Duo 有 32 核。

**難(結構性)**:
1. **只能經 Core ML**:模型必須離線編譯成 `.mlmodelc` 固定圖;**無法直接跑 GGUF**。
2. **動態形狀不友善**:自回歸 decode 的 KV cache 每步變長,ANE 偏好靜態形狀 —— Apple 自家論文(ml-ane-transformers)用固定長度+mask 繞,工程複雜。
3. **llama.cpp 無 ANE 後端**(也不會有:ggml 的動態圖與 Core ML 編譯模型根本衝突)。
4. 權重要轉 Core ML 格式再上架/下載 → 失去「任意 GGUF」的模型自由(我們剛做完 Imported models,方向相反)。

**結論:自己把 LLM 搬上 ANE = 高工程、低回報,不做。** 但有一條免費搭 ANE 的正路 ↓

---

## 4. ANE 的正路:Apple Foundation Models framework(iOS 26+)

Apple 自家的**系統內建 ~3B 模型**,跑在 ANE 上,經 `FoundationModels` framework 呼叫:

| 特性 | 對 Pocode 的意義 |
|---|---|
| **零下載、零 RAM 佔用**(系統常駐) | 不吃我們的 jetsam 預算 —— 和 llama 的 4B **可並存** |
| 跑 ANE | 省電、不熱、不佔 GPU(GPU 留給 llama) |
| 內建 **Tool protocol**(原生工具呼叫) | 可直接接我們的 write_file / run_command |
| Guided generation(@Generable) | 結構化輸出比裸 GGUF 穩 |
| 限制 | 需 Apple Intelligence 開啟的機型;模型不可換;內容過濾;能力 ~3B 級 |

**規格定位:`apple` 後端 = 第四個 backend**(codex / claude / pocode / **apple**):
- 用途:**輕量離線任務**(改寫、摘要、簡單編輯、指令解析)—— 零成本、零發熱
- 不取代 pocode(重任務仍用 GGUF 4B/未來 MoE)
- 實作量:中小(一個 ClaudeRuntime 式的迴圈 + Tool 綁定),**無需任何模型工程**

---

## 5. 第三層路線:MoE flash-streaming(BigMoeOnEdge 理論)

LLM Hub 能「26B MoE 跑 8GB 手機」的原理:

```
MoE:每 token 只啟用 k 個 experts(如 Qwen3-30B-A3B:30B 總參、3B 活躍)
→ 把「不活躍的 experts」留在快閃儲存(NVMe ~2-4 GB/s),需要才讀
→ RAM 只需:共用層 + KV + 熱 experts cache
```

**理論帳(Qwen3-30B-A3B Q4 ≈ 17GB 總重)**:
- RAM 常駐:attention/共用層 ~2GB + expert cache 2-3GB + KV ≈ **5GB 級 → Duo(12GB)可行,16 Pro 不行**
- 速度風險:expert miss 要讀 flash(ms 級)→ 命中率決定成敗;BigMoeOnEdge 的核心就是 expert 快取策略
- 它開源、iOS build 共用 → **可研究移植**(llama.cpp 上游也有 `--cpu-moe` 類似方向)

**規格定位:Duo 到手 + Metal 版實測後評估;成功 = 手機上接近雲端小模型的本機大腦。**

---

## 6. Pocode 加速堆疊:分層規格(總表)

| 層 | 技術 | 狀態 | 預期效果 |
|---|---|---|---|
| L1 | **Metal GPU 全層 offload**(`-ngl 999`) | ✅ build 32 | tok/s ↑、發熱 ↓(待實測對比) |
| L1 | flash-attn + KV f16/q8 依機型 | ✅ 已有 | 記憶體/速度平衡 |
| L2 | **Apple FM(`apple` 後端,ANE)** | 📋 規格定稿(本文件 §4) | 零成本輕量離線 agent |
| L3 | **MoE flash-streaming** | 📋 理論定稿(§5),Duo 後評估 | 30B 級大腦上手機 |
| — | 自建 Core ML LLM / 直攻 ANE | ❌ **明確不做**(§3) | — |

### 實測協議(每層上線的驗收)
同一 prompt(固定 512 token 輸出)記錄:tok/s(prefill/decode 分開)、機身溫度、電量消耗;機型:James16pro(floor)+ Duo(到手後)。數據回填本文件 §1 的理論表。

---

## 7. 實測教訓 #1(2026-12-04,16 Pro + Qwen3 4B,build 32→33)

**現象**:`-ngl 999` + 預設 batch 2048 → 整機 UI 遲緩、溫度急升、熱節流後 stream 中斷(Turn failed)。

**機制**:UI compositor 與 llama 共用同一顆 Metal GPU —— 全層 offload + 大 batch prefill
把 GPU 打滿 = UI 餓死 + 峰值功耗拉滿 → 節流 → tok/s 崩 → 串流逾時。

**修正(build 33)**:per-device 調校取代「開到最大」——
8GB+大模型:ngl 24 / batch 256 / ctx 8K;8GB+小模型:全層 / 512 / 16K;12GB+:全層 / 1024 / 32K。

**原則**:行動裝置的加速配置是「與 UI 共存的配比問題」,不是 max 問題。LLM Hub 的
per-chip 調校本質即此。
