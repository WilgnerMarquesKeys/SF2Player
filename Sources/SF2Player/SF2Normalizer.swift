import Foundation

/// Alguns SoundFonts (ex.: "Royal Grand 3D") guardam UM sample gigante com todas as notas em sequência
/// e escolhem o trecho de cada zona com os geradores de deslocamento de endereço
/// (startAddrsOffset, endAddrsOffset, startloopAddrsOffset, endloopAddrsOffset e os "coarse").
/// O AVAudioUnitSampler da Apple ignora esses deslocamentos e toca sempre o INÍCIO do sample
/// (a nota mais grave), só trocando a altura pelo root key da zona.
///
/// Este normalizador grava (uma vez, em cache) uma cópia do .sf2 onde cada deslocamento vira um
/// cabeçalho de sample próprio. O áudio (smpl) não é alterado: só a tabela pdta muda.
///
/// Também corrige SoundFonts em que VÁRIOS samples têm o MESMO NOME (ex.: todos "...-L" e "...-R").
/// O carregador da Apple identifica o sample pelo nome e acaba tocando sempre o primeiro deles
/// (a nota mais grave), só trocando a altura pelo root key da zona. Aqui cada cabeçalho repetido
/// recebe um nome único.
/// SoundFonts que não precisam de nenhuma das duas correções passam direto, sem cópia.
enum SF2Normalizer {

    struct Result {
        let url: URL              // arquivo que deve ser carregado no sampler
        let patchedZones: Int     // zonas corrigidas
        let createdSamples: Int   // cabeçalhos de sample criados
        let usedCache: Bool       // true = reaproveitou uma cópia já gerada
        var renamedSamples: Int = 0   // samples cujo nome repetido virou um nome único
    }

    private static let offsetOpers: Set<Int> = [0, 1, 2, 3, 4, 12, 45, 50]

    private struct TopChunk {
        let id: String
        let listType: String
        let offset: Int
        let size: Int
    }

    private struct Offsets {
        let start: Int
        let end: Int
        let startLoop: Int
        let endLoop: Int
    }

    // MARK: - API

    static func prepare(url: URL) throws -> Result {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw SF2Error.unreadable(error.localizedDescription)
        }
        let r = NormReader(data: data)
        guard r.count >= 12, r.fourCC(0) == "RIFF", r.fourCC(8) == "sfbk" else {
            throw SF2Error.notSoundFont
        }

        // Chunks de nível superior
        var top: [TopChunk] = []
        var offset = 12
        let riffEnd = min(r.count, 8 + r.u32(4))
        while offset + 8 <= riffEnd {
            let id = r.fourCC(offset)
            let size = r.u32(offset + 4)
            let listType = (id == "LIST") ? r.fourCC(offset + 8) : ""
            top.append(TopChunk(id: id, listType: listType, offset: offset, size: size))
            offset += 8 + size + (size & 1)
        }
        guard let pdta = top.first(where: { $0.listType == "pdta" }) else {
            throw SF2Error.missingPresetData
        }

        // Tamanho do bloco de samples (em pontos) para validar os novos trechos
        var smplPoints: Int? = nil
        if let sdta = top.first(where: { $0.listType == "sdta" }) {
            var p = sdta.offset + 12
            let end = min(sdta.offset + 8 + sdta.size, r.count)
            while p + 8 <= end {
                let id = r.fourCC(p)
                let size = r.u32(p + 4)
                if id == "smpl" { smplPoints = size / 2 }
                p += 8 + size + (size & 1)
            }
        }

        // Sub-chunks do pdta (guardados em ordem)
        var subs: [(id: String, bytes: [UInt8])] = []
        var sub = pdta.offset + 12
        let pdtaEnd = min(pdta.offset + 8 + pdta.size, r.count)
        while sub + 8 <= pdtaEnd {
            let id = r.fourCC(sub)
            let size = r.u32(sub + 4)
            subs.append((id: id, bytes: r.bytes(sub + 8, sub + 8 + size)))
            sub += 8 + size + (size & 1)
        }
        guard let instIndex = subs.firstIndex(where: { $0.id == "inst" }),
              let ibagIndex = subs.firstIndex(where: { $0.id == "ibag" }),
              let igenIndex = subs.firstIndex(where: { $0.id == "igen" }),
              let shdrIndex = subs.firstIndex(where: { $0.id == "shdr" }) else {
            throw SF2Error.missingPresetData
        }
        let inst = subs[instIndex].bytes
        let ibag = subs[ibagIndex].bytes
        var igen = subs[igenIndex].bytes
        let shdr = subs[shdrIndex].bytes

