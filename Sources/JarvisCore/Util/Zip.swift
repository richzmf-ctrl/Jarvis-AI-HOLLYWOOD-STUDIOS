import Foundation

public enum ZipError: Error, Equatable { case notAZip, unsupportedCompression(UInt16), corrupt(String), entryNotFound(String) }

/// Minimal read-only ZIP archive reader (store + deflate) for EPUB and DOCX import.
public struct ZipArchive {
    public struct Entry { public let name: String; let method: UInt16; let compressedSize: Int; let uncompressedSize: Int; let localHeaderOffset: Int }
    public let data: [UInt8]
    public let entries: [Entry]

    public init(data: Data) throws {
        let bytes = [UInt8](data)
        self.data = bytes
        guard bytes.count >= 22 else { throw ZipError.notAZip }
        // Find End Of Central Directory record.
        var eocd = -1
        var i = bytes.count - 22
        let lower = max(0, bytes.count - 22 - 65535)
        while i >= lower {
            if bytes[i] == 0x50 && bytes[i+1] == 0x4b && bytes[i+2] == 0x05 && bytes[i+3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.notAZip }
        func u16(_ o: Int) -> Int { Int(bytes[o]) | Int(bytes[o+1]) << 8 }
        func u32(_ o: Int) -> Int { Int(bytes[o]) | Int(bytes[o+1]) << 8 | Int(bytes[o+2]) << 16 | Int(bytes[o+3]) << 24 }
        let count = u16(eocd + 10)
        var p = u32(eocd + 16)
        var list: [Entry] = []
        for _ in 0..<count {
            guard p + 46 <= bytes.count, u32(p) == 0x02014b50 else { throw ZipError.corrupt("central directory") }
            let method = UInt16(u16(p + 10))
            let csize = u32(p + 20), usize = u32(p + 24)
            let nlen = u16(p + 28), elen = u16(p + 30), clen = u16(p + 32)
            let off = u32(p + 42)
            guard p + 46 + nlen <= bytes.count else { throw ZipError.corrupt("name") }
            let name = String(decoding: bytes[(p + 46)..<(p + 46 + nlen)], as: UTF8.self)
            list.append(Entry(name: name, method: method, compressedSize: csize, uncompressedSize: usize, localHeaderOffset: off))
            p += 46 + nlen + elen + clen
        }
        entries = list
    }

    public func extract(_ name: String) throws -> Data {
        guard let e = entries.first(where: { $0.name == name }) else { throw ZipError.entryNotFound(name) }
        return try extract(e)
    }

    public func extract(_ e: Entry) throws -> Data {
        let o = e.localHeaderOffset
        guard o + 30 <= data.count else { throw ZipError.corrupt("local header") }
        let nlen = Int(data[o+26]) | Int(data[o+27]) << 8
        let elen = Int(data[o+28]) | Int(data[o+29]) << 8
        let start = o + 30 + nlen + elen
        guard start + e.compressedSize <= data.count else { throw ZipError.corrupt("entry bounds") }
        let slice = Array(data[start..<(start + e.compressedSize)])
        switch e.method {
        case 0: return Data(slice)
        case 8: return Data(try Inflate.decompress(slice, expectedSize: e.uncompressedSize))
        default: throw ZipError.unsupportedCompression(e.method)
        }
    }
}

/// Raw DEFLATE (RFC 1951) decoder.
public enum Inflate {
    struct BitReader {
        let b: [UInt8]; var pos = 0; var bit = 0
        mutating func bits(_ n: Int) throws -> Int {
            var v = 0
            for i in 0..<n {
                guard pos < b.count else { throw ZipError.corrupt("deflate eof") }
                v |= Int((b[pos] >> UInt8(bit)) & 1) << i
                bit += 1; if bit == 8 { bit = 0; pos += 1 }
            }
            return v
        }
        mutating func alignByte() { if bit != 0 { bit = 0; pos += 1 } }
    }

