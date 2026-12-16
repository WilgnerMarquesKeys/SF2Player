import Foundation

/// Análise espectral (FFT) em bandas de oitava — usada só no teste do EQ.
enum SpectrumAnalyzer {
    static let bandNames = ["31–62", "62–125", "125–250", "250–500", "500–1k", "1k–2k", "2k–4k", "4k–8k", "8k–16k"]
    private static let edges: [Double] = [31.25, 62.5, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    /// Nível (dB) em cada banda de oitava, ou nil se a captura for curta demais.
    static func bandLevelsDB(samples: [Float], sampleRate: Double) -> [Double]? {
        let n = 16384
        guard samples.count >= n else { return nil }
        let start = (samples.count - n) / 2
        var re = [Double](repeating: 0, count: n)
        var im = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let window = 0.5 - 0.5 * cos(2.0 * Double.pi * Double(i) / Double(n - 1))
            re[i] = Double(samples[start + i]) * window
        }
        fft(&re, &im)

        var power = [Double](repeating: 0, count: 9)
        let binHz = sampleRate / Double(n)
        for k in 1..<(n / 2) {
            let frequency = Double(k) * binHz
            for band in 0..<9 where frequency >= edges[band] && frequency < edges[band + 1] {
                power[band] += re[k] * re[k] + im[k] * im[k]
            }
        }
        return power.map { 10.0 * log10($0 + 1e-12) }
    }

    private static func fft(_ re: inout [Double], _ im: inout [Double]) {
        let n = re.count
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 {
                j ^= bit
                bit >>= 1
            }
            j ^= bit
            if i < j {
                re.swapAt(i, j)
                im.swapAt(i, j)
            }
        }
        var length = 2
        while length <= n {
            let angle = -2.0 * Double.pi / Double(length)
            let wLenRe = cos(angle)
            let wLenIm = sin(angle)
            let half = length / 2
            var i = 0
            while i < n {
                var wRe = 1.0
                var wIm = 0.0
                for k in 0..<half {
                    let uRe = re[i + k]
                    let uIm = im[i + k]
                    let vRe = re[i + k + half] * wRe - im[i + k + half] * wIm
                    let vIm = re[i + k + half] * wIm + im[i + k + half] * wRe
                    re[i + k] = uRe + vRe
                    im[i + k] = uIm + vIm
                    re[i + k + half] = uRe - vRe
                    im[i + k + half] = uIm - vIm
                    let nextRe = wRe * wLenRe - wIm * wLenIm
                    wIm = wRe * wLenIm + wIm * wLenRe
                    wRe = nextRe
                }
                i += length
            }
            length <<= 1
        }
    }
}

struct EQTestCase {
    let label: String
    let low: Float
    let mid: Float
    let high: Float
    let cutoff: Float
}

struct EQTestResult {
    let testCase: EQTestCase
    let bandsDB: [Double]?    // nil = captura curta demais
    let rms: Double           // volume medido na captura (0 = silêncio total)
}

/// Toca a mesma nota várias vezes com o EQ em posições diferentes e mede o que mudou no áudio de saída.
final class EQTestRunner {
    private let audio: MultiSamplerEngine
    private let layerIndex: Int
    private let note: Int
    private let cases: [EQTestCase]
    private let progress: (String) -> Void
    private let completion: ([EQTestResult]) -> Void
    private var results: [EQTestResult] = []
    private var position = 0

    init(audio: MultiSamplerEngine, layerIndex: Int, note: Int, cases: [EQTestCase],
         progress: @escaping (String) -> Void,
         completion: @escaping ([EQTestResult]) -> Void) {
        self.audio = audio
        self.layerIndex = layerIndex
        self.note = note
        self.cases = cases
        self.progress = progress
        self.completion = completion
    }

    func start() {
        audio.installCaptureTap()
        next()
    }

