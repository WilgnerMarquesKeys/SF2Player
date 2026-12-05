import Foundation

struct PitchTestResult {
    let note: Int
    let velocity: Int
    let expectedHz: Double      // frequência nominal da nota MIDI (A4 = 440 Hz)
    let measuredHz: Double?     // medida na saída de áudio
    let confidence: Double
    let rms: Double
}

typealias PitchTestItem = (note: Int, velocity: Int)

/// Toca uma sequência de notas numa camada, grava a saída do mixer e mede a altura de cada uma.
final class PitchTestRunner {
    private let audio: MultiSamplerEngine
    private let layerIndex: Int
    private let plan: [PitchTestItem]
    private let progress: (String) -> Void
    private let completion: ([PitchTestResult]) -> Void
    private var results: [PitchTestResult] = []
    private var position = 0

    init(audio: MultiSamplerEngine, layerIndex: Int, plan: [PitchTestItem],
         progress: @escaping (String) -> Void,
         completion: @escaping ([PitchTestResult]) -> Void) {
        self.audio = audio
        self.layerIndex = layerIndex
        self.plan = plan
        self.progress = progress
        self.completion = completion
    }

    func start() {
        audio.installCaptureTap()
        next()
    }

    private func next() {
        guard position < plan.count else {
            audio.removeCaptureTap()
            completion(results)
            return
        }
        let item = plan[position]
        progress("Testando \(Theme.noteName(item.note)) velocity \(item.velocity) (\(position + 1) de \(plan.count))…")
        audio.testNoteOn(layer: layerIndex, note: UInt8(item.note), velocity: UInt8(item.velocity))

        // espera o ataque passar e depois grava ~0,75 s da saída
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.audio.beginCapture()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in
                guard let self = self else { return }
                let capture = self.audio.endCapture()
                self.audio.testNoteOff(layer: self.layerIndex, note: UInt8(item.note))
                DispatchQueue.global(qos: .userInitiated).async {
                    let estimate = PitchDetector.estimate(samples: capture.samples, sampleRate: capture.sampleRate)
                    let level = PitchDetector.rms(capture.samples)
                    DispatchQueue.main.async {
                        let expected = 440.0 * pow(2.0, Double(item.note - 69) / 12.0)
                        self.results.append(PitchTestResult(note: item.note,
                                                            velocity: item.velocity,
                                                            expectedHz: expected,
                                                            measuredHz: estimate?.hz,
                                                            confidence: estimate?.confidence ?? 0,
                                                            rms: level))
                        self.position += 1
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.next() }
                    }
                }
            }
        }
    }
}

enum PitchTestReport {

    static func describe(_ r: SF2Region) -> String {
        let rootSource = r.rootFromOverride ? "gerador" : "amostra"
        let fixed = r.fixedKey.map { String($0) } ?? "—"
        let loop = r.loops ? "sim" : "não"
        let range = "\(Theme.noteName(r.keyLow))–\(Theme.noteName(r.keyHigh))"
        let from = r.sampleStart + r.startOffset
        let to = r.sampleEnd + r.endOffset
        return "teclas \(r.keyLow)-\(r.keyHigh) (\(range)) | vel \(r.velLow)-\(r.velHigh) | raiz \(r.rootKey) (\(rootSource)) | afinação/tecla \(r.scaleTuning) | coarse \(r.coarse) | fine \(r.fine + r.pitchCorrection) | keynum fixo \(fixed) | loop \(loop) | \(r.sampleName) @ \(r.sampleRate) Hz | trecho do sample: início \(from) fim \(to) (deslocamento início \(r.startOffset), fim \(r.endOffset))"
    }

    private static func deviation(_ result: PitchTestResult) -> Double? {
        guard let measured = result.measuredHz else { return nil }
        return 12.0 * log2(measured / result.expectedHz)
    }

