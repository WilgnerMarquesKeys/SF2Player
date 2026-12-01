import Foundation

/// Uma região (zona) de um instrumento do SoundFont, já com os geradores globais aplicados.
struct SF2Region {
    var keyLow = 0
    var keyHigh = 127
    var velLow = 0
    var velHigh = 127
    var rootKey = 60                 // nota original efetiva do sample
    var rootFromOverride = false     // true = gerador overridingRootKey; false = originalPitch do sample
    var coarse = 0                   // semitons
    var fine = 0                     // cents
    var pitchCorrection = 0          // cents (cabeçalho do sample)
    var scaleTuning = 100            // cents por tecla (100 = acompanha o teclado; 0 = altura fixa)
    var fixedKey: Int? = nil         // gerador keynum: força uma nota fixa
    var loops = false
    var sampleName = ""
    var sampleRate = 44100
    var sampleStart = 0              // início do sample no cabeçalho (em pontos)
    var sampleEnd = 0
    var startOffset = 0              // startAddrsOffset + 32768 × coarse
    var endOffset = 0                // endAddrsOffset + 32768 × coarse

    /// Semitons de deslocamento previstos pelo SF2 para uma nota MIDI.
    func semitones(forNote note: Int) -> Double {
        let key = fixedKey ?? note
        let perKey = Double(key - rootKey) * Double(scaleTuning) / 100.0
        return perKey + Double(coarse) + Double(fine + pitchCorrection) / 100.0
    }
}

struct SF2Inspection {
    let presetName: String
    let regions: [SF2Region]
    let truncated: Bool
}

private struct InspectorReader {
    let data: Data

    var count: Int { return data.count }

    func byte(_ offset: Int) -> Int {
        guard offset >= 0, offset < data.count else { return 0 }
        return Int(data[data.startIndex + offset])
    }

    func u16(_ offset: Int) -> Int {
        let b0 = byte(offset)
        let b1 = byte(offset + 1)
        return b0 | (b1 << 8)
    }

    func s16(_ offset: Int) -> Int {
        let v = u16(offset)
        return v >= 32768 ? v - 65536 : v
    }

    func u32(_ offset: Int) -> Int {
        let b0 = byte(offset)
        let b1 = byte(offset + 1)
        let b2 = byte(offset + 2)
        let b3 = byte(offset + 3)
        return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    }

    func fourCC(_ offset: Int) -> String {
        var bytes = [UInt8]()
        for i in 0..<4 { bytes.append(UInt8(byte(offset + i))) }
        return String(bytes: bytes, encoding: .ascii) ?? ""
    }

    func string(_ offset: Int, maxLength: Int) -> String {
        var bytes = [UInt8]()
        for i in 0..<maxLength {
            let b = byte(offset + i)
            if b == 0 { break }
            bytes.append(UInt8(b))
        }
        let text = String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) ?? ""
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct Gen {
    let oper: Int
    let lo: Int      // byte baixo (faixas de tecla/velocidade)
    let hi: Int      // byte alto
    let value: Int   // valor com sinal (16 bits)
    let raw: Int     // valor sem sinal (16 bits)
}

private typealias Table = (offset: Int, size: Int)

/// Lê as zonas (preset → instrumento → samples) de um SoundFont para diagnóstico.
enum SF2Inspector {

    private static func readGens(_ r: InspectorReader, bag: Table, gen: Table, index: Int) -> [Gen] {
        let bagCount = bag.size / 4
        guard index >= 0, index + 1 < bagCount else { return [] }
        let start = r.u16(bag.offset + index * 4)
        let end = r.u16(bag.offset + (index + 1) * 4)
        let genCount = gen.size / 4
        var result = [Gen]()
        if start < end {
            for g in start..<min(end, genCount) {
                let base = gen.offset + g * 4
                result.append(Gen(oper: r.u16(base),
                                  lo: r.byte(base + 2),
                                  hi: r.byte(base + 3),
                                  value: r.s16(base + 2),
                                  raw: r.u16(base + 2)))
            }
        }
        return result
    }

    static func inspect(url: URL, bank: Int, program: Int) throws -> SF2Inspection {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw SF2Error.unreadable(error.localizedDescription)
        }
        let r = InspectorReader(data: data)
        guard r.count >= 12, r.fourCC(0) == "RIFF", r.fourCC(8) == "sfbk" else {
            throw SF2Error.notSoundFont
        }

        // Localiza os sub-chunks do pdta
        var chunks: [String: Table] = [:]
        var offset = 12
        let riffEnd = min(r.count, 8 + r.u32(4))
        while offset + 8 <= riffEnd {
            let id = r.fourCC(offset)
            let size = r.u32(offset + 4)
            let body = offset + 8
            if id == "LIST" && r.fourCC(body) == "pdta" {
                var sub = body + 4
                let end = min(body + size, r.count)
                while sub + 8 <= end {
                    let subID = r.fourCC(sub)
                    let subSize = r.u32(sub + 4)
                    chunks[subID] = (offset: sub + 8, size: subSize)
                    sub += 8 + subSize + (subSize & 1)
                }
                break
            }
            offset = body + size + (size & 1)
        }
        guard let phdr = chunks["phdr"], let pbag = chunks["pbag"], let pgen = chunks["pgen"],
              let inst = chunks["inst"], let ibag = chunks["ibag"], let igen = chunks["igen"],
              let shdr = chunks["shdr"] else {
            throw SF2Error.missingPresetData
        }

