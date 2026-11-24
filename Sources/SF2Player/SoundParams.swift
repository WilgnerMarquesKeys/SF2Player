import Foundation

/// Os 8 knobs do "som" da camada (igual ao painel de referência).
enum SoundParam: Int, CaseIterable {
    case cutoff = 0
    case release
    case compressor
    case reverb
    case sustain
    case low
    case mid
    case high

    var title: String {
        switch self {
        case .cutoff: return "Cutoff"
        case .release: return "Release"
        case .compressor: return "Compressor"
        case .reverb: return "Reverb"
        case .sustain: return "Sustain"
        case .low: return "Low"
        case .mid: return "Mid"
        case .high: return "High"
        }
    }

    var defaultValue: Double {
        switch self {
        case .cutoff: return 1.0      // filtro aberto
        case .release: return 0.0     // release original do SoundFont
        case .compressor: return 0.0  // desligado
        case .reverb: return 0.0
        case .sustain: return 1.0     // sem queda
        case .low, .mid, .high: return 0.5   // 0 dB
        }
    }

    var isBipolar: Bool {
        switch self {
        case .low, .mid, .high: return true
        default: return false
        }
    }

    // Conversões do valor do knob (0...1) para unidades reais
    static func cutoffHz(_ v: Double) -> Double { return 200.0 * pow(100.0, v) }   // 200 Hz ... 20 kHz
    static func releaseSeconds(_ v: Double) -> Double { return v * v * 8.0 }       // 0 ... 8 s
    static func gainDB(_ v: Double) -> Double { return (v - 0.5) * 24.0 }          // -12 ... +12 dB

    func displayText(_ v: Double) -> String {
        switch self {
        case .cutoff:
            if v >= 0.995 { return "Aberto" }
            let hz = SoundParam.cutoffHz(v)
            return hz >= 1000 ? String(format: "%.1f kHz", hz / 1000) : String(format: "%.0f Hz", hz)
        case .release:
            let s = SoundParam.releaseSeconds(v)
            return s < 0.05 ? "Original" : String(format: "%.1f s", s)
        case .compressor, .reverb, .sustain:
            return "\(Int((v * 100).rounded()))%"
        case .low, .mid, .high:
            return String(format: "%+.0f dB", SoundParam.gainDB(v))
        }
    }
}