    static func make(fileName: String, layerNumber: Int, layer: LayerState,
                     inspection: SF2Inspection?, results: [PitchTestResult],
                     notes: [String] = []) -> String {
        var lines: [String] = []
        let shiftFactor = pow(2.0, Double(layer.pitchShift) / 12.0)

        lines.append("RELATÓRIO DE AFINAÇÃO — Céu na Terra")
        lines.append("Arquivo: \(fileName)")
        lines.append("Camada \(layerNumber) · preset [\(layer.bank):\(layer.program)] \(layer.presetName)")
        lines.append(contentsOf: notes)
        lines.append("Altura do áudio da camada: \(layer.pitchShift) st (entra na conta). Transposição de notas: ignorada no teste (nota crua).")

        if let inspection = inspection {
            // Colisão de nomes: o mesmo nome apontando para trechos de áudio diferentes
            var ranges: [String: Set<String>] = [:]
            for region in inspection.regions {
                let from = region.sampleStart + region.startOffset
                let to = region.sampleEnd + region.endOffset
                ranges[region.sampleName, default: []].insert("\(from)-\(to)")
            }
            let colliding = ranges.filter { $0.value.count > 1 }.count
            lines.append("Nomes de sample usados: \(ranges.count) | nomes repetidos para trechos diferentes: \(colliding)")
            lines.append("")
            lines.append("ZONAS DO SOUNDFONT (\(inspection.regions.count) regiões" + (inspection.truncated ? ", lista cortada" : "") + ")")
            for (offset, region) in inspection.regions.prefix(12).enumerated() {
                lines.append(String(format: "  %2d) ", offset + 1) + describe(region))
            }
            if inspection.regions.count > 12 { lines.append("  … mais \(inspection.regions.count - 12) regiões") }
        } else {
            lines.append("")
            lines.append("Não foi possível ler as zonas deste SoundFont (a medição de saída continua válida).")
        }
        lines.append("")
        lines.append("TESTE NOTA A NOTA")

        var predictedByNote: [Int: Double] = [:]
        for result in results {
            let note = result.note
            lines.append("[MIDI] nota \(note) (\(Theme.noteName(note))) velocity \(result.velocity)")

            if let inspection = inspection {
                let matching = inspection.regions.filter {
                    $0.keyLow <= note && note <= $0.keyHigh && $0.velLow <= result.velocity && result.velocity <= $0.velHigh
                }
                if let region = matching.first {
                    let semis = region.semitones(forNote: note)
                    let ratio = pow(2.0, semis / 12.0)
                    let nominal = 440.0 * pow(2.0, Double(region.rootKey - 69) / 12.0)
                    if result.velocity == 100 { predictedByNote[note] = nominal * ratio * shiftFactor }
                    lines.append("[SAMPLE] regiões que cobrem a nota: \(matching.count) | usada: raiz \(region.rootKey), teclas \(region.keyLow)-\(region.keyHigh), vel \(region.velLow)-\(region.velHigh), afinação/tecla \(region.scaleTuning)")
                    lines.append(String(format: "         semitons previstos: %+.2f | fator de reprodução previsto: %.4f", semis, ratio))
                } else {
                    lines.append("[SAMPLE] nenhuma região cobre esta nota/velocity (o SF2 não define som aqui)")
                }
            }

            let expectedText = String(format: "%.2f Hz", result.expectedHz)
            let predictedText = predictedByNote[note].map { String(format: "%.2f Hz", $0) } ?? "—"
            var measuredText = "sem sinal / altura indefinida"
            var deviationText = ""
            if let measured = result.measuredHz, let dev = deviation(result) {
                measuredText = String(format: "%.2f Hz", measured)
                deviationText = String(format: " | desvio vs MIDI: %+.2f st", dev)
            }
            let confidenceText = String(format: "%.2f", result.confidence)
            let levelText = String(format: "%.4f", result.rms)
            lines.append("[SAÍDA] esperado (MIDI): \(expectedText) | previsto pelo SF2: \(predictedText) | medido: \(measuredText)\(deviationText) | confiança \(confidenceText) | volume (rms) \(levelText)")
            lines.append("")
        }

        // Resumo: teclas fora do tom
        let wrong = results.compactMap { r -> String? in
            guard let dev = deviation(r), abs(dev) >= 0.5 else { return nil }
            let octaveError = abs(abs(dev) - 12) < 0.6 || abs(abs(dev) - 24) < 0.6
            return String(format: "%@ v%d (%+.1f st%@)", Theme.noteName(r.note), r.velocity, dev,
                          octaveError ? ", pode ser erro do medidor" : "")
        }
        lines.append("TECLAS FORA DO TOM (desvio ≥ 0,5 st)")
        lines.append(wrong.isEmpty ? "  nenhuma" : "  " + wrong.joined(separator: " · "))
        lines.append("")

        lines.append("CONCLUSÃO AUTOMÁTICA")
        lines.append(contentsOf: conclusion(results: results, predictedByNote: predictedByNote))
        return lines.joined(separator: "\n")
    }

