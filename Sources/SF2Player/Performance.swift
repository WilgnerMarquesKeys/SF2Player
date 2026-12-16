import Foundation

/// Uma banda do EQ paramétrico de 8 bandas do editor de timbre.
struct EQBandState: Codable, Equatable {
    var enabled: Bool = true
    var type: Int = 0            // 0 sino · 1 prateleira grave · 2 prateleira aguda · 3 passa-altas · 4 notch
    var frequency: Double = 1000 // Hz
    var gain: Double = 0         // dB (−12...+12)
    var q: Double = 1.0

    static let defaultFrequencies: [Double] = [60, 120, 250, 500, 1000, 2000, 4000, 20000]

    static func defaults() -> [EQBandState] {
        return defaultFrequencies.map { EQBandState(enabled: true, type: 0, frequency: $0, gain: 0, q: 1.0) }
    }
}

/// Parâmetros extras de uma camada (editor de timbre). Tudo opcional: arquivos salvos antes continuam abrindo.
struct LayerExtra: Codable {
    var eqBands: [EQBandState]? = nil
    var macroParam: Int? = nil           // qual parâmetro o knob da tela principal controla
    var values: [String: Double]? = nil  // envelope, compressor e efeitos (valores de 0 a 1; "on" = 0/1)

    static let defaults: [String: Double] = [
        "attack": 0, "decay": 0.43,
        "comp.on": 0, "comp.threshold": 0.5, "comp.headroom": 0.3, "comp.attack": 0.1, "comp.release": 0.1, "comp.gain": 0.5,
        "delay.on": 0, "delay.time": 0.3, "delay.feedback": 0.35, "delay.mix": 0.3,
        "drive.on": 0, "drive.amount": 0.4, "drive.mix": 0.5,
        "trem.on": 0, "trem.rate": 0.3, "trem.depth": 0.5,
        "pan.on": 0, "pan.rate": 0.2, "pan.depth": 0.5
    ]
}

/// Estado de uma camada (um "canal" do mixer).
struct LayerState: Codable {
    var sf2Path: String? = nil
    var bank: Int = 0
    var program: Int = 0
    var presetName: String = ""
    var volume: Double = 0.8      // 0...1
    var pan: Double = 0           // -1...1
    var muted: Bool = false
    var soloed: Bool = false
    var lowNote: Int = 0
    var highNote: Int = 127
    var channel: Int = 0          // 0 = Omni, 1...16
    var transpose: Int = 0        // semitons (muda a nota enviada ao som)
    var pitchShift: Int = 0       // semitons (muda a altura do áudio: -24...+24)
    var reverbType: Int? = nil    // 0...6 (padrão: 4 = Hall grande)
    var title: String? = nil      // ex.: "GRAVE", "AGUDO"

    // Knobs do som (0...1)
    var cutoff: Double = 1.0
    var release: Double = 0.0
    var compressor: Double = 0.0
    var reverb: Double = 0.0
    var sustain: Double = 1.0
    var eqLow: Double = 0.5
    var eqMid: Double = 0.5
    var eqHigh: Double = 0.5
    var extra = LayerExtra()

    init() {}

    enum CodingKeys: String, CodingKey {
        case sf2Path, bank, program, presetName, volume, pan, muted, soloed
        case lowNote, highNote, channel, transpose, pitchShift, reverbType, title
        case cutoff, release, compressor, reverb, sustain, eqLow, eqMid, eqHigh, extra
    }