        let sampleCount = shdr.count / 46
        guard sampleCount >= 2 else { throw SF2Error.empty }
        let baseCount = sampleCount - 1            // o último registro é o terminal "EOS"
        let instCount = inst.count / 22
        let ibagCount = ibag.count / 4
        let igenCount = igen.count / 4

        var newHeaders: [[UInt8]] = []
        var cache: [String: Int] = [:]

        // Cria (ou reaproveita) um cabeçalho de sample com os deslocamentos já somados.
        func clone(_ sampleID: Int, _ o: Offsets) -> Int? {
            let key = "\(sampleID)|\(o.start)|\(o.end)|\(o.startLoop)|\(o.endLoop)"
            if let existing = cache[key] { return existing }
            guard sampleID >= 0, sampleID < baseCount else { return nil }

            var header = Array(shdr[(sampleID * 46)..<((sampleID + 1) * 46)])
            let start = rdU32(header, 20) + o.start
            let end = rdU32(header, 24) + o.end
            let startLoop = max(0, rdU32(header, 28) + o.startLoop)
            let endLoop = max(0, rdU32(header, 32) + o.endLoop)
            guard start >= 0, end > start else { return nil }
            if let points = smplPoints, end > points { return nil }
            wrU32(&header, 20, start)
            wrU32(&header, 24, end)
            wrU32(&header, 28, startLoop)
            wrU32(&header, 32, endLoop)

            let index = baseCount + newHeaders.count
            newHeaders.append(header)
            cache[key] = index

            // Samples estéreo: o parceiro (L/R) também precisa de uma cópia com o mesmo deslocamento.
            let type = rdU16(header, 44) & 0x7FFF
            if type == 2 || type == 4 {
                let partner = rdU16(shdr, sampleID * 46 + 42)
                if partner < baseCount, partner != sampleID, let partnerIndex = clone(partner, o) {
                    wrU16(&newHeaders[index - baseCount], 42, partnerIndex)
                    wrU16(&newHeaders[partnerIndex - baseCount], 42, index)
                }
            }
            return index
        }

        func generatorRange(_ bag: Int) -> Range<Int> {
            guard bag >= 0, bag + 1 < ibagCount else { return 0..<0 }
            let first = rdU16(ibag, bag * 4)
            let last = min(rdU16(ibag, (bag + 1) * 4), igenCount)
            return first < last ? first..<last : 0..<0
        }

        // Percorre todas as zonas de todos os instrumentos
        var patched = 0
        if instCount >= 2 {
            for i in 0..<(instCount - 1) {
                let firstBag = rdU16(inst, i * 22 + 20)
                let lastBag = rdU16(inst, (i + 1) * 22 + 20)
                guard firstBag < lastBag else { continue }

                var globalOffsets: [Int: (gen: Int, value: Int)] = [:]
                var zones: [[Int]] = []
                for z in firstBag..<lastBag {
                    let indexes = Array(generatorRange(z))
                    let hasSample = indexes.contains { rdU16(igen, $0 * 4) == 53 }
                    if !hasSample {
                        if z == firstBag {   // zona global do instrumento
                            for g in indexes {
                                let oper = rdU16(igen, g * 4)
                                if offsetOpers.contains(oper) {
                                    globalOffsets[oper] = (gen: g, value: rdS16(igen, g * 4 + 2))
                                }
                            }
                        }
                        continue
                    }
                    zones.append(indexes)
                }

                var zeroList: [Int] = globalOffsets.values.map { $0.gen }
                for indexes in zones {
                    var effective: [Int: Int] = [:]
                    for (oper, entry) in globalOffsets { effective[oper] = entry.value }
                    var sampleGen: Int? = nil
                    for g in indexes {
                        let oper = rdU16(igen, g * 4)
                        if offsetOpers.contains(oper) {
                            effective[oper] = rdS16(igen, g * 4 + 2)
                            zeroList.append(g)
                        }
                        if oper == 53 { sampleGen = g }
                    }
                    guard let sg = sampleGen else { continue }

                    let offsets = Offsets(
                        start: (effective[0] ?? 0) + 32768 * (effective[4] ?? 0),
                        end: (effective[1] ?? 0) + 32768 * (effective[12] ?? 0),
                        startLoop: (effective[2] ?? 0) + 32768 * (effective[45] ?? 0),
                        endLoop: (effective[3] ?? 0) + 32768 * (effective[50] ?? 0))
                    if offsets.start == 0 && offsets.end == 0 && offsets.startLoop == 0 && offsets.endLoop == 0 {
                        continue
                    }
                    let sampleID = rdU16(igen, sg * 4 + 2)
                    if let newIndex = clone(sampleID, offsets) {
                        wrU16(&igen, sg * 4 + 2, newIndex)
                        patched += 1
                    }
                }
                for g in zeroList { wrU16(&igen, g * 4 + 2, 0) }   // os deslocamentos já foram "assados"
            }
        }

