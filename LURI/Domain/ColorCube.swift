import Foundation

/// A self-contained snapshot. No file access is needed when restoring or rendering.
package struct ColorCube: Codable, Equatable, Sendable {
    let size: Int
    let rgba: Data
    let minimum: [Float]
    let maximum: [Float]
    package let name: String

    enum Failure: Error { case invalid }

    @concurrent
    package static func read(_ url: URL) async throws -> Self {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let limit = 32 * 1024 * 1024
        guard let data = try file.read(upToCount: limit + 1), data.count <= limit,
              let text = String(data: data, encoding: .utf8) else { throw Failure.invalid }
        return try Self(text, name: url.lastPathComponent)
    }

    private static func valid(_ n: Float) -> Bool { n.isFinite && abs(n) <= 65504 }

    init(_ text: String, name: String) throws {
        var dimension = 0, samples = [Float]()
        var low: [Float]?, high: [Float]?
        for line in text.utf8.split(whereSeparator: { $0 == 10 || $0 == 13 }) {
            let row = String(decoding: line.prefix { $0 != 35 }, as: UTF8.self)
                .split(whereSeparator: \.isWhitespace)
            guard let first = row.first, first != "TITLE" else { continue }
            if first == "LUT_3D_SIZE" {
                guard dimension == 0, row.count == 2, let n = Int(row[1]), (2...65).contains(n)
                else { throw Failure.invalid }
                dimension = n
                samples.reserveCapacity(n*n*n*4)
                continue
            }
            let domain = first == "DOMAIN_MIN" || first == "DOMAIN_MAX"
            let values = row.dropFirst(domain ? 1 : 0)
            guard values.count == 3, let r = Float(values[values.startIndex]),
                  let g = Float(values[values.startIndex+1]), let b = Float(values[values.startIndex+2]),
                  Self.valid(r), Self.valid(g), Self.valid(b) else { throw Failure.invalid }
            if domain {
                guard samples.isEmpty else { throw Failure.invalid }
                if first == "DOMAIN_MIN", low == nil { low = [r,g,b] }
                else if first == "DOMAIN_MAX", high == nil { high = [r,g,b] }
                else { throw Failure.invalid }
            } else {
                guard samples.count < dimension*dimension*dimension*4 else { throw Failure.invalid }
                samples.append(r)
                samples.append(g)
                samples.append(b)
                samples.append(1)
            }
        }
        size = dimension
        rgba = samples.withUnsafeBytes { Data($0) }
        minimum = low ?? [0,0,0]
        maximum = high ?? [1,1,1]
        self.name = name
        try validateShape()
    }

    package init(from decoder: Swift.Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        size = try c.decode(Int.self, forKey: .size)
        rgba = try c.decode(Data.self, forKey: .rgba)
        minimum = try c.decode([Float].self, forKey: .minimum)
        maximum = try c.decode([Float].self, forKey: .maximum)
        name = try c.decode(String.self, forKey: .name)
        try validateShape()
        try validateSamples()
    }

    private func validateShape() throws {
        guard (2...65).contains(size), rgba.count == size*size*size*16,
              minimum.count == 3, maximum.count == 3,
              zip(minimum, maximum).allSatisfy({ Self.valid($0) && Self.valid($1) && $1-$0 >= 0.000001 })
        else { throw Failure.invalid }
    }

    // Imported text already checks each RGB sample and supplies opaque alpha.
    private func validateSamples() throws {
        try rgba.withUnsafeBytes { bytes in
            for offset in stride(from: 0, to: bytes.count, by: 4) {
                let value = bytes.loadUnaligned(fromByteOffset: offset, as: Float.self)
                guard offset % 16 == 12 ? value == 1 : Self.valid(value) else { throw Failure.invalid }
            }
        }
    }
}