    // Leitura tolerante: sessões salvas por versões antigas continuam funcionando.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sf2Path = try c.decodeIfPresent(String.self, forKey: .sf2Path)
        bank = try c.decodeIfPresent(Int.self, forKey: .bank) ?? 0
        program = try c.decodeIfPresent(Int.self, forKey: .program) ?? 0
        presetName = try c.decodeIfPresent(String.self, forKey: .presetName) ?? ""
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 0.8
        pan = try c.decodeIfPresent(Double.self, forKey: .pan) ?? 0
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        soloed = try c.decodeIfPresent(Bool.self, forKey: .soloed) ?? false
        lowNote = try c.decodeIfPresent(Int.self, forKey: .lowNote) ?? 0
        highNote = try c.decodeIfPresent(Int.self, forKey: .highNote) ?? 127
        channel = try c.decodeIfPresent(Int.self, forKey: .channel) ?? 0
        transpose = try c.decodeIfPresent(Int.self, forKey: .transpose) ?? 0
        pitchShift = try c.decodeIfPresent(Int.self, forKey: .pitchShift) ?? 0
        reverbType = try c.decodeIfPresent(Int.self, forKey: .reverbType)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        cutoff = try c.decodeIfPresent(Double.self, forKey: .cutoff) ?? 1.0
        release = try c.decodeIfPresent(Double.self, forKey: .release) ?? 0.0
        compressor = try c.decodeIfPresent(Double.self, forKey: .compressor) ?? 0.0
        reverb = try c.decodeIfPresent(Double.self, forKey: .reverb) ?? 0.0
        sustain = try c.decodeIfPresent(Double.self, forKey: .sustain) ?? 1.0
        eqLow = try c.decodeIfPresent(Double.self, forKey: .eqLow) ?? 0.5
        eqMid = try c.decodeIfPresent(Double.self, forKey: .eqMid) ?? 0.5
        eqHigh = try c.decodeIfPresent(Double.self, forKey: .eqHigh) ?? 0.5
        extra = try c.decodeIfPresent(LayerExtra.self, forKey: .extra) ?? LayerExtra()
    }

    func value(_ param: SoundParam) -> Double {
        switch param {
        case .cutoff: return cutoff
        case .release: return release
        case .compressor: return compressor
        case .reverb: return reverb
        case .sustain: return sustain
        case .low: return eqLow
        case .mid: return eqMid
        case .high: return eqHigh
        }
    }

    mutating func set(_ param: SoundParam, _ newValue: Double) {
        let v = min(1, max(0, newValue))
        switch param {
        case .cutoff: cutoff = v
        case .release: release = v
        case .compressor: compressor = v
        case .reverb: reverb = v
        case .sustain: sustain = v
        case .low: eqLow = v
        case .mid: eqMid = v
        case .high: eqHigh = v
        }
    }
}

/// Uma "performance" completa: todas as camadas + master.
struct PerformanceState: Codable {
    var layers: [LayerState]
    var masterVolume: Double = 0.8
    var masterGainDB: Double = 0   // 0...9 dB
    var globalTranspose: Int? = nil   // semitons (tela principal)
    var globalOctave: Int? = nil      // oitavas (tela principal)

    static func empty(layerCount: Int) -> PerformanceState {
        return PerformanceState(layers: Array(repeating: LayerState(), count: layerCount))
    }
}

/// Guarda performances (memórias 1–4 e a última sessão) no UserDefaults.
enum PerformanceStore {
    static func save(_ state: PerformanceState, key: String) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func load(key: String) -> PerformanceState? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(PerformanceState.self, from: data)
    }
}

// MARK: - Acesso prático aos extras da camada

extension LayerState {
    var eqBandList: [EQBandState] {
        get {
            let list = extra.eqBands ?? []
            return list.count == 8 ? list : EQBandState.defaults()
        }
        set { extra.eqBands = newValue }
    }

    /// Valor (0 a 1) de um parâmetro do envelope/compressor/efeitos.
    func fx(_ key: String) -> Double {
        return extra.values?[key] ?? (LayerExtra.defaults[key] ?? 0)
    }

    mutating func setFX(_ key: String, _ value: Double) {
        var dictionary = extra.values ?? [:]
        dictionary[key] = value
        extra.values = dictionary
    }

    /// Parâmetro que o knob da tela principal controla (padrão: o da posição da camada).
    func macroParam(forLayer index: Int) -> SoundParam {
        return SoundParam(rawValue: extra.macroParam ?? index) ?? .cutoff
    }
}