        // Nomes de sample repetidos: cada cabeçalho repetido recebe um nome único.
        var allHeaders: [[UInt8]] = []
        for k in 0..<baseCount {
            allHeaders.append(Array(shdr[(k * 46)..<((k + 1) * 46)]))
        }
        allHeaders.append(contentsOf: newHeaders)
        var nameCounts: [[UInt8]: Int] = [:]
        for header in allHeaders {
            nameCounts[sampleNameBytes(header), default: 0] += 1
        }
        var renamed = 0
        for k in 0..<allHeaders.count {
            if (nameCounts[sampleNameBytes(allHeaders[k])] ?? 0) > 1 {
                setUniqueName(&allHeaders[k], index: k)
                renamed += 1
            }
        }

        // Nada a corrigir: usa o arquivo original
        if patched == 0 && renamed == 0 {
            return Result(url: url, patchedZones: 0, createdSamples: 0, usedCache: false)
        }

        // Cópia já gerada antes?
        let cacheURL = try cacheFileURL(for: url)
        let fm = FileManager.default
        if fm.fileExists(atPath: cacheURL.path),
           let attributes = try? fm.attributesOfItem(atPath: cacheURL.path),
           let size = attributes[.size] as? NSNumber, size.intValue > 1024 {
            return Result(url: cacheURL, patchedZones: patched, createdSamples: newHeaders.count,
                          usedCache: true, renamedSamples: renamed)
        }

        // Monta o novo pdta
        var newShdr: [UInt8] = []
        for header in allHeaders { newShdr.append(contentsOf: header) }
        newShdr.append(contentsOf: shdr[(baseCount * 46)..<(sampleCount * 46)])
        subs[igenIndex].bytes = igen
        subs[shdrIndex].bytes = newShdr

        var pdtaBody = Data("pdta".utf8)
        for entry in subs {
            pdtaBody.append(Data(entry.id.utf8))
            pdtaBody.append(le32(entry.bytes.count))
            pdtaBody.append(Data(entry.bytes))
            if entry.bytes.count & 1 == 1 { pdtaBody.append(0) }
        }
        var newPdta = Data("LIST".utf8)
        newPdta.append(le32(pdtaBody.count))
        newPdta.append(pdtaBody)
        if pdtaBody.count & 1 == 1 { newPdta.append(0) }

        // Tamanho total do RIFF
        var total = 4
        for chunk in top {
            if chunk.listType == "pdta" {
                total += newPdta.count
            } else {
                total += min(8 + chunk.size + (chunk.size & 1), r.count - chunk.offset)
            }
        }

