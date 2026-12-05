import Foundation

struct LayerTestResult {
    let layer: Int
    let name: String
    let delaysMs: [Double?]      // [1ª vez na tecla C4 (a frio), 2ª vez na mesma tecla, 1ª vez em C5]
    let peak: Double
}

struct ChordTestResult {
    let delayMs: Double?
    let peak: Double
    let cpuPercentOfOneCore: Double
}

/// Mede onde o som aparece na saída depois do comando de tocar.
enum OnsetDetector {
    static func measure(samples: [Float], sampleRate: Double,
                        startUptime: Double, playUptime: Double) -> (delayMs: Double?, peak: Double) {
        guard !samples.isEmpty, sampleRate > 0 else { return (delayMs: nil, peak: 0) }
        let playIndex = max(0, min(samples.count - 1, Int((playUptime - startUptime) * sampleRate)))
        let marginIndex = max(0, playIndex - Int(0.02 * sampleRate))

        var baseline: Float = 0
        for i in 0..<marginIndex { baseline = max(baseline, abs(samples[i])) }
        let threshold = max(0.003, baseline * 4)

        var peak: Float = 0
        var first: Int? = nil
        var i = playIndex
        while i < samples.count {
            let value = abs(samples[i])
            if value > peak { peak = value }
            if first == nil && value > threshold { first = i }
            i += 1
        }
        guard let onset = first else { return (delayMs: nil, peak: Double(peak)) }
        let delay = Double(onset - playIndex) / sampleRate * 1000
        return (delayMs: max(0, delay), peak: Double(peak))
    }
}

/// Toca cada camada sozinha (a frio, de novo e em outra tecla) e depois todas juntas, medindo o atraso.
final class LayerTestRunner {
    private let audio: MultiSamplerEngine
    private let layers: [(index: Int, name: String)]
    private let progress: (String) -> Void
    private let completion: ([LayerTestResult], ChordTestResult) -> Void

    private var steps: [(position: Int, note: Int)] = []
    private var stepIndex = 0
    private var delays: [[Double?]] = []
    private var peaks: [Double] = []

    init(audio: MultiSamplerEngine, layers: [(index: Int, name: String)],
         progress: @escaping (String) -> Void,
         completion: @escaping ([LayerTestResult], ChordTestResult) -> Void) {
        self.audio = audio
        self.layers = layers
        self.progress = progress
        self.completion = completion
        self.delays = Array(repeating: [], count: layers.count)
        self.peaks = Array(repeating: 0, count: layers.count)
    }

    func start() {
        audio.installCaptureTap()
        for position in 0..<layers.count {
            for note in [60, 60, 72] { steps.append((position: position, note: note)) }
        }
        next()
    }

    private func next() {
        guard stepIndex < steps.count else {
            runChord()
            return
        }
        let step = steps[stepIndex]
        let layer = layers[step.position]
        progress("Testando camada \(layer.index + 1) — \(layer.name) (\(stepIndex + 1) de \(steps.count))…")
        audio.beginCapture()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self = self else { return }
            let playTime = ProcessInfo.processInfo.systemUptime
            self.audio.testNoteOn(layer: layer.index, note: UInt8(step.note), velocity: 100)

            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self = self else { return }
                let capture = self.audio.endCapture()
                self.audio.testNoteOff(layer: layer.index, note: UInt8(step.note))
                DispatchQueue.global(qos: .userInitiated).async {
                    let onset = OnsetDetector.measure(samples: capture.samples,
                                                      sampleRate: capture.sampleRate,
                                                      startUptime: capture.startUptime,
                                                      playUptime: playTime)
                    DispatchQueue.main.async {
                        self.delays[step.position].append(onset.delayMs)
                        self.peaks[step.position] = max(self.peaks[step.position], onset.peak)
                        self.stepIndex += 1
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.next() }
                    }
                }
            }
        }
    }

    private func runChord() {
        progress("Testando todas as camadas juntas (acorde)…")
        audio.beginCapture()
        let chord: [UInt8] = [60, 64, 67]

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self = self else { return }
            let playTime = ProcessInfo.processInfo.systemUptime
            let cpuBefore = PerformanceMonitor.cpuSeconds()
            for note in chord { self.audio.noteOn(channel: 0, note: note, velocity: 100) }

            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self = self else { return }
                let cpuAfter = PerformanceMonitor.cpuSeconds()
                let capture = self.audio.endCapture()
                for note in chord { self.audio.noteOff(channel: 0, note: note) }
                DispatchQueue.global(qos: .userInitiated).async {
                    let onset = OnsetDetector.measure(samples: capture.samples,
                                                      sampleRate: capture.sampleRate,
                                                      startUptime: capture.startUptime,
                                                      playUptime: playTime)
                    DispatchQueue.main.async {
                        self.audio.removeCaptureTap()
                        var results: [LayerTestResult] = []
                        for (position, layer) in self.layers.enumerated() {
                            results.append(LayerTestResult(layer: layer.index, name: layer.name,
                                                           delaysMs: self.delays[position], peak: self.peaks[position]))
                        }
                        let chordResult = ChordTestResult(delayMs: onset.delayMs, peak: onset.peak,
                                                          cpuPercentOfOneCore: max(0, (cpuAfter - cpuBefore) / 1.5 * 100))
                        self.completion(results, chordResult)
                    }
                }
            }
        }
    }
}

