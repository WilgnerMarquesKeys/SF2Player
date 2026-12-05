import Foundation
import CoreAudio
import AudioToolbox

struct AudioDeviceInfo {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let outputChannels: Int
    let transport: String      // USB, Bluetooth, Integrada...
}

struct AudioDeviceSnapshot {
    let name: String
    let sampleRate: Double
    let bitDepth: Int?
    let bufferFrames: UInt32
    let deviceLatencyFrames: UInt32
    let safetyOffsetFrames: UInt32
    let streamLatencyFrames: UInt32

    var bufferMs: Double { return Double(bufferFrames) / max(1, sampleRate) * 1000 }
    var hardwareMs: Double {
        let frames = deviceLatencyFrames + safetyOffsetFrames + streamLatencyFrames
        return Double(frames) / max(1, sampleRate) * 1000
    }
    var totalMs: Double { return bufferMs + hardwareMs }
}

/// Leitura e ajuste das placas de áudio via CoreAudio.
enum AudioDevices {

    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let globalScope = AudioObjectPropertyScope(kAudioObjectPropertyScopeGlobal)
    private static let outputScope = AudioObjectPropertyScope(kAudioObjectPropertyScopeOutput)

    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        return AudioObjectPropertyAddress(mSelector: selector,
                                          mScope: scope,
                                          mElement: AudioObjectPropertyElement(kAudioObjectPropertyElementMaster))
    }

    // MARK: - Propriedades genéricas

    private static func stringProperty(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector, scope: globalScope)
        var value: Unmanaged<CFString>? = nil
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(object, &addr, 0, nil, &size, pointer)
        }
        guard status == noErr, let cfString = value else { return nil }
        return cfString.takeRetainedValue() as String
    }

    private static func uint32Property(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                       scope: AudioObjectPropertyScope) -> UInt32 {
        var addr = address(selector, scope: scope)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        _ = AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value)
        return value
    }

    // MARK: - Placas

    private static func allDeviceIDs() -> [AudioDeviceID] {
        var addr = address(AudioObjectPropertySelector(kAudioHardwarePropertyDevices), scope: globalScope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    static func defaultOutputID() -> AudioDeviceID {
        var addr = address(AudioObjectPropertySelector(kAudioHardwarePropertyDefaultOutputDevice), scope: globalScope)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        _ = AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &id)
        return id
    }

    private static func outputChannelCount(_ id: AudioDeviceID) -> Int {
        var addr = address(AudioObjectPropertySelector(kAudioDevicePropertyStreamConfiguration), scope: outputScope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        var channels = 0
        for buffer in list { channels += Int(buffer.mNumberChannels) }
        return channels
    }

    private static func transportName(_ id: AudioDeviceID) -> String {
        let value = uint32Property(id, AudioObjectPropertySelector(kAudioDevicePropertyTransportType), scope: globalScope)
        if value == UInt32(kAudioDeviceTransportTypeBuiltIn) { return "Integrada" }
        if value == UInt32(kAudioDeviceTransportTypeUSB) { return "USB" }
        if value == UInt32(kAudioDeviceTransportTypeBluetooth) || value == UInt32(kAudioDeviceTransportTypeBluetoothLE) {
            return "Bluetooth"
        }
        if value == UInt32(kAudioDeviceTransportTypeHDMI) || value == UInt32(kAudioDeviceTransportTypeDisplayPort) {
            return "HDMI/DisplayPort"
        }
        if value == UInt32(kAudioDeviceTransportTypeVirtual) || value == UInt32(kAudioDeviceTransportTypeAggregate) {
            return "Virtual"
        }
        return "Outra"
    }

    /// Todas as placas que têm saída de áudio.
    static func outputDevices() -> [AudioDeviceInfo] {
        var result: [AudioDeviceInfo] = []
        for id in allDeviceIDs() {
            let channels = outputChannelCount(id)
            guard channels > 0 else { continue }
            let name = stringProperty(id, AudioObjectPropertySelector(kAudioDevicePropertyDeviceNameCFString)) ?? "Dispositivo \(id)"
            let uid = stringProperty(id, AudioObjectPropertySelector(kAudioDevicePropertyDeviceUID)) ?? "\(id)"
            result.append(AudioDeviceInfo(id: id, uid: uid, name: name, outputChannels: channels, transport: transportName(id)))
        }
        return result
    }

    static func deviceID(forUID uid: String) -> AudioDeviceID? {
        return outputDevices().first(where: { $0.uid == uid })?.id
    }

    // MARK: - Taxa de amostragem

    static func nominalRate(_ id: AudioDeviceID) -> Double {
        var addr = address(AudioObjectPropertySelector(kAudioDevicePropertyNominalSampleRate), scope: globalScope)
        var rate = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        _ = AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &rate)
        return rate
    }

    @discardableResult
    static func setNominalRate(_ id: AudioDeviceID, _ rate: Double) -> Bool {
        if abs(nominalRate(id) - rate) < 0.5 { return true }
        var addr = address(AudioObjectPropertySelector(kAudioDevicePropertyNominalSampleRate), scope: globalScope)
        var value = Float64(rate)
        let status = AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<Float64>.size), &value)
        guard status == noErr else { return false }
        // dá tempo para a placa assentar na nova taxa (até ~1 s)
        for _ in 0..<20 {
            if abs(nominalRate(id) - rate) < 0.5 { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return abs(nominalRate(id) - rate) < 0.5
    }

    static func availableRates(_ id: AudioDeviceID) -> [Double] {
        var addr = address(AudioObjectPropertySelector(kAudioDevicePropertyAvailableNominalSampleRates), scope: globalScope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioValueRange>.size
        var ranges = [AudioValueRange](repeating: AudioValueRange(), count: count)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &ranges) == noErr else { return [] }
        let common: [Double] = [44100, 48000, 88200, 96000, 176400, 192000]
        return common.filter { rate in
            ranges.contains { $0.mMinimum <= rate && rate <= $0.mMaximum }
        }
    }

    // MARK: - Profundidade de bits (formato físico da placa)

    private static func outputStreams(_ id: AudioDeviceID) -> [AudioStreamID] {
        var addr = address(AudioObjectPropertySelector(kAudioDevicePropertyStreams), scope: outputScope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioStreamID>.size
        var streams = [AudioStreamID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &streams) == noErr else { return [] }
        return streams
    }

    private static func physicalFormat(_ stream: AudioStreamID) -> AudioStreamBasicDescription? {
        var addr = address(AudioObjectPropertySelector(kAudioStreamPropertyPhysicalFormat), scope: globalScope)
        var description = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(stream, &addr, 0, nil, &size, &description) == noErr else { return nil }
        return description
    }

    private static func physicalFormats(_ stream: AudioStreamID) -> [AudioStreamRangedDescription] {
        var addr = address(AudioObjectPropertySelector(kAudioStreamPropertyAvailablePhysicalFormats), scope: globalScope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(stream, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioStreamRangedDescription>.size
        var formats = [AudioStreamRangedDescription](repeating: AudioStreamRangedDescription(), count: count)
        guard AudioObjectGetPropertyData(stream, &addr, 0, nil, &size, &formats) == noErr else { return [] }
        return formats
    }

    private static func formatSupports(_ format: AudioStreamRangedDescription, rate: Double) -> Bool {
        let inRange = format.mSampleRateRange.mMinimum <= rate && rate <= format.mSampleRateRange.mMaximum
        return inRange || abs(format.mFormat.mSampleRate - rate) < 0.5
    }

    static func currentBitDepth(_ id: AudioDeviceID) -> Int? {
        guard let stream = outputStreams(id).first, let format = physicalFormat(stream) else { return nil }
        return Int(format.mBitsPerChannel)
    }

    static func availableBitDepths(_ id: AudioDeviceID, rate: Double) -> [Int] {
        guard let stream = outputStreams(id).first else { return [] }
        var depths = Set<Int>()
        for format in physicalFormats(stream) where format.mFormat.mFormatID == kAudioFormatLinearPCM {
            if formatSupports(format, rate: rate) { depths.insert(Int(format.mFormat.mBitsPerChannel)) }
        }
        return depths.sorted()
    }

    @discardableResult
    static func setBitDepth(_ id: AudioDeviceID, bits: Int, rate: Double) -> Bool {
        guard let stream = outputStreams(id).first else { return false }
        if let current = physicalFormat(stream), Int(current.mBitsPerChannel) == bits { return true }
        let candidates = physicalFormats(stream).filter {
            $0.mFormat.mFormatID == kAudioFormatLinearPCM && Int($0.mFormat.mBitsPerChannel) == bits && formatSupports($0, rate: rate)
        }
        guard let chosen = candidates.first else { return false }
        var description = chosen.mFormat
        description.mSampleRate = rate
        var addr = address(AudioObjectPropertySelector(kAudioStreamPropertyPhysicalFormat), scope: globalScope)
        let status = AudioObjectSetPropertyData(stream, &addr, 0, nil,
                                                UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &description)
        return status == noErr
    }

    // MARK: - Buffer e latência

    static func bufferFrames(_ id: AudioDeviceID) -> UInt32 {
        return uint32Property(id, AudioObjectPropertySelector(kAudioDevicePropertyBufferFrameSize), scope: globalScope)
    }

    static func bufferRange(_ id: AudioDeviceID) -> (lowest: UInt32, highest: UInt32)? {
        var addr = address(AudioObjectPropertySelector(kAudioDevicePropertyBufferFrameSizeRange), scope: globalScope)
        var range = AudioValueRange()
        var size = UInt32(MemoryLayout<AudioValueRange>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &range) == noErr else { return nil }
        return (lowest: UInt32(range.mMinimum), highest: UInt32(range.mMaximum))
    }

    @discardableResult
    static func setBufferFrames(_ id: AudioDeviceID, _ frames: UInt32) -> Bool {
        var value = frames
        if let range = bufferRange(id) {
            value = Swift.max(range.lowest, Swift.min(range.highest, frames))
        }
        var addr = address(AudioObjectPropertySelector(kAudioDevicePropertyBufferFrameSize), scope: globalScope)
        let status = AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
        return status == noErr
    }

    /// Foto do estado atual da placa (para mostrar na tela de configurações).
    static func snapshot(_ id: AudioDeviceID) -> AudioDeviceSnapshot {
        let stream = outputStreams(id).first
        let streamLatency: UInt32 = stream.map {
            uint32Property($0, AudioObjectPropertySelector(kAudioStreamPropertyLatency), scope: globalScope)
        } ?? 0
        return AudioDeviceSnapshot(
            name: stringProperty(id, AudioObjectPropertySelector(kAudioDevicePropertyDeviceNameCFString)) ?? "Placa de áudio",
            sampleRate: nominalRate(id),
            bitDepth: currentBitDepth(id),
            bufferFrames: bufferFrames(id),
            deviceLatencyFrames: uint32Property(id, AudioObjectPropertySelector(kAudioDevicePropertyLatency), scope: outputScope),
            safetyOffsetFrames: uint32Property(id, AudioObjectPropertySelector(kAudioDevicePropertySafetyOffset), scope: outputScope),
            streamLatencyFrames: streamLatency)
    }

    // MARK: - Avisos de plugar/desplugar placa

    /// Chama `handler` (na thread principal) quando uma placa é conectada/removida ou a padrão muda.
    static func observeChanges(_ handler: @escaping () -> Void) {
        var addresses = [
            address(AudioObjectPropertySelector(kAudioHardwarePropertyDevices), scope: globalScope),
            address(AudioObjectPropertySelector(kAudioHardwarePropertyDefaultOutputDevice), scope: globalScope)
        ]
        for index in addresses.indices {
            _ = AudioObjectAddPropertyListenerBlock(system, &addresses[index], DispatchQueue.main) { _, _ in
                handler()
            }
        }
    }
}
