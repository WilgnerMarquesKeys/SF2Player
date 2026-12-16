import AVFoundation
import AudioToolbox
import CoreAudio

enum AudioEngineError: LocalizedError {
    case presetNotLoaded

    var errorDescription: String? {
        switch self {
        case .presetNotLoaded:
            return "O motor de áudio não conseguiu carregar este timbre do SoundFont."
        }
    }
}

enum EnvelopePhase {
    case idle
    case held
    case releasing
}

/// Uma camada: sampler → altura → EQ/filtro → compressor → reverb → mixer (volume/pan).
final class SamplerLayer {
    let sampler = AVAudioUnitSampler()
    let timePitch = AVAudioUnitTimePitch()
    let eq = AVAudioUnitEQ(numberOfBands: 4)           // "tom" (Low/Mid/High da tela principal + Cutoff)
    let eq8 = AVAudioUnitEQ(numberOfBands: 8)          // EQ paramétrico do editor de timbre
    let drive = AVAudioUnitDistortion()
    let delay = AVAudioUnitDelay()
    let compressor: AVAudioUnitEffect
    let reverb = AVAudioUnitReverb()
    let mixer = AVAudioMixerNode()

    // Roteamento e notas (protegidos por routeLock do motor)
    var low: UInt8 = 0
    var high: UInt8 = 127
    var channel: Int = 0          // 0 = Omni
    var transpose: Int = 0
    var hasSound = false
    var held = Set<UInt8>()       // teclas seguradas (notas já transpostas)
    var pending = Set<UInt8>()    // soltas, mas ainda soando durante o release
    var sustained = Set<UInt8>()  // soltas com o pedal de sustain pisado

    // Envelope da camada (protegido por routeLock)
    var releaseSeconds: Float = 0
    var sustainLevel: Float = 1
    var envGain: Float = 1
    var phase: EnvelopePhase = .idle
    var phaseStart: TimeInterval = 0
    var gainAtPhaseStart: Float = 1

    // Mixagem (somente thread principal)
    var volume: Float = 0.8
    var muted = false
    var soloed = false
    var lastAppliedMix: Float = -1

    // Cadeia de efeitos dinâmica: só entra no caminho do áudio o que está em uso (menos CPU)
    var needsPitch = false
    var needsEQ = false
    var needsComp = false
    var needsReverb = false
    var chainMask = -1
    var needsEQ8 = false
    var reverbTypeIndex = -1
    var needsDrive = false
    var needsDelay = false

    // Editor de timbre
    var eqBands: [EQBandState] = EQBandState.defaults()
    var attackSeconds: Float = 0          // protegido por routeLock
    var decaySeconds: Float = 1.5         // protegido por routeLock
    var basePan: Float = 0
    var tremOn = false
    var tremRate: Float = 4
    var tremDepth: Float = 0.5
    var panOn = false
    var panRate: Float = 2
    var panDepth: Float = 0.5
    var tremGain: Float = 1
    var lastAppliedPan: Float = 2
    var meterPeak: Float = 0
    var compMacro: Float = 0
    var compEditorOn = false
    var compThreshold: Float = -20
    var compHeadroom: Float = 8
    var compAttack: Float = 0.02
    var compRelease: Float = 0.15
    var compGain: Float = 0

    init() {
        var description = AudioComponentDescription()
        description.componentType = kAudioUnitType_Effect
        description.componentSubType = kAudioUnitSubType_DynamicsProcessor
        description.componentManufacturer = kAudioUnitManufacturer_Apple
        description.componentFlags = 0
        description.componentFlagsMask = 0
        compressor = AVAudioUnitEffect(audioComponentDescription: description)
    }

    func accepts(channel incoming: Int, note: UInt8) -> Bool {
        guard hasSound, note >= low, note <= high else { return false }
        return incoming == 0 || channel == 0 || channel == incoming
    }
}

/// Motor de áudio com várias camadas independentes (estilo mixer multitimbral).
final class MultiSamplerEngine {

    private let engine = AVAudioEngine()
    private var layers: [SamplerLayer] = []
    private let routeLock = NSLock()
    private let engineLock = NSLock()
    private var configObserver: NSObjectProtocol?
    private var envelopeTimer: Timer?
    private var bufferConfigured = false
    private(set) var outputDeviceID: AudioDeviceID?
    private var bufferFrames: UInt32 = 256
    private var sustainDown = false
    private var globalTranspose = 0
    private var captureStartUptime: Double = 0

    // Diagnóstico: captura do áudio de saída (usado só no teste de afinação)
    private let captureLock = NSLock()
    private var captureBuffer: [Float] = []
    private var capturing = false
    private var captureSampleRate: Double = 44100
    private var tapInstalled = false