enum LayerTestReport {

    private static func text(_ value: Double?) -> String {
        guard let value = value else { return "SEM SOM" }
        return String(format: "%.0f ms", value)
    }

    static func make(results: [LayerTestResult], chord: ChordTestResult, states: [LayerState]) -> String {
        var lines: [String] = []
        lines.append("RELATÓRIO DAS CAMADAS — Céu na Terra")
        lines.append("Camadas com som: \(results.count)")
        lines.append("Cada camada toca sozinha: 1ª vez em C4 (a frio), 2ª vez na mesma tecla (a quente) e 1ª vez em C5.")
        lines.append("Atraso = tempo entre o comando de tocar e o som aparecer na saída (precisão de ~30 ms).")
        lines.append("")

        let resident = Double(PerformanceMonitor.residentBytes()) / 1_073_741_824
        let physical = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        let cores = ProcessInfo.processInfo.activeProcessorCount
        lines.append(String(format: "Memória do app: %.1f GB de %.0f GB | núcleos: %d", resident, physical, cores))
        lines.append("")
        lines.append("CADA CAMADA SOZINHA")

        var silent: [Int] = []
        var coldOnly: [Int] = []
        var alwaysSlow: [Int] = []
        for result in results {
            let d = result.delaysMs
            let cold = d.count > 0 ? d[0] : nil
            let warm = d.count > 1 ? d[1] : nil
            let other = d.count > 2 ? d[2] : nil
            var notes = ""
            if result.layer < states.count {
                let state = states[result.layer]
                if state.muted { notes += " [MUDA]" }
                if state.volume < 0.05 { notes += " [FADER EM ZERO]" }
            }
            lines.append(String(format: "Camada %d · %@: a frio %@ | a quente %@ | outra tecla %@ | pico %.3f%@",
                                result.layer + 1, result.name, text(cold), text(warm), text(other), result.peak, notes))

            let all = [cold, warm, other]
            if all.allSatisfy({ $0 == nil }) {
                silent.append(result.layer + 1)
            } else if let warmValue = warm, warmValue > 150 {
                alwaysSlow.append(result.layer + 1)
            } else if let coldValue = cold, coldValue > 150 {
                coldOnly.append(result.layer + 1)
            } else if let otherValue = other, otherValue > 150 {
                coldOnly.append(result.layer + 1)
            }
        }

        lines.append("")
        lines.append("TODAS AS CAMADAS JUNTAS (acorde C-E-G)")
        lines.append(String(format: "Atraso até o som: %@ | pico %.3f | CPU durante o acorde: %.0f%% de um núcleo (%d núcleos)",
                            text(chord.delayMs), chord.peak, chord.cpuPercentOfOneCore, cores))

        lines.append("")
        lines.append("CONCLUSÃO AUTOMÁTICA")
        var concluded = false
        if !silent.isEmpty {
            concluded = true
            lines.append("SEM SOM em 1,5 s: camadas \(silent.map(String.init).joined(separator: ", ")). Confira se não estão mudas, com fader em zero ou com SoundFont que falhou ao carregar.")
        }
        if !coldOnly.isEmpty {
            concluded = true
            lines.append("ATRASO SÓ NA PRIMEIRA VEZ (acima de 150 ms): camadas \(coldOnly.map(String.init).joined(separator: ", ")). Depois de tocada a tecla uma vez, o som sai rápido. Isso aponta para leitura do SoundFont no disco/memória (arquivo grande ou pouca RAM), não para CPU.")
        }
        if !alwaysSlow.isEmpty {
            concluded = true
            lines.append("ATRASO MESMO REPETINDO A TECLA: camadas \(alwaysSlow.map(String.init).joined(separator: ", ")). Aponta para CPU/processamento ou para o próprio som.")
        }
        if chord.cpuPercentOfOneCore > 85 {
            concluded = true
            lines.append("CPU no limite durante o acorde (\(String(format: "%.0f", chord.cpuPercentOfOneCore))% de um núcleo). Com todas as camadas tocando, o Mac não dá conta: reduza camadas ou use SoundFonts mais leves.")
        }
        if resident > physical * 0.7 {
            concluded = true
            lines.append("MEMÓRIA quase cheia (\(String(format: "%.1f", resident)) de \(String(format: "%.0f", physical)) GB). O Mac começa a usar o disco como memória e o som atrasa.")
        }
        if !concluded {
            lines.append("Nenhum atraso relevante foi medido nas camadas, sozinhas ou juntas. Se ainda notar atraso ao tocar, me diga em quais teclas e camadas.")
        }
        return lines.joined(separator: "\n")
    }
}