        // Grava em arquivo temporário e move para o cache
        let tempURL = cacheURL.appendingPathExtension("part")
        try? fm.removeItem(at: tempURL)
        guard fm.createFile(atPath: tempURL.path, contents: nil) else {
            throw SF2Error.unreadable("não foi possível criar o arquivo de cache")
        }
        let handle = try FileHandle(forWritingTo: tempURL)
        handle.write(Data("RIFF".utf8))
        handle.write(le32(total))
        handle.write(Data("sfbk".utf8))
        for chunk in top {
            if chunk.listType == "pdta" {
                handle.write(newPdta)
                continue
            }
            let length = min(8 + chunk.size + (chunk.size & 1), r.count - chunk.offset)
            let block = 8 * 1024 * 1024
            var written = 0
            while written < length {
                let count = min(block, length - written)
                let from = data.startIndex + chunk.offset + written
                handle.write(data.subdata(in: from..<(from + count)))
                written += count
            }
        }
        handle.closeFile()
        try? fm.removeItem(at: cacheURL)
        try fm.moveItem(at: tempURL, to: cacheURL)

        return Result(url: cacheURL, patchedZones: patched, createdSamples: newHeaders.count,
                      usedCache: false, renamedSamples: renamed)
    }

    // MARK: - Cache

    private static func cacheFileURL(for url: URL) throws -> URL {
        let fm = FileManager.default
        let folder = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CeuNaTerra", isDirectory: true)
            .appendingPathComponent("SF2", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let attributes = try fm.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = "\(url.path)|\(size)|\(Int(modified))|v2"
        return folder.appendingPathComponent(String(format: "%016llx", fnv1a(key)) + ".sf2")
    }

    private static func fnv1a(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }

    private static func le32(_ value: Int) -> Data {
        var x = UInt32(truncatingIfNeeded: value).littleEndian
        return withUnsafeBytes(of: &x) { Data($0) }
    }
}

// MARK: - Leitura/escrita de bytes (privadas deste arquivo)

private struct NormReader {
    let data: Data

    var count: Int { return data.count }

    func byte(_ offset: Int) -> Int {
        guard offset >= 0, offset < data.count else { return 0 }
        return Int(data[data.startIndex + offset])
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

    func bytes(_ start: Int, _ end: Int) -> [UInt8] {
        let a = max(0, min(start, data.count))
        let b = max(a, min(end, data.count))
        return [UInt8](data[(data.startIndex + a)..<(data.startIndex + b)])
    }
}

private func rdU16(_ b: [UInt8], _ o: Int) -> Int {
    guard o >= 0, o + 1 < b.count else { return 0 }
    return Int(b[o]) | (Int(b[o + 1]) << 8)
}

private func rdS16(_ b: [UInt8], _ o: Int) -> Int {
    let v = rdU16(b, o)
    return v >= 32768 ? v - 65536 : v
}

private func rdU32(_ b: [UInt8], _ o: Int) -> Int {
    guard o >= 0, o + 3 < b.count else { return 0 }
    return Int(b[o]) | (Int(b[o + 1]) << 8) | (Int(b[o + 2]) << 16) | (Int(b[o + 3]) << 24)
}

private func wrU16(_ b: inout [UInt8], _ o: Int, _ v: Int) {
    guard o >= 0, o + 1 < b.count else { return }
    let x = v & 0xFFFF
    b[o] = UInt8(x & 0xFF)
    b[o + 1] = UInt8((x >> 8) & 0xFF)
}

private func wrU32(_ b: inout [UInt8], _ o: Int, _ v: Int) {
    guard o >= 0, o + 3 < b.count else { return }
    let x = v & 0xFFFFFFFF
    b[o] = UInt8(x & 0xFF)
    b[o + 1] = UInt8((x >> 8) & 0xFF)
    b[o + 2] = UInt8((x >> 16) & 0xFF)
    b[o + 3] = UInt8((x >> 24) & 0xFF)
}

// MARK: - Nomes de sample

private func sampleNameBytes(_ header: [UInt8]) -> [UInt8] {
    var name: [UInt8] = []
    for i in 0..<min(20, header.count) {
        if header[i] == 0 { break }
        name.append(header[i])
    }
    return name
}

/// Troca o nome por "<12 primeiros caracteres>~<índice com 5 dígitos>" (cabe nos 20 bytes do campo).
private func setUniqueName(_ header: inout [UInt8], index: Int) {
    var name = Array(sampleNameBytes(header).prefix(12))
    name.append(UInt8(ascii: "~"))
    name.append(contentsOf: Array(String(format: "%05d", index % 100000).utf8))
    while name.count < 20 { name.append(0) }
    for i in 0..<20 { header[i] = name[i] }
}
