import Foundation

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

    init() {}

    enum CodingKeys: String, CodingKey {
        case sf2Path, bank, program, presetName, volume, pan, muted, soloed
        case lowNote, highNote, channel, transpose, pitchShift, reverbType, title
        case cutoff, release, compressor, reverb, sustain, eqLow, eqMid, eqHigh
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
