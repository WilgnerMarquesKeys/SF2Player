import Foundation
import Darwin

/// Mede, a cada segundo, quanto o app usa de CPU e de memória (mostrado no rodapé).
final class PerformanceMonitor {
    var onUpdate: ((String, String) -> Void)?      // (texto, dica)
    var extraText: (() -> String)?

    private var timer: Timer?
    private var lastCPU: Double = 0
    private var lastWall: TimeInterval = 0

    func start() {
        lastCPU = PerformanceMonitor.cpuSeconds()
        lastWall = ProcessInfo.processInfo.systemUptime
        let newTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.sample()
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func sample() {
        let cpu = PerformanceMonitor.cpuSeconds()
        let wall = ProcessInfo.processInfo.systemUptime
        let elapsed = max(0.001, wall - lastWall)
        let percent = max(0, (cpu - lastCPU) / elapsed * 100)
        lastCPU = cpu
        lastWall = wall

        let cores = ProcessInfo.processInfo.activeProcessorCount
        let resident = Double(PerformanceMonitor.residentBytes()) / 1_073_741_824
        let physical = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824

        var text = String(format: "CPU %.0f%%  ·  RAM %.1f de %.0f GB", percent, resident, physical)
        if let extra = extraText?(), !extra.isEmpty { text += "  ·  " + extra }
        let tip = "CPU no estilo do Monitor de Atividade: 100% = 1 núcleo inteiro. Este Mac tem \(cores) núcleo(s), então o máximo é \(cores * 100)%. "
            + "Se o áudio falha com a CPU alta ou a RAM quase cheia, use menos camadas ou SoundFonts menores."
        onUpdate?(text, tip)
    }

    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000
        let system = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000
        return user + system
    }

    private static func residentBytes() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), rebound, &count)
            }
        }
        return status == KERN_SUCCESS ? UInt64(info.resident_size) : 0
    }
}