    private func next() {
        guard position < cases.count else {
            audio.removeCaptureTap()
            completion(results)
            return
        }
        let testCase = cases[position]
        progress("Testando EQ: \(testCase.label) (\(position + 1) de \(cases.count))…")
        audio.setEQ(low: testCase.low, mid: testCase.mid, high: testCase.high,
                    cutoff: testCase.cutoff, layer: layerIndex)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self = self else { return }
            self.audio.testNoteOn(layer: self.layerIndex, note: UInt8(self.note), velocity: 100)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.audio.beginCapture()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                    guard let self = self else { return }
                    let capture = self.audio.endCapture()
                    self.audio.testNoteOff(layer: self.layerIndex, note: UInt8(self.note))
                    DispatchQueue.global(qos: .userInitiated).async {
                        let bands = SpectrumAnalyzer.bandLevelsDB(samples: capture.samples,
                                                                  sampleRate: capture.sampleRate)
                        let level = PitchDetector.rms(capture.samples)
                        DispatchQueue.main.async {
                            self.results.append(EQTestResult(testCase: testCase, bandsDB: bands, rms: level))
                            self.position += 1
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.next() }
                        }
                    }
                }
            }
        }
    }
}

enum EQTestReport {

    static let cases: [EQTestCase] = [
        EQTestCase(label: "Neutro", low: 0.5, mid: 0.5, high: 0.5, cutoff: 1.0),
        EQTestCase(label: "Low -12 dB", low: 0.0, mid: 0.5, high: 0.5, cutoff: 1.0),
        EQTestCase(label: "Low +12 dB", low: 1.0, mid: 0.5, high: 0.5, cutoff: 1.0),
        EQTestCase(label: "Mid -12 dB", low: 0.5, mid: 0.0, high: 0.5, cutoff: 1.0),
        EQTestCase(label: "Mid +12 dB", low: 0.5, mid: 1.0, high: 0.5, cutoff: 1.0),
        EQTestCase(label: "High -12 dB", low: 0.5, mid: 0.5, high: 0.0, cutoff: 1.0),
        EQTestCase(label: "High +12 dB", low: 0.5, mid: 0.5, high: 1.0, cutoff: 1.0),
        EQTestCase(label: "Cutoff 200 Hz", low: 0.5, mid: 0.5, high: 0.5, cutoff: 0.0),
        EQTestCase(label: "Cutoff 2 kHz", low: 0.5, mid: 0.5, high: 0.5, cutoff: 0.5)
    ]

    private static func pad(_ text: String, _ width: Int) -> String {
        return text.count >= width ? text : text + String(repeating: " ", count: width - text.count)
    }