    struct Huffman {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int] = []
        init(lengths: [Int]) {
            for l in lengths { counts[l] += 1 }
            counts[0] = 0
            var offs = [Int](repeating: 0, count: 16)
            for i in 1..<16 { offs[i] = offs[i-1] + counts[i-1] }
            symbols = [Int](repeating: 0, count: lengths.count)
            for (s, l) in lengths.enumerated() where l != 0 { symbols[offs[l]] = s; offs[l] += 1 }
        }
        func decode(_ r: inout BitReader) throws -> Int {
            var code = 0, first = 0, index = 0
            for len in 1..<16 {
                code |= try r.bits(1)
                let count = counts[len]
                if code - count < first { return symbols[index + (code - first)] }
                index += count; first += count; first <<= 1; code <<= 1
            }
            throw ZipError.corrupt("bad huffman code")
        }
    }

    static let lbase = [3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258]
    static let lext = [0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0]
    static let dbase = [1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577]
    static let dext = [0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13]

    public static func decompress(_ input: [UInt8], expectedSize: Int = 0) throws -> [UInt8] {
        var r = BitReader(b: input)
        var out: [UInt8] = []; out.reserveCapacity(expectedSize)
        var final = 0
        repeat {
            final = try r.bits(1)
            let type = try r.bits(2)
            switch type {
            case 0:
                r.alignByte()
                guard r.pos + 4 <= input.count else { throw ZipError.corrupt("stored header") }
                let len = Int(input[r.pos]) | Int(input[r.pos+1]) << 8
                r.pos += 4
                guard r.pos + len <= input.count else { throw ZipError.corrupt("stored len") }
                out.append(contentsOf: input[r.pos..<(r.pos + len)]); r.pos += len
            case 1:
                var ll = [Int](repeating: 8, count: 288)
                for i in 144..<256 { ll[i] = 9 }; for i in 256..<280 { ll[i] = 7 }
                try inflateBlock(&r, &out, Huffman(lengths: ll), Huffman(lengths: [Int](repeating: 5, count: 30)))
            case 2:
                let hlit = try r.bits(5) + 257, hdist = try r.bits(5) + 1, hclen = try r.bits(4) + 4
                let order = [16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15]
                var cl = [Int](repeating: 0, count: 19)
                for i in 0..<hclen { cl[order[i]] = try r.bits(3) }
                let clh = Huffman(lengths: cl)
                var lens: [Int] = []
                while lens.count < hlit + hdist {
                    let sym = try clh.decode(&r)
                    switch sym {
                    case 0..<16: lens.append(sym)
                    case 16:
                        guard let prev = lens.last else { throw ZipError.corrupt("repeat") }
                        lens += [Int](repeating: prev, count: 3 + (try r.bits(2)))
                    case 17: lens += [Int](repeating: 0, count: 3 + (try r.bits(3)))
                    default: lens += [Int](repeating: 0, count: 11 + (try r.bits(7)))
                    }
                }
                try inflateBlock(&r, &out, Huffman(lengths: Array(lens[0..<hlit])), Huffman(lengths: Array(lens[hlit..<(hlit + hdist)])))
            default: throw ZipError.corrupt("block type")
            }
        } while final == 0
        return out
    }

    static func inflateBlock(_ r: inout BitReader, _ out: inout [UInt8], _ lit: Huffman, _ dist: Huffman) throws {
        while true {
            let sym = try lit.decode(&r)
            if sym < 256 { out.append(UInt8(sym)) }
            else if sym == 256 { return }
            else {
                let li = sym - 257
                guard li < lbase.count else { throw ZipError.corrupt("length") }
                let len = lbase[li] + (try r.bits(lext[li]))
                let di = try dist.decode(&r)
                guard di < dbase.count else { throw ZipError.corrupt("dist") }
                let d = dbase[di] + (try r.bits(dext[di]))
                guard d <= out.count else { throw ZipError.corrupt("distance too far") }
                let start = out.count - d
                for i in 0..<len { out.append(out[start + i]) }
            }
        }
    }
}