    init(layerCount: Int) {
        for _ in 0..<layerCount {
            let layer = SamplerLayer()
            engine.attach(layer.sampler)
            engine.attach(layer.timePitch)
            engine.attach(layer.eq)
            engine.attach(layer.eq8)
            engine.attach(layer.drive)
            engine.attach(layer.delay)
            engine.attach(layer.compressor)
            engine.attach(layer.reverb)
            engine.attach(layer.mixer)
            // Começa "enxuto": sampler → mixer. Pitch, EQ, compressor e reverb só entram quando usados.
            engine.connect(layer.sampler, to: layer.mixer, fromBus: 0, toBus: 0, format: nil)
            engine.connect(layer.mixer, to: engine.mainMixerNode, format: nil)
            layer.chainMask = 0

            layer.reverb.loadFactoryPreset(.largeHall)
            layer.reverb.wetDryMix = 0
            layer.reverb.bypass = true
            layer.timePitch.bypass = true
            layer.compressor.bypass = true
            MultiSamplerEngine.configureEQBands(layer)
            layer.eq.bypass = true
            MultiSamplerEngine.configureEQ8Bands(layer)
            layer.eq8.bypass = true
            layer.drive.loadFactoryPreset(.multiDistortedCubed)
            layer.drive.wetDryMix = 0
            layer.drive.bypass = true
            layer.delay.wetDryMix = 0
            layer.delay.bypass = true
            MultiSamplerEngine.installMeter(layer)
            layer.mixer.outputVolume = layer.volume
            layers.append(layer)
        }
        engine.mainMixerNode.outputVolume = 0.8

        // Reinicia o motor se o dispositivo de saída mudar (ex.: plugar fones).
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            try? self?.start()
        }

