import Foundation
import Darwin

/// Live device telemetry for the status bar: this app's CPU usage, the system
/// thermal state (iOS exposes no real temperature to apps — thermalState is the
/// public, App-Store-safe signal), and a running token estimate for the session.
final class SystemTelemetry: @unchecked Sendable {
    static let shared = SystemTelemetry()

    // MARK: Tokens (approximate, cumulative for the session)

    private let lock = NSLock()
    private var _tokens = 0

    /// ~4 chars per token is the usual rule of thumb; good enough for a meter.
    func addApproxTokens(for text: String) {
        guard !text.isEmpty else { return }
        lock.lock(); _tokens += max(1, text.count / 4); lock.unlock()
    }
    func resetTokens() { lock.lock(); _tokens = 0; lock.unlock() }
    var tokens: Int { lock.lock(); defer { lock.unlock() }; return _tokens }

    // MARK: Thermal

    var thermal: ProcessInfo.ThermalState { ProcessInfo.processInfo.thermalState }

    // MARK: CPU (this process only — iOS restricts system-wide readings)

    /// Summed CPU usage across this app's threads, in percent (can exceed 100%
    /// on multiple cores — which is the useful signal: how hard llama is working).
    func cpuPercent() -> Double {
        var threads: thread_act_array_t?
        var count = mach_msg_type_number_t(0)
        guard task_threads(mach_task_self_, &threads, &count) == KERN_SUCCESS, let threads else { return 0 }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: threads)),
                          vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
        }
        // THREAD_BASIC_INFO_COUNT is a C macro invisible to Swift: it's the size
        // of thread_basic_info_data_t in integer_t units.
        let basicInfoCount = mach_msg_type_number_t(
            MemoryLayout<thread_basic_info_data_t>.size / MemoryLayout<integer_t>.size)
        var total = 0.0
        for i in 0..<Int(count) {
            var info = thread_basic_info()
            var tcount = basicInfoCount
            let kr = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(tcount)) {
                    thread_info(threads[i], thread_flavor_t(THREAD_BASIC_INFO), $0, &tcount)
                }
            }
            if kr == KERN_SUCCESS, info.flags & TH_FLAGS_IDLE == 0 {
                total += Double(info.cpu_usage) / Double(TH_USAGE_SCALE) * 100.0
            }
        }
        return total
    }
}
