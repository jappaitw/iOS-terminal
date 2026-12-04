import Foundation

/// When the user has chosen a local model, boots the embedded llama.cpp server
/// and registers it as a codex model provider. Returns nil when no local model
/// is active or it fails to start.
enum LocalModelBackend {
    struct Active { let model: String; let provider: String }

    private static let lock = NSLock()
    private static var running: Active?
    private static let port: Int32 = 8080
    static let providerName = "pocodelocal"

    static func ensureRunning(out: (String) -> Void) async -> Active? {
        let activeID = await MainActor.run { ModelStore.shared.activeModelID }
        guard let activeID else { return nil }

        lock.lock()
        let cached = running
        lock.unlock()
        if let cached {
            // Don't trust the cache blindly: the server thread can die (e.g. the
            // app was backgrounded mid-inference and iOS revoked Metal access).
            // pll_start allows a restart once the old thread has exited, so fall
            // through to the normal boot path and bring it back automatically.
            if await isHealthyOnce() { return cached }
            lock.lock(); running = nil; lock.unlock()
            out("\u{1B}[33mLocal model stopped (likely backgrounded mid-answer) — restarting…\u{1B}[0m\r\n")
        }

        let (ggufPath, templateName, isMoE) = await MainActor.run { () -> (String, String?, Bool) in
            let store = ModelStore.shared
            let moe = store.catalog.first { $0.id == activeID }?.moe ?? false
            return (store.fileURL(for: activeID).path, store.template(for: activeID), moe)
        }
        guard FileManager.default.fileExists(atPath: ggufPath) else {
            out("\u{1B}[33mLocal model file missing.\u{1B}[0m\r\n")
            return nil
        }

        let template = templateName.flatMap { Bundle.main.path(forResource: $0, ofType: "jinja") }
        let tuning = tuningForDevice(modelPath: ggufPath)
        let f16 = useF16KV(modelPath: ggufPath)
        // MoE: attention/shared on GPU (ngl high), experts stream on CPU via --cpu-moe.
        let ngl = isMoE ? 999 : tuning.ngl
        out("\u{1B}[2mStarting local model… (context \(tuning.ctx / 1024)K, KV \(f16 ? "f16" : "q8_0"), \(isMoE ? "MoE experts on CPU" : "GPU layers \(ngl == 999 ? "all" : String(ngl)))")\u{1B}[0m\r\n")
        let rc = pll_start(ggufPath, port, tuning.ctx, template, f16 ? 1 : 0, ngl, tuning.batch, isMoE ? 1 : 0)
        if rc != 0 {
            out("\u{1B}[33mLocal model already running or failed.\u{1B}[0m\r\n")
        }
        if await waitHealthy() {
            let active = Active(model: ggufPath, provider: providerName)
            lock.lock(); running = active; lock.unlock()
            out("\u{1B}[32m✓ Local model ready (offline).\u{1B}[0m\r\n")
            return active
        }
        out("\u{1B}[33mLocal model didn't become ready.\u{1B}[0m\r\n")
        return nil
    }

    static func registerProviderIfNeeded(home: URL) {
        let config = home.appendingPathComponent("config.toml")
        var text = (try? String(contentsOf: config, encoding: .utf8)) ?? ""
        guard !text.contains("model_providers.\(providerName)") else { return }
        text += """

        [model_providers.\(providerName)]
        name = "Pocode Local"
        base_url = "http://127.0.0.1:\(port)/v1"
        wire_api = "responses"
        """
        try? text.write(to: config, atomically: true, encoding: .utf8)
    }

    /// Per-device inference tuning. The lesson from the field (16 Pro + 4B,
    /// build 32): the UI renders on the SAME Metal GPU — full offload plus the
    /// default 2048 prefill batch saturated it, the whole phone lagged, heat
    /// spiked, thermal throttling killed the stream. A big model on a tight
    /// device therefore gets a PARTIAL offload (GPU and CPU share the work,
    /// the compositor breathes), a small prefill batch (caps peak power) and
    /// a halved context (wired-memory pressure).
    private static func tuningForDevice(modelPath: String) -> (ctx: Int32, ngl: Int32, batch: Int32) {
        let ramGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        let bytes = (try? FileManager.default.attributesOfItem(atPath: modelPath)[.size] as? Int) ?? 0
        let modelGB = Double(bytes ?? 0) / 1_073_741_824
        // If the phone is already warm, start conservative to avoid tripping
        // thermal throttling mid-answer (which collapses speed anyway).
        let hot = ProcessInfo.processInfo.thermalState == .serious
            || ProcessInfo.processInfo.thermalState == .critical

        if ramGB >= 11 { return (32768, hot ? 32 : 999, hot ? 512 : 1024) }  // Duo-class
        // 4B on 8GB: batch 256 strangled prefill — agent turns re-ingest a long
        // system prompt every time, so prompt processing dominates felt speed.
        // 512 restores prefill; ngl 28 takes a bit more GPU while still leaving
        // the compositor room (24 was UI-safe but slow). When already hot, drop
        // to a cooler point.
        if modelGB >= 2.0 { return hot ? (4096, 16, 256) : (8192, 28, 512) }
        return (contextSizeForDevice(), 999, hot ? 256 : 512)  // small model
    }

    /// The KV cache grows with the conversation and, with a long agent loop, is
    /// what pushes a memory-tight device past its jetsam limit mid-turn. An app
    /// gets roughly half of physical RAM, and a 3B model's KV at q8_0 is ~20MB
    /// per 1K tokens, so we size the context to the device: 8GB phones get 16K
    /// (enough for codex's system prompt + a real task), 12GB+ get 32K.
    private static func contextSizeForDevice() -> Int32 {
        let gb = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        switch gb {
        case ..<7:  return 8192    // 6GB (older/base devices)
        case ..<11: return 16384   // 8GB (16 Pro, most current phones)
        default:    return 32768   // 12GB+ (Pro Max / iPad)
        }
    }

    /// f16 KV decodes faster; q8_0 halves KV memory. Keep f16 unless a big model
    /// on a tight device would risk a jetsam OOM: a 3B (~2GB) + f16 KV at a long
    /// context on an 8GB phone is borderline, so those fall back to q8_0. Small
    /// models and roomy (12GB+) devices always get the faster f16.
    private static func useF16KV(modelPath: String) -> Bool {
        let gb = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        if gb >= 11 { return true }                       // 12GB+ : always fast
        let attrs = try? FileManager.default.attributesOfItem(atPath: modelPath)
        let bytes = (attrs?[.size] as? Int) ?? 0
        let modelGB = Double(bytes) / 1_073_741_824
        return modelGB <= 1.4                              // ≤~1.5B Q4 → fast; 3B on 8GB → q8_0
    }

    private static func waitHealthy() async -> Bool {
        for _ in 0..<180 {
            if await isHealthyOnce() { return true }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return false
    }

    /// One quick probe (no retries) — used to verify a cached server is still alive.
    private static func isHealthyOnce() async -> Bool {
        let url = URL(string: "http://127.0.0.1:\(port)/health")!
        var req = URLRequest(url: url); req.timeoutInterval = 2
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return false }
        return String(decoding: data, as: UTF8.self).contains("ok")
    }

    /// Whether a local model server was started this app run (BackgroundGrace
    /// checks this: keeping the process running in the background while llama
    /// is mid-inference lets iOS's Metal revocation kill the server thread, so
    /// local-model sessions suspend immediately instead).
    static var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return running != nil
    }
}