        // Relógio do envelope (Release/Sustain) a 50 Hz.
        let timer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [weak self] _ in
            self?.tickEnvelopes()
        }
        RunLoop.main.add(timer, forMode: .common)
        envelopeTimer = timer
    }

    deinit {
        envelopeTimer?.invalidate()
        if let observer = configObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private static func configureEQ8Bands(_ layer: SamplerLayer) {
        let bands = layer.eq8.bands
        for (index, state) in layer.eqBands.enumerated() where index < bands.count {
            bands[index].filterType = .parametric
            bands[index].frequency = Float(state.frequency)
            bands[index].bandwidth = 1.0
            bands[index].gain = 0
            bands[index].bypass = true
        }
    }

    /// Medidor de nível da camada (pico do último bloco de áudio).
    private static func installMeter(_ layer: SamplerLayer) {
        layer.mixer.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak layer] buffer, _ in
            guard let layer = layer, let data = buffer.floatChannelData else { return }
            let frames = Int(buffer.frameLength)
            let channel = data[0]
            var peak: Float = 0
            for i in 0..<frames {
                let value = abs(channel[i])
                if value > peak { peak = value }
            }
            layer.meterPeak = peak
        }
    }

    private static func configureEQBands(_ layer: SamplerLayer) {
        let bands = layer.eq.bands
        bands[0].filterType = .lowShelf
        bands[0].frequency = 120
        bands[0].gain = 0
        bands[0].bypass = false

        bands[1].filterType = .parametric
        bands[1].frequency = 1000
        bands[1].bandwidth = 1.5
        bands[1].gain = 0
        bands[1].bypass = false

        bands[2].filterType = .highShelf
        bands[2].frequency = 6500
        bands[2].gain = 0
        bands[2].bypass = false

        bands[3].filterType = .lowPass       // Cutoff
        bands[3].frequency = 20000
        bands[3].bypass = true
    }

    // MARK: - Ciclo de vida

    func start() throws {
        engineLock.lock()
        defer { engineLock.unlock() }

        if !bufferConfigured {
            bufferConfigured = true
            let deviceID = outputDeviceID ?? AudioDevices.defaultOutputID()
            _ = AudioDevices.setBufferFrames(deviceID, bufferFrames)
        }
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }

    func stop() {
        envelopeTimer?.invalidate()
        envelopeTimer = nil
        panic()
        engine.stop()
    }

    /// Pede ao dispositivo de saída padrão um buffer pequeno (≈ 5,8 ms a 44,1 kHz).
    private static func requestLowLatencyBuffer(frames: UInt32) {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var defaultDeviceAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMaster)

        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),
                                                &defaultDeviceAddress, 0, nil, &size, &deviceID)
        guard status == noErr, deviceID != 0 else { return }

        var bufferFrames = frames
        var bufferAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyBufferFrameSize,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMaster)
        _ = AudioObjectSetPropertyData(deviceID, &bufferAddress, 0, nil,
                                       UInt32(MemoryLayout<UInt32>.size), &bufferFrames)
    }

    // MARK: - Placa de áudio, taxa, bits e buffer

    struct ApplyResult {
        let ok: Bool
        let message: String
    }

    /// Aplica a placa de áudio, a taxa de amostragem, a profundidade de bits e o tamanho do buffer.
    /// Para o motor, ajusta a placa e reinicia. `message` vazia = tudo certo.
    func applyOutputSettings(_ settings: AudioSettings) -> ApplyResult {
        panic()
        engineLock.lock()
        if engine.isRunning { engine.stop() }

        var notes: [String] = []
        var ok = true

        var deviceID = AudioDevices.defaultOutputID()
        if let uid = settings.deviceUID {
            if let found = AudioDevices.deviceID(forUID: uid) {
                deviceID = found
            } else {
                notes.append("A placa escolhida não está conectada; usando a padrão do sistema.")
            }
        }

        if let audioUnit = engine.outputNode.audioUnit {
            var id = deviceID
            let status = AudioUnitSetProperty(audioUnit,
                                              AudioUnitPropertyID(kAudioOutputUnitProperty_CurrentDevice),
                                              AudioUnitScope(kAudioUnitScope_Global),
                                              0,
                                              &id,
                                              UInt32(MemoryLayout<AudioDeviceID>.size))
            if status != noErr {
                ok = false
                notes.append("Não foi possível selecionar a placa (erro \(status)).")
            }
        }
        if let rate = settings.sampleRate, !AudioDevices.setNominalRate(deviceID, rate) {
            notes.append("A placa não aceitou \(Int(rate)) Hz.")
        }
        if let bits = settings.bitDepth,
           !AudioDevices.setBitDepth(deviceID, bits: bits, rate: AudioDevices.nominalRate(deviceID)) {
            notes.append("A placa não aceitou \(bits) bits.")
        }
        bufferFrames = UInt32(max(16, settings.bufferFrames))
        if !AudioDevices.setBufferFrames(deviceID, bufferFrames) {
            notes.append("A placa não aceitou o buffer de \(settings.bufferFrames) frames.")
        }
        outputDeviceID = deviceID
        bufferConfigured = true
        engineLock.unlock()

        do {
            try start()
        } catch {
            ok = false
            notes.append("Falha ao reiniciar o áudio: \(error.localizedDescription)")
        }
        return ApplyResult(ok: ok, message: notes.joined(separator: " "))
    }

    // MARK: - SoundFont por camada

    func loadInstrument(layer index: Int, url: URL, bank: Int, program: Int) throws {
        guard layers.indices.contains(index) else { return }
        engineLock.lock()
        defer { engineLock.unlock() }

        let sampler = layers[index].sampler
        let programNumber = UInt8(clamping: program)
        var attempts: [(msb: UInt8, lsb: UInt8)] = []
        if bank >= 128 {
            attempts = [(0x78, 0)]
        } else {
            let lsb = UInt8(clamping: bank)
            attempts = [(0x79, lsb), (0x00, lsb)]
        }

        var lastError: Error?
        var loaded = false
        for attempt in attempts {
            do {
                try sampler.loadSoundBankInstrument(at: url,
                                                    program: programNumber,
                                                    bankMSB: attempt.msb,
                                                    bankLSB: attempt.lsb)
                loaded = true
                break
            } catch {
                lastError = error
            }
        }
        if !loaded {
            throw lastError ?? AudioEngineError.presetNotLoaded
        }

        routeLock.lock()
        layers[index].hasSound = true
        routeLock.unlock()
    }

    func clearSound(layer index: Int) {
        guard layers.indices.contains(index) else { return }
        routeLock.lock()
        let layer = layers[index]
        layer.hasSound = false
        let notes = Array(layer.held.union(layer.pending).union(layer.sustained))
        layer.held.removeAll()
        layer.pending.removeAll()
        layer.sustained.removeAll()
        layer.phase = .idle
        layer.envGain = 1
        routeLock.unlock()
        for note in notes { layer.sampler.stopNote(note, onChannel: 0) }
    }

    // MARK: - Parâmetros (chamar da thread principal)

    func configure(layer index: Int, low: Int, high: Int, channel: Int, transpose: Int) {
        guard layers.indices.contains(index) else { return }
        routeLock.lock()
        let layer = layers[index]
        layer.low = UInt8(clamping: low)
        layer.high = UInt8(clamping: high)
        layer.channel = max(0, min(16, channel))
        layer.transpose = transpose
        routeLock.unlock()
    }

    func setVolume(_ value: Float, layer index: Int) {
        guard layers.indices.contains(index) else { return }
        layers[index].volume = max(0, min(1, value))
        applyMixLevels()
    }

    func setPan(_ value: Float, layer index: Int) {
        guard layers.indices.contains(index) else { return }
        let layer = layers[index]
        layer.basePan = max(-1, min(1, value))
        if !layer.panOn {
            layer.mixer.pan = layer.basePan
            layer.lastAppliedPan = layer.basePan
        }
    }

    func setMute(_ muted: Bool, layer index: Int) {
        guard layers.indices.contains(index) else { return }
        layers[index].muted = muted
        applyMixLevels()
    }

    func setSolo(_ soloed: Bool, layer index: Int) {
        guard layers.indices.contains(index) else { return }
        layers[index].soloed = soloed
        applyMixLevels()
    }

    func setReverb(_ amount: Float, layer index: Int) {
        guard layers.indices.contains(index) else { return }
        let clamped = max(0, min(1, amount))
        layers[index].reverb.wetDryMix = clamped * 100
        layers[index].reverb.bypass = clamped < 0.001
        layers[index].needsReverb = clamped >= 0.001
        updateChain(layers[index])
    }

    private static let reverbPresets: [AVAudioUnitReverbPreset] = [
        .smallRoom, .mediumRoom, .largeRoom, .mediumHall, .largeHall, .plate, .cathedral
    ]

    /// Tipo de reverb da camada (0 = sala pequena ... 4 = hall grande ... 6 = catedral).
    func setReverbType(_ type: Int, layer index: Int) {
        guard layers.indices.contains(index) else { return }
        let presets = MultiSamplerEngine.reverbPresets
        let safe = max(0, min(presets.count - 1, type))
        if layers[index].reverbTypeIndex == safe { return }
        layers[index].reverbTypeIndex = safe
        let reverb = layers[index].reverb
        let mix = reverb.wetDryMix
        reverb.loadFactoryPreset(presets[safe])
        reverb.wetDryMix = mix
    }

    /// EQ de 3 bandas (Low/Mid/High, ±12 dB) + filtro passa-baixa (Cutoff 200 Hz – 20 kHz).
    /// Todos os valores vão de 0 a 1 (0,5 = 0 dB nas bandas; 1 = Cutoff aberto).
    func setEQ(low: Float, mid: Float, high: Float, cutoff: Float, layer index: Int) {
        guard layers.indices.contains(index) else { return }
        let layer = layers[index]
        let bands = layer.eq.bands

        let lowDB = (max(0, min(1, low)) - 0.5) * 24
        let midDB = (max(0, min(1, mid)) - 0.5) * 24
        let highDB = (max(0, min(1, high)) - 0.5) * 24
        let c = max(0, min(1, cutoff))

        bands[0].gain = lowDB
        bands[1].gain = midDB
        bands[2].gain = highDB
        bands[3].frequency = Float(200.0 * pow(100.0, Double(c)))
        bands[3].bypass = c >= 0.995

        let neutral = abs(lowDB) < 0.1 && abs(midDB) < 0.1 && abs(highDB) < 0.1 && c >= 0.995
        layer.eq.bypass = neutral
        layer.needsEQ = !neutral
        updateChain(layer)
    }

    private func setDynamics<T: BinaryInteger>(_ unit: AVAudioUnit, _ parameter: T, _ value: Float) {
        _ = AudioUnitSetParameter(unit.audioUnit,
                                  AudioUnitParameterID(parameter),
                                  AudioUnitScope(kAudioUnitScope_Global),
                                  0,
                                  AudioUnitParameterValue(value),
                                  0)
    }

    /// Compressor (processador de dinâmica da Apple). 0 = desligado.
    func setCompressor(_ amount: Float, layer index: Int) {
        guard layers.indices.contains(index) else { return }
        let layer = layers[index]
        layer.compMacro = max(0, min(1, amount))
        applyCompressor(layer)
    }

    /// Compressor do editor de timbre (valores já em unidades reais).
    func setCompressorEditor(on: Bool, threshold: Float, headroom: Float, attack: Float,
                             release: Float, gain: Float, layer index: Int) {
        guard layers.indices.contains(index) else { return }
        let layer = layers[index]
        layer.compEditorOn = on
        layer.compThreshold = threshold
        layer.compHeadroom = headroom
        layer.compAttack = attack
        layer.compRelease = release
        layer.compGain = gain
        applyCompressor(layer)
    }

    private func applyCompressor(_ layer: SamplerLayer) {
        let a = layer.compMacro
        let active = layer.compEditorOn || a >= 0.01
        layer.compressor.bypass = !active
        layer.needsComp = active
        updateChain(layer)
        guard active else { return }

        let unit = layer.compressor
        if layer.compEditorOn {
            setDynamics(unit, kDynamicsProcessorParam_Threshold, layer.compThreshold)
            setDynamics(unit, kDynamicsProcessorParam_HeadRoom, layer.compHeadroom)
            setDynamics(unit, kDynamicsProcessorParam_AttackTime, layer.compAttack)
            setDynamics(unit, kDynamicsProcessorParam_ReleaseTime, layer.compRelease)
            setDynamics(unit, 6, layer.compGain)                                // MasterGain
        } else {
            setDynamics(unit, kDynamicsProcessorParam_Threshold, -8 - 22 * a)   // -8 ... -30 dB
            setDynamics(unit, kDynamicsProcessorParam_HeadRoom, 12 - 9 * a)     // 12 ... 3 dB
            setDynamics(unit, kDynamicsProcessorParam_AttackTime, 0.005)
            setDynamics(unit, kDynamicsProcessorParam_ReleaseTime, 0.15)
            setDynamics(unit, 6, 4 * a)                                          // ganho de compensação
        }
    }

    /// Muda a altura do áudio em semitons (-24...+24), independente do mapeamento do SoundFont.
    func setPitchShift(semitones: Int, layer index: Int) {
        guard layers.indices.contains(index) else { return }
        let layer = layers[index]
        let clamped = max(-24, min(24, semitones))
        layer.timePitch.pitch = Float(clamped * 100)   // em cents
        layer.timePitch.bypass = (clamped == 0)
        layer.needsPitch = (clamped != 0)
        updateChain(layer)
    }

    /// Release (segundos; 0 = release original do SoundFont) e Sustain (nível 0...1).
    func setEnvelope(release: Float, sustain: Float, layer index: Int) {
        guard layers.indices.contains(index) else { return }
        routeLock.lock()
        layers[index].releaseSeconds = max(0, min(8, release))
        layers[index].sustainLevel = max(0, min(1, sustain))
        routeLock.unlock()
    }

    // MARK: - Editor de timbre

    static func bandwidthOctaves(forQ q: Double) -> Double {
        let safeQ = max(0.1, min(20, q))
        return max(0.05, min(5, 2 * asinh(1 / (2 * safeQ)) / log(2.0)))
    }

    /// EQ paramétrico de 8 bandas (só entra no caminho do áudio se alguma banda estiver ativa).
    func setEQBands(_ bands: [EQBandState], layer index: Int) {
        guard layers.indices.contains(index), bands.count == 8 else { return }
        let layer = layers[index]
        layer.eqBands = bands
        let units = layer.eq8.bands
        var anyActive = false
        for (i, band) in bands.enumerated() where i < units.count {
            let unit = units[i]
            unit.frequency = Float(max(20, min(20000, band.frequency)))
            switch band.type {
            case 1: unit.filterType = .lowShelf
            case 2: unit.filterType = .highShelf
            case 3: unit.filterType = .highPass
            case 4: unit.filterType = .bandStop
            default: unit.filterType = .parametric
            }
            unit.bandwidth = Float(MultiSamplerEngine.bandwidthOctaves(forQ: band.q))
            unit.gain = Float(max(-18, min(18, band.gain)))
            let usesGain = band.type <= 2
            let active = band.enabled && (usesGain ? abs(band.gain) > 0.05 : true)
            unit.bypass = !active
            if active { anyActive = true }
        }
        layer.eq8.bypass = !anyActive
        layer.needsEQ8 = anyActive
        updateChain(layer)
    }

    func setEnvelopeShape(attack: Float, decay: Float, layer index: Int) {
        guard layers.indices.contains(index) else { return }
        routeLock.lock()
        layers[index].attackSeconds = max(0, min(5, attack))
        layers[index].decaySeconds = max(0.05, min(8.05, decay))
        routeLock.unlock()
    }

    func setDelay(on: Bool, time: Float, feedback: Float, mix: Float, layer index: Int) {
        guard layers.indices.contains(index) else { return }
        let layer = layers[index]
        let active = on && mix > 0.5
        layer.delay.delayTime = TimeInterval(max(0, min(2, time)))
        layer.delay.feedback = max(-100, min(100, feedback))
        layer.delay.lowPassCutoff = 8000
        layer.delay.wetDryMix = max(0, min(100, mix))
        layer.delay.bypass = !active
        layer.needsDelay = active
        updateChain(layer)
    }

    func setDrive(on: Bool, preGain: Float, mix: Float, layer index: Int) {
        guard layers.indices.contains(index) else { return }
        let layer = layers[index]
        let active = on && mix > 0.5
        layer.drive.preGain = max(-80, min(20, preGain))
        layer.drive.wetDryMix = max(0, min(100, mix))
        layer.drive.bypass = !active
        layer.needsDrive = active
        updateChain(layer)
    }

    func setTremolo(on: Bool, rate: Float, depth: Float, layer index: Int) {
        guard layers.indices.contains(index) else { return }
        let layer = layers[index]
        layer.tremOn = on
        layer.tremRate = max(0.1, min(20, rate))
        layer.tremDepth = max(0, min(1, depth))
        if !on { layer.tremGain = 1 }
    }

    func setAutoPan(on: Bool, rate: Float, depth: Float, layer index: Int) {
        guard layers.indices.contains(index) else { return }
        let layer = layers[index]
        layer.panOn = on
        layer.panRate = max(0.1, min(20, rate))
        layer.panDepth = max(0, min(1, depth))
        if !on {
            layer.mixer.pan = layer.basePan
            layer.lastAppliedPan = layer.basePan
        }
    }

    /// Transposição global (tela principal: Transpose + Oitava), em semitons.
    func setGlobalTranspose(_ semitones: Int) {
        panic()
        routeLock.lock()
        globalTranspose = max(-48, min(48, semitones))
        routeLock.unlock()
    }

    /// Último nível de pico medido na camada (0 a 1, aproximadamente).
    func layerPeak(_ index: Int) -> Float {
        guard layers.indices.contains(index) else { return 0 }
        return layers[index].meterPeak
    }

    func setMasterVolume(_ value: Float) {
        engine.mainMixerNode.outputVolume = max(0, min(1, value))
    }

    /// Ganho extra de 0 a +9 dB aplicado em todas as camadas.
    func setMasterGain(_ decibels: Float) {
        let db = max(0, min(9, decibels))
        for layer in layers {
            if #available(macOS 12.0, *) {
                layer.sampler.overallGain = db
            } else {
                layer.sampler.masterGain = db
            }
        }
    }

    /// A camada já tem um SoundFont carregado?
    func hasSound(layer index: Int) -> Bool {
        guard layers.indices.contains(index) else { return false }
        routeLock.lock()
        defer { routeLock.unlock() }
        return layers[index].hasSound
    }

    // MARK: - Diagnóstico (teste de afinação)

    func installCaptureTap() {
        guard !tapInstalled else { return }
        tapInstalled = true
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 4096, format: nil) { [weak self] buffer, _ in
            guard let self = self else { return }
            self.captureLock.lock()
            if self.capturing, let channelData = buffer.floatChannelData {
                if self.captureBuffer.isEmpty {
                    self.captureStartUptime = ProcessInfo.processInfo.systemUptime - Double(buffer.frameLength) / buffer.format.sampleRate
                }
                let frames = Int(buffer.frameLength)
                let channels = max(1, Int(buffer.format.channelCount))
                self.captureSampleRate = buffer.format.sampleRate
                for frame in 0..<frames {
                    var sum: Float = 0
                    for channel in 0..<channels { sum += channelData[channel][frame] }
                    self.captureBuffer.append(sum / Float(channels))
                }
            }
            self.captureLock.unlock()
        }
    }

    func removeCaptureTap() {
        guard tapInstalled else { return }
        engine.mainMixerNode.removeTap(onBus: 0)
        tapInstalled = false
    }

    func beginCapture() {
        captureLock.lock()
        captureBuffer.removeAll(keepingCapacity: true)
        capturing = true
        captureLock.unlock()
    }

    func endCapture() -> (samples: [Float], sampleRate: Double, startUptime: Double) {
        captureLock.lock()
        capturing = false
        let copy = captureBuffer
        let rate = captureSampleRate
        let start = captureStartUptime
        captureBuffer = []
        captureLock.unlock()
        return (samples: copy, sampleRate: rate, startUptime: start)
    }

    /// Toca uma nota "crua" só na camada indicada (sem filtro de teclas/canal e sem transposição).
    func testNoteOn(layer index: Int, note: UInt8, velocity: UInt8 = 100) {
        guard layers.indices.contains(index), note < 128 else { return }
        layers[index].sampler.startNote(note, withVelocity: velocity, onChannel: 0)
    }

    func testNoteOff(layer index: Int, note: UInt8) {
        guard layers.indices.contains(index), note < 128 else { return }
        layers[index].sampler.stopNote(note, onChannel: 0)
    }

    // MARK: - Mixagem + envelope

    /// Remonta o caminho do áudio da camada com só os efeitos que estão em uso.
    /// (Usa barramentos explícitos: o `connect` simples para um mixer criaria uma entrada nova a cada vez.)
    private func updateChain(_ layer: SamplerLayer) {
        var mask = 0
        if layer.needsPitch { mask |= 1 }
        if layer.needsEQ { mask |= 2 }
        if layer.needsComp { mask |= 4 }
        if layer.needsReverb { mask |= 8 }
        if layer.needsEQ8 { mask |= 16 }
        if layer.needsDrive { mask |= 32 }
        if layer.needsDelay { mask |= 64 }
        if mask == layer.chainMask { return }
        layer.chainMask = mask

        var nodes: [AVAudioNode] = [layer.sampler]
        if layer.needsPitch { nodes.append(layer.timePitch) }
        if layer.needsEQ { nodes.append(layer.eq) }
        if layer.needsEQ8 { nodes.append(layer.eq8) }
        if layer.needsDrive { nodes.append(layer.drive) }
        if layer.needsComp { nodes.append(layer.compressor) }
        if layer.needsDelay { nodes.append(layer.delay) }
        if layer.needsReverb { nodes.append(layer.reverb) }
        nodes.append(layer.mixer)

        for index in 0..<(nodes.count - 1) {
            engine.connect(nodes[index], to: nodes[index + 1], fromBus: 0, toBus: 0, format: nil)
        }
    }

    private func applyMixLevels() {
        let anySolo = layers.contains { $0.soloed }
        for layer in layers {
            routeLock.lock()
            let gain = layer.envGain
            routeLock.unlock()
            let silent = layer.muted || (anySolo && !layer.soloed)
            let target: Float = silent ? 0 : layer.volume * gain * layer.tremGain
            if abs(target - layer.lastAppliedMix) > 0.0005 {
                layer.mixer.outputVolume = target
                layer.lastAppliedMix = target
            }
        }
    }

    private func tickEnvelopes() {
        let now = ProcessInfo.processInfo.systemUptime
        for layer in layers {
            var toStop: [UInt8] = []

            routeLock.lock()
            switch layer.phase {
            case .idle:
                layer.envGain = 1
            case .held:
                let elapsed = Float(now - layer.phaseStart)
                let attack = layer.attackSeconds
                if attack > 0.001 && elapsed < attack {
                    layer.envGain = elapsed / attack                  // Attack: sobe de 0 a 1
                } else if layer.sustainLevel < 0.999 {
                    // Decay: o nível cai até "sustainLevel" e fica lá.
                    let k = min(1, (elapsed - max(0, attack)) / max(0.05, layer.decaySeconds))
                    layer.envGain = 1 - (1 - layer.sustainLevel) * k
                } else {
                    layer.envGain = 1
                }
            case .releasing:
                let duration = max(0.05, layer.releaseSeconds)
                let k = min(1, Float(now - layer.phaseStart) / duration)
                layer.envGain = layer.gainAtPhaseStart * (1 - k)
                if k >= 1 {
                    toStop = Array(layer.pending)
                    layer.pending.removeAll()
                    layer.phase = .idle
                }
            }
            routeLock.unlock()

            if !toStop.isEmpty {
                for note in toStop { layer.sampler.stopNote(note, onChannel: 0) }
                layer.sampler.sendController(120, withValue: 0, onChannel: 0)   // corta o que sobrou
            }

            // LFOs: tremolo (volume) e auto-pan
            let t = Float(now)
            if layer.tremOn {
                let lfo = sin(2 * Float.pi * layer.tremRate * t)
                layer.tremGain = 1 - layer.tremDepth * (0.5 - 0.5 * lfo)
            } else if layer.tremGain != 1 {
                layer.tremGain = 1
            }
            if layer.panOn {
                let lfo = sin(2 * Float.pi * layer.panRate * t)
                let pan = max(-1, min(1, layer.basePan + layer.panDepth * lfo))
                if abs(pan - layer.lastAppliedPan) > 0.002 {
                    layer.mixer.pan = pan
                    layer.lastAppliedPan = pan
                }
            }
        }
        applyMixLevels()
    }

    // MARK: - Notas (podem ser chamadas de qualquer thread, inclusive a do CoreMIDI)
    // channel = 0 → teclado virtual (ignora o filtro de canal MIDI das camadas).

    func noteOn(channel: Int, note: UInt8, velocity: UInt8) {
        guard note < 128 else { return }
        let vel = max(1, min(127, velocity))
        let now = ProcessInfo.processInfo.systemUptime
        var started: [(SamplerLayer, UInt8)] = []
        var cut: [(SamplerLayer, UInt8)] = []

        routeLock.lock()
        for layer in layers where layer.accepts(channel: channel, note: note) {
            let shifted = Int(note) + layer.transpose + globalTranspose
            guard shifted >= 0 && shifted <= 127 else { continue }
            let transposed = UInt8(shifted)

            if layer.phase == .releasing {
                // Nota nova durante o fade: corta o que ainda estava esvanecendo.
                for old in layer.pending where old != transposed {
                    cut.append((layer, old))
                }
                layer.pending.removeAll()
                layer.phase = .idle
                layer.envGain = 1
            } else {
                layer.pending.remove(transposed)
            }
            layer.sustained.remove(transposed)   // tecla apertada de novo: volta a ser "segurada"
            if layer.held.isEmpty {
                layer.phase = .held
                layer.phaseStart = now
                layer.envGain = layer.attackSeconds > 0.001 ? 0 : 1
            }
            layer.held.insert(transposed)
            started.append((layer, transposed))
        }
        routeLock.unlock()

        for (layer, old) in cut {
            layer.sampler.stopNote(old, onChannel: 0)
        }
        for (layer, transposed) in started {
            layer.sampler.startNote(transposed, withVelocity: vel, onChannel: 0)
        }
    }

    func noteOff(channel: Int, note: UInt8) {
        guard note < 128 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var stopped: [(SamplerLayer, UInt8)] = []

        routeLock.lock()
        for layer in layers {
            let shifted = Int(note) + layer.transpose + globalTranspose
            guard shifted >= 0, shifted <= 127 else { continue }
            let transposed = UInt8(shifted)
            guard layer.held.contains(transposed) else { continue }
            layer.held.remove(transposed)

            if sustainDown {
                // Pedal pisado: a nota continua soando até o pedal ser solto (em todas as camadas).
                layer.sustained.insert(transposed)
            } else {
                finishNoteLocked(layer, transposed, now: now, stopped: &stopped)
            }
        }
        routeLock.unlock()

        for (layer, transposed) in stopped {
            layer.sampler.stopNote(transposed, onChannel: 0)
        }
    }

    /// Pedal de sustain (CC 64 ou o controle aprendido). Vale para todas as camadas.
    func setSustain(_ down: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        var stopped: [(SamplerLayer, UInt8)] = []

        routeLock.lock()
        if down == sustainDown {
            routeLock.unlock()
            return
        }
        sustainDown = down
        if !down {
            for layer in layers {
                let notes = layer.sustained.subtracting(layer.held)
                layer.sustained.removeAll()
                for note in notes {
                    finishNoteLocked(layer, note, now: now, stopped: &stopped)
                }
            }
        }
        routeLock.unlock()

        for (layer, note) in stopped {
            layer.sampler.stopNote(note, onChannel: 0)
        }
    }

    /// Chamar com routeLock travado: encerra uma nota solta, respeitando o Release da camada.
    private func finishNoteLocked(_ layer: SamplerLayer, _ note: UInt8, now: TimeInterval,
                                  stopped: inout [(SamplerLayer, UInt8)]) {
        if layer.releaseSeconds > 0.01 {
            layer.pending.insert(note)
            if layer.held.isEmpty && layer.sustained.isEmpty && layer.phase != .releasing {
                layer.phase = .releasing
                layer.phaseStart = now
                layer.gainAtPhaseStart = layer.envGain
            }
        } else {
            stopped.append((layer, note))
            if layer.held.isEmpty && layer.pending.isEmpty && layer.sustained.isEmpty {
                layer.phase = .idle
                layer.envGain = 1
            }
        }
    }

    private func targets(channel: Int) -> [SamplerLayer] {
        routeLock.lock()
        defer { routeLock.unlock() }
        return layers.filter { $0.hasSound && (channel == 0 || $0.channel == 0 || $0.channel == channel) }
    }

    func controlChange(channel: Int, controller: UInt8, value: UInt8) {
        for layer in targets(channel: channel) {
            layer.sampler.sendController(controller, withValue: value, onChannel: 0)
        }
    }

    func pitchBend(channel: Int, value: UInt16) {
        for layer in targets(channel: channel) {
            layer.sampler.sendPitchBend(value, onChannel: 0)
        }
    }

    /// Panic: All Notes Off + All Sound Off + solta o pedal em todas as camadas.
    func panic() {
        var everything: [(SamplerLayer, [UInt8])] = []
        routeLock.lock()
        sustainDown = false
        for layer in layers {
            everything.append((layer, Array(layer.held.union(layer.pending).union(layer.sustained))))
            layer.held.removeAll()
            layer.pending.removeAll()
            layer.sustained.removeAll()
            layer.phase = .idle
            layer.envGain = 1
        }
        routeLock.unlock()

        for (layer, notes) in everything {
            for note in notes {
                layer.sampler.stopNote(note, onChannel: 0)
            }
            for channel in 0..<16 {
                let ch = UInt8(channel)
                layer.sampler.sendController(64, withValue: 0, onChannel: ch)    // sustain off
                layer.sampler.sendController(123, withValue: 0, onChannel: ch)   // All Notes Off
                layer.sampler.sendController(120, withValue: 0, onChannel: ch)   // All Sound Off
            }
            layer.sampler.sendPitchBend(8192, onChannel: 0)
        }
    }
}