    static func make(layerNumber: Int, presetName: String, note: Int, results: [EQTestResult]) -> String {
        var lines: [String] = []
        lines.append("RELATÓRIO DO EQ — Céu na Terra")
        lines.append("Camada \(layerNumber) · \(presetName) · nota de teste \(Theme.noteName(note)) velocity 100")
        lines.append("Colunas = bandas de oitava (Hz): " + SpectrumAnalyzer.bandNames.joined(separator: " | "))
        lines.append("Valores = variação em dB em relação ao caso Neutro")
        lines.append("")

        let neutralRMS = results.first?.rms ?? 0
        guard let neutral = results.first?.bandsDB, neutralRMS >= 0.0005 else {
            lines.append(String(format: "SEM SOM NA CAPTURA: a nota de teste saiu em silêncio (volume medido %.5f).", neutralRMS))
            lines.append("Isso NÃO significa que o EQ funciona nem que falha: nenhum controle pôde ser medido.")
            lines.append("")
            lines.append("Confira, nesta ordem:")
            lines.append("  1. A camada terminou de carregar? A barra de baixo deve mostrar \"Camada N pronta\".")
            lines.append("  2. O fader da camada está acima de zero e o botão M (mute) está desligado?")
            lines.append("  3. Há outra camada com S (solo) ligado? O solo silencia as demais.")
            lines.append("  4. O volume master está acima de zero?")
            lines.append("  5. Você OUVIU as notas tocando durante o teste? Se ouviu e a captura veio vazia, o defeito é da captura (me avise).")
            return lines.joined(separator: "\n")
        }
        lines.append("Nível do Neutro (dB): " + neutral.map { String(format: "%5.1f", $0) }.joined(separator: " "))
        lines.append("")

        var deltas: [String: [Double]] = [:]
        for result in results {
            guard let bands = result.bandsDB else {
                lines.append(pad(result.testCase.label, 14) + " sem sinal")
                continue
            }
            let delta = zip(bands, neutral).map { $0 - $1 }
            deltas[result.testCase.label] = delta
            let text = delta.map { String(format: "%+6.1f", $0) }.joined(separator: " ")
            lines.append(pad(result.testCase.label, 14) + " " + text)
        }
        lines.append("")
        lines.append("VEREDITO POR CONTROLE")

        // Média da variação nas bandas indicadas, ignorando bandas sem energia própria no neutro
        func average(_ label: String, _ bands: [Int]) -> Double? {
            guard let delta = deltas[label] else { return nil }
            let valid = bands.filter { neutral[$0] > 10 }
            guard !valid.isEmpty else { return nil }
            return valid.map { delta[$0] }.reduce(0, +) / Double(valid.count)
        }

        var failures = 0
        var inconclusive = 0
        func verdict(_ title: String, _ value: Double?, _ expectation: String, _ passes: (Double) -> Bool) {
            guard let value = value else {
                inconclusive += 1
                lines.append("  \(title): inconclusivo (a nota de teste tem pouca energia nessas frequências)")
                return
            }
            let ok = passes(value)
            if !ok { failures += 1 }
            lines.append(String(format: "  %@: %+.1f dB (esperado %@) → %@", title, value, expectation, ok ? "OK" : "NÃO FUNCIONOU"))
        }

        verdict("Low −12 dB  (bandas até 125 Hz)", average("Low -12 dB", [0, 1]), "≤ −6") { $0 <= -6 }
        verdict("Low +12 dB  (bandas até 125 Hz)", average("Low +12 dB", [0, 1]), "≥ +6") { $0 >= 6 }
        verdict("Mid −12 dB  (500 Hz – 2 kHz)", average("Mid -12 dB", [4, 5]), "≤ −6") { $0 <= -6 }
        verdict("Mid +12 dB  (500 Hz – 2 kHz)", average("Mid +12 dB", [4, 5]), "≥ +6") { $0 >= 6 }
        verdict("High −12 dB (8k – 16k Hz)", average("High -12 dB", [8]), "≤ −6") { $0 <= -6 }
        verdict("High +12 dB (8k – 16k Hz)", average("High +12 dB", [8]), "≥ +6") { $0 >= 6 }
        verdict("Cutoff 200 Hz (acima de 1 kHz)", average("Cutoff 200 Hz", [5, 6, 7, 8]), "≤ −15") { $0 <= -15 }
        verdict("Cutoff 2 kHz (acima de 4 kHz)", average("Cutoff 2 kHz", [7, 8]), "≤ −10") { $0 <= -10 }

        lines.append("")
        lines.append("CONCLUSÃO AUTOMÁTICA")
        let total = 8
        if inconclusive == total {
            lines.append("TESTE INCONCLUSIVO: nenhum controle pôde ser medido. Tente outra camada ou outro som e repita. Envie este relatório completo.")
        } else if failures > 0 {
            lines.append("\(failures) controle(s) NÃO alteraram o áudio como esperado (e \(inconclusive) ficaram inconclusivos). Envie este relatório completo.")
        } else if inconclusive > 0 {
            lines.append("Os controles medidos alteraram o áudio como esperado, mas \(inconclusive) ficaram inconclusivos. Envie este relatório completo.")
        } else {
            lines.append("Os controles testados (Low, Mid, High e Cutoff) alteraram o áudio como esperado.")
        }
        lines.append("Obs.: Release, Sustain, Compressor e Reverb não entram neste teste.")
        return lines.joined(separator: "\n")
    }
}