        // Preset pedido (banco/programa)
        let presetCount = phdr.size / 38
        guard presetCount >= 2 else { throw SF2Error.empty }
        var presetIndex: Int?
        for i in 0..<(presetCount - 1) {
            let base = phdr.offset + i * 38
            if r.u16(base + 20) == program && r.u16(base + 22) == bank {
                presetIndex = i
                break
            }
        }
        guard let pi = presetIndex else { throw SF2Error.missingPresetData }
        let presetName = r.string(phdr.offset + pi * 38, maxLength: 20)
        let pBagStart = r.u16(phdr.offset + pi * 38 + 24)
        let pBagEnd = r.u16(phdr.offset + (pi + 1) * 38 + 24)

        var regions: [SF2Region] = []
        var truncated = false
        let instCount = inst.size / 22
        let sampleCount = shdr.size / 46
        var presetGlobal: [Gen] = []

        if pBagStart < pBagEnd {
            for pz in pBagStart..<pBagEnd {
                let zoneGens = readGens(r, bag: pbag, gen: pgen, index: pz)
                guard let instGen = zoneGens.last(where: { $0.oper == 41 }) else {
                    if pz == pBagStart { presetGlobal = zoneGens }   // zona global do preset
                    continue
                }
                let instIndex = instGen.raw
                guard instIndex < instCount - 1 else { continue }

                // Ajustes no nível do preset (somam aos do instrumento)
                var presetCoarse = 0
                var presetFine = 0
                var presetScale = 0
                var presetKeyLow = 0
                var presetKeyHigh = 127
                for g in presetGlobal + zoneGens {
                    switch g.oper {
                    case 51: presetCoarse = g.value
                    case 52: presetFine = g.value
                    case 56: presetScale = g.value
                    case 43: presetKeyLow = g.lo; presetKeyHigh = g.hi
                    default: break
                    }
                }

                let iBagStart = r.u16(inst.offset + instIndex * 22 + 20)
                let iBagEnd = r.u16(inst.offset + (instIndex + 1) * 22 + 20)
                var instGlobal: [Gen] = []
                if iBagStart < iBagEnd {
                    for iz in iBagStart..<iBagEnd {
                        let gens = readGens(r, bag: ibag, gen: igen, index: iz)
                        guard let sampleGen = gens.last(where: { $0.oper == 53 }) else {
                            if iz == iBagStart { instGlobal = gens }   // zona global do instrumento
                            continue
                        }
                        let sampleID = sampleGen.raw
                        guard sampleID < sampleCount else { continue }

                        var region = SF2Region()
                        var rootOverride: Int?
                        var off0 = 0
                        var off4 = 0
                        var off1 = 0
                        var off12 = 0
                        for g in instGlobal + gens {
                            switch g.oper {
                            case 43: region.keyLow = g.lo; region.keyHigh = g.hi
                            case 44: region.velLow = g.lo; region.velHigh = g.hi
                            case 51: region.coarse = g.value
                            case 52: region.fine = g.value
                            case 56: region.scaleTuning = g.value
                            case 46: region.fixedKey = g.value >= 0 ? g.value : nil
                            case 54:
                                let mode = g.raw & 3
                                region.loops = (mode == 1 || mode == 3)
                            case 0: off0 = g.value
                            case 4: off4 = g.value
                            case 1: off1 = g.value
                            case 12: off12 = g.value
                            case 58: rootOverride = g.value >= 0 ? g.value : nil
                            default: break
                            }
                        }

                        let sBase = shdr.offset + sampleID * 46
                        region.sampleName = r.string(sBase, maxLength: 20)
                        region.sampleRate = r.u32(sBase + 36)
                        region.sampleStart = r.u32(sBase + 20)
                        region.sampleEnd = r.u32(sBase + 24)
                        region.startOffset = off0 + 32768 * off4
                        region.endOffset = off1 + 32768 * off12
                        let original = r.byte(sBase + 40)
                        let correctionRaw = r.byte(sBase + 41)
                        region.pitchCorrection = correctionRaw >= 128 ? correctionRaw - 256 : correctionRaw
                        if let override = rootOverride {
                            region.rootKey = override
                            region.rootFromOverride = true
                        } else {
                            region.rootKey = (original == 255) ? 60 : original
                        }

                        region.coarse += presetCoarse
                        region.fine += presetFine
                        region.scaleTuning += presetScale
                        region.keyLow = max(region.keyLow, presetKeyLow)
                        region.keyHigh = min(region.keyHigh, presetKeyHigh)
                        if region.keyLow > region.keyHigh { continue }

                        regions.append(region)
                        if regions.count >= 5000 { truncated = true; break }
                    }
                }
                if truncated { break }
            }
        }
        return SF2Inspection(presetName: presetName, regions: regions, truncated: truncated)
    }
}
