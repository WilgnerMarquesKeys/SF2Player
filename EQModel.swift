import Foundation

/// Conversões entre os valores 0–1 dos knobs e unidades reais (compressor, envelope e efeitos).
enum FXMap {
    static func attackSeconds(_ v: Double) -> Double { return v * v * 5 }
    static func decaySeconds(_ v: Double) -> Double { return 0.05 + v * v * 8 }
    static func compThreshold(_ v: Double) -> Double { return -40 + v * 40 }       // dB
    static func compHeadroom(_ v: Double) -> Double { return 0.1 + v * 39.9 }      // dB
    static func compAttack(_ v: Double) -> Double { return 0.0001 + v * 0.2 }      // s
    static func compRelease(_ v: Double) -> Double { return 0.01 + v * 3 }         // s
    static func compGain(_ v: Double) -> Double { return -20 + v * 40 }            // dB
    static func delayTime(_ v: Double) -> Double { return v * 1.5 }                // s
    static func delayFeedback(_ v: Double) -> Double { return v * 90 }             // %
    static func driveGain(_ v: Double) -> Double { return -6 + v * 26 }            // dB
    static func lfoRate(_ v: Double) -> Double { return 0.5 + v * 11.5 }           // Hz
}

/// Matemática do equalizador: resposta em frequência (para desenhar o gráfico).
enum EQMath {
    static let sampleRate = 44100.0

    struct Biquad {
        let b0: Double, b1: Double, b2: Double
        let a0: Double, a1: Double, a2: Double
    }

    /// Frequência (Hz) ↔ posição horizontal (0...1) numa escala logarítmica de 20 Hz a 20 kHz.
    static func position(forFrequency f: Double) -> Double {
        return log10(max(20, min(20000, f)) / 20) / 3.0
    }

    static func frequency(forPosition p: Double) -> Double {
        return 20 * pow(10, max(0, min(1, p)) * 3.0)
    }

    static func biquad(type: Int, frequency: Double, gain: Double, q: Double) -> Biquad {
        let f = max(20, min(20000, frequency))
        let w0 = 2 * Double.pi * f / sampleRate
        let cosw = cos(w0)
        let sinw = sin(w0)
        let safeQ = max(0.1, min(20, q))
        let alpha = sinw / (2 * safeQ)
        let a = pow(10, gain / 40)

        switch type {
        case 1, 2:
            let sqrtA = a.squareRoot()
            let alphaS = sinw / 2 * (2.0).squareRoot()
            if type == 1 {   // prateleira grave
                return Biquad(b0: a * ((a + 1) - (a - 1) * cosw + 2 * sqrtA * alphaS),
                              b1: 2 * a * ((a - 1) - (a + 1) * cosw),
                              b2: a * ((a + 1) - (a - 1) * cosw - 2 * sqrtA * alphaS),
                              a0: (a + 1) + (a - 1) * cosw + 2 * sqrtA * alphaS,
                              a1: -2 * ((a - 1) + (a + 1) * cosw),
                              a2: (a + 1) + (a - 1) * cosw - 2 * sqrtA * alphaS)
            }
            return Biquad(b0: a * ((a + 1) + (a - 1) * cosw + 2 * sqrtA * alphaS),   // prateleira aguda
                          b1: -2 * a * ((a - 1) + (a + 1) * cosw),
                          b2: a * ((a + 1) + (a - 1) * cosw - 2 * sqrtA * alphaS),
                          a0: (a + 1) - (a - 1) * cosw + 2 * sqrtA * alphaS,
                          a1: 2 * ((a - 1) - (a + 1) * cosw),
                          a2: (a + 1) - (a - 1) * cosw - 2 * sqrtA * alphaS)
        case 3:   // passa-altas
            return Biquad(b0: (1 + cosw) / 2, b1: -(1 + cosw), b2: (1 + cosw) / 2,
                          a0: 1 + alpha, a1: -2 * cosw, a2: 1 - alpha)
        case 4:   // notch
            return Biquad(b0: 1, b1: -2 * cosw, b2: 1, a0: 1 + alpha, a1: -2 * cosw, a2: 1 - alpha)
        default:  // sino
            return Biquad(b0: 1 + alpha * a, b1: -2 * cosw, b2: 1 - alpha * a,
                          a0: 1 + alpha / a, a1: -2 * cosw, a2: 1 - alpha / a)
        }
    }

    static func lowPass(frequency: Double) -> Biquad {
        let f = max(20, min(20000, frequency))
        let w0 = 2 * Double.pi * f / sampleRate
        let cosw = cos(w0)
        let alpha = sin(w0) / (2 * 0.707)
        return Biquad(b0: (1 - cosw) / 2, b1: 1 - cosw, b2: (1 - cosw) / 2,
                      a0: 1 + alpha, a1: -2 * cosw, a2: 1 - alpha)
    }

    static func magnitudeDB(_ b: Biquad, at frequency: Double) -> Double {
        let w = 2 * Double.pi * frequency / sampleRate
        let c1 = cos(w), s1 = sin(w), c2 = cos(2 * w), s2 = sin(2 * w)
        let numRe = b.b0 + b.b1 * c1 + b.b2 * c2
        let numIm = -(b.b1 * s1 + b.b2 * s2)
        let denRe = b.a0 + b.a1 * c1 + b.a2 * c2
        let denIm = -(b.a1 * s1 + b.a2 * s2)
        let num = numRe * numRe + numIm * numIm
        let den = denRe * denRe + denIm * denIm
        return 10 * log10(max(1e-12, num) / max(1e-12, den))
    }

    /// Resposta total (dB) numa frequência: 8 bandas + "tom" (Low/Mid/High) + passa-baixa (Cutoff).
    /// `low`, `mid`, `high` em dB; `cutoff` de 0 a 1 (1 = aberto).
    static func totalResponse(bands: [EQBandState], low: Double, mid: Double, high: Double,
                              cutoff: Double, at frequency: Double) -> Double {
        var total = 0.0
        for band in bands where band.enabled {
            let usesGain = band.type <= 2
            if usesGain && abs(band.gain) < 0.05 { continue }
            total += magnitudeDB(biquad(type: band.type, frequency: band.frequency, gain: band.gain, q: band.q), at: frequency)
        }
        if abs(low) > 0.05 {
            total += magnitudeDB(biquad(type: 1, frequency: 120, gain: low, q: 0.7), at: frequency)
        }
        if abs(mid) > 0.05 {
            total += magnitudeDB(biquad(type: 0, frequency: 1000, gain: mid, q: 0.92), at: frequency)
        }
        if abs(high) > 0.05 {
            total += magnitudeDB(biquad(type: 2, frequency: 6500, gain: high, q: 0.7), at: frequency)
        }
        if cutoff < 0.995 {
            total += magnitudeDB(lowPass(frequency: SoundParam.cutoffHz(cutoff)), at: frequency)
        }
        return total
    }
}