    private static func conclusion(results: [PitchTestResult], predictedByNote: [Int: Double]) -> [String] {
        let measured = results.compactMap { result -> (note: Int, hz: Double, expected: Double)? in
            guard let hz = result.measuredHz else { return nil }
            return (note: result.note, hz: hz, expected: result.expectedHz)
        }
        guard measured.count >= 4 else {
            return ["Poucas medições válidas (\(measured.count) de \(results.count)). O som pode ser um pad sem altura definida, estar muito baixo, a camada estar em mute ou o volume master estar zerado. Aumente o volume e repita."]
        }

        var out: [String] = []

        // A altura muda conforme a velocity?
        var byNote: [Int: [Double]] = [:]
        for result in results {
            if let dev = deviation(result) { byNote[result.note, default: []].append(dev) }
        }
        let velocitySensitive = byNote.filter { entry in
            guard entry.value.count >= 2, let low = entry.value.min(), let high = entry.value.max() else { return false }
            return high - low > 0.5
        }
        if !velocitySensitive.isEmpty {
            let names = velocitySensitive.keys.sorted().map { Theme.noteName($0) }.joined(separator: ", ")
            out.append("ATENÇÃO: nas notas \(names) a altura MUDA conforme a velocity. Isso indica camadas de velocity apontando para samples diferentes/errados.")
        }

        let deviations = measured.map { 12.0 * log2($0.hz / $0.expected) }
        let correct = deviations.filter { abs($0) < 0.5 }.count
        if correct * 10 >= measured.count * 9 {
            out.append("OK: \(correct) de \(measured.count) medições saíram na altura correta (desvio menor que meio semitom).")
            return out
        }
        if correct * 10 >= measured.count * 7 {
            out.append("PARCIAL: \(correct) de \(measured.count) medições corretas; as demais estão listadas em TECLAS FORA DO TOM. Isso é típico de samples sendo trocados só em algumas zonas.")
            return out
        }

        let bins = Set(measured.map { Int((12.0 * log2($0.hz / 440.0)).rounded()) })
        if bins.count <= 2 {
            out.append("FALHA: praticamente todas as notas saíram com a MESMA altura (\(bins.count) valor(es) distinto(s) em \(measured.count) medições).")
            let predicted = measured.compactMap { predictedByNote[$0.note] }
            if predicted.count >= 4, let low = predicted.min(), let high = predicted.max() {
                if high / low < 1.2 {
                    out.append("O próprio SoundFont prevê altura FIXA (afinação/tecla 0 ou keynum fixo). Isso é desenho do arquivo (comum em pads de louvor), não bug do app.")
                } else {
                    out.append("O SoundFont PREVÊ variação de altura entre as notas, mas o áudio não varia. O problema está no player. Envie este relatório completo.")
                }
            }
            return out
        }

        let sorted = deviations.sorted()
        let median = sorted[sorted.count / 2]
        let spread = (sorted.last ?? 0) - (sorted.first ?? 0)
        if spread < 0.8 {
            out.append(String(format: "As alturas acompanham o teclado, mas com um deslocamento CONSTANTE de %+.2f semitons (erro de oitava ou transposição).", median))
        } else {
            out.append("As alturas variam, mas NÃO coincidem com as notas MIDI (desvios entre \(String(format: "%+.1f", sorted.first ?? 0)) e \(String(format: "%+.1f", sorted.last ?? 0)) st). Envie este relatório completo.")
        }
        return out
    }
}
