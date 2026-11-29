import Foundation

/// Estimador de altura (autocorrelação normalizada) usado só no teste de afinação.
enum PitchDetector {

    static func rms(_ samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        var sum: Double = 0
        for s in samples { sum += Double(s) * Double(s) }
        return (sum / Double(samples.count)).squareRoot()
    }

    /// Retorna a frequência fundamental estimada (Hz) e a confiança (0...1), ou nil se não houver sinal.
    static func estimate(samples: [Float], sampleRate: Double,
                         minHz: Double = 25, maxHz: Double = 5000) -> (hz: Double, confidence: Double)? {
        let windowSize = 16384
        guard samples.count >= windowSize / 2 else { return nil }
        let n = min(windowSize, samples.count)
        let start = (samples.count - n) / 2

        var x = Array(samples[start..<(start + n)])
        var mean: Float = 0
        for value in x { mean += value }
        mean /= Float(n)
        var energy: Double = 0
        for i in 0..<n {
            x[i] -= mean
            energy += Double(x[i]) * Double(x[i])
        }
        let level = (energy / Double(n)).squareRoot()
        if level < 0.0005 { return nil }   // praticamente silêncio

        let minLag = max(2, Int(sampleRate / maxHz))
        let maxLag = min(Int(sampleRate / minHz), n / 2)
        guard maxLag > minLag + 4 else { return nil }

        // Autocorrelação normalizada
        var corr = [Double](repeating: 0, count: maxLag + 2)
        let meanEnergy = energy / Double(n)
        for lag in minLag...maxLag {
            var sum: Double = 0
            let limit = n - lag
            var i = 0
            while i < limit {
                sum += Double(x[i]) * Double(x[i + lag])
                i += 1
            }
            corr[lag] = (sum / Double(limit)) / meanEnergy
        }

        // Pula o lóbulo inicial (até a correlação cair abaixo de zero)
        var startLag = minLag
        while startLag < maxLag && corr[startLag] > 0 { startLag += 1 }
        guard startLag < maxLag - 2 else { return nil }

        var bestLag = startLag
        var bestValue = -1.0
        for lag in startLag...maxLag where corr[lag] > bestValue {
            bestValue = corr[lag]
            bestLag = lag
        }
        guard bestValue > 0.2 else { return nil }

        // Prefere o menor lag cujo pico seja ≥ 90% do melhor (evita erro de oitava para baixo)
        var chosen = bestLag
        for lag in (startLag + 1)..<maxLag {
            if corr[lag] > corr[lag - 1] && corr[lag] >= corr[lag + 1] && corr[lag] >= 0.9 * bestValue {
                chosen = lag
                break
            }
        }

        // Interpolação parabólica para precisão sub-amostra
        let y0 = corr[chosen - 1]
        let y1 = corr[chosen]
        let y2 = corr[chosen + 1]
        let denominator = y0 - 2 * y1 + y2
        let shift = denominator != 0 ? 0.5 * (y0 - y2) / denominator : 0
        let lag = Double(chosen) + shift
        guard lag > 0 else { return nil }
        return (hz: sampleRate / lag, confidence: min(1, max(0, bestValue)))
    }
}
