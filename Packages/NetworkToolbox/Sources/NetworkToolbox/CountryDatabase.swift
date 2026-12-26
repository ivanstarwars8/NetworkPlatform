import Foundation

/// Country-only lookup for a locally supplied GeoLite2 MMDB file. File layout:
/// https://maxmind.github.io/MaxMind-DB/ . No bundled database and no network requests.
public struct CountryDatabase: Sendable {
    public enum Failure: Error { case invalid, unsupported, size }
    public static let maxBytes = 128 * 1024 * 1024
    public let name: String
    public let version: Int
    public let timestamp: Date?
    private let nodes: Int
    private let width: Int
    private let data: Data
    private let records: Range<Int>

    public init(data: Data) throws {
        guard data.startIndex == 0, data.count <= Self.maxBytes else { throw Failure.size }
        let marker = Data([171, 205, 239]) + Data("MaxMind.com".utf8)
        let tail = max(0, data.count - 131072)..<data.count
        guard let meta = data.range(of: marker, options: .backwards, in: tail) else { throw Failure.invalid }
        var reader = Reader(data: data, region: meta.upperBound..<data.count)
        var start = meta.upperBound
        guard case let .map(fields) = try reader.read(&start),
              case let .number(nodes)? = fields["node_count"], nodes > 0,
              case let .number(bits)? = fields["record_size"], [24, 28, 32].contains(bits),
              case let .number(version)? = fields["ip_version"], [4, 6].contains(version),
              case let .string(name)? = fields["database_type"],
              fields["binary_format_major_version"]?.integer == 2,
              ["GeoLite2-Country", "GeoLite2-City", "GeoIP2-Country", "GeoIP2-City"].contains(name)
        else { throw Failure.unsupported }
        let tree = nodes * (bits / 4)
        guard tree + 16 <= meta.lowerBound, data[tree..<(tree + 16)].allSatisfy({ $0 == 0 })
        else { throw Failure.invalid }
        self.data = data
        self.name = name
        self.nodes = nodes
        self.width = bits / 4
        self.version = version
        self.records = (tree + 16)..<meta.lowerBound
        self.timestamp = fields["build_epoch"]?.integer.flatMap { value in
            (0...253402300799).contains(value) ? Date(timeIntervalSince1970: Double(value)) : nil
        }
    }

    /// Address in network byte order. IPv4 occupies the low 32 bits of an IPv6 tree.
    public func country(address: Data) throws -> String? {
        guard address.count == 4 || address.count == 16 else { throw Failure.invalid }
        if address.count == 16 && version == 4 { return nil }
        let bytes = Data(repeating: 0, count: version == 6 ? 16 - address.count : 0) + address
        var node = 0
        for bit in 0..<(bytes.count * 8) {
            let right = (bytes[bit / 8] >> (7 - bit % 8)) & 1 == 1
            let start = node * width
            let count = width / 2
            let offset = right ? start + width - count : start
            let high = width == 7 ? Int(right ? data[start + 3] & 15 : data[start + 3] >> 4) : 0
            node = data[offset..<(offset + count)].reduce(high) { $0 * 256 + Int($1) }
            if node == nodes { return nil }
            if node > nodes {
                var cursor = records.lowerBound + (node - nodes) - 16
                var reader = Reader(data: data, region: records)
                guard case let .map(fields) = try reader.read(&cursor) else { throw Failure.invalid }
                guard case let .map(country)? = fields["country"],
                      case let .string(code)? = country["iso_code"],
                      code.utf8.count == 2, code.utf8.allSatisfy({ (65...90).contains($0) })
                else { return nil }
                return code
            }
        }
        throw Failure.invalid
    }

    private enum Field {
        case number(Int), string(String), map([String: Field]), other
        var integer: Int? {
            if case let .number(value) = self { return value }
            return nil
        }
    }

    /// Bounds work per lookup, including repeated pointer references and nested maps.
    private struct Reader {
        let data: Data
        let region: Range<Int>
        var remaining = 4096
        var bytes = 262144

        func integer(_ index: inout Int, _ count: Int) throws -> Int {
            guard count <= 7, index >= region.lowerBound, index + count <= region.upperBound else { throw Failure.invalid }
            defer { index += count }
            return data[index..<(index + count)].reduce(0) { $0 * 256 + Int($1) }
        }

        mutating func read(_ index: inout Int, depth: Int = 0) throws -> Field {
            guard depth < 16, remaining > 0 else { throw Failure.invalid }
            remaining -= 1
            let control = try integer(&index, 1)
            var type = control >> 5
            if type == 0 { type = try integer(&index, 1) + 7 }
            if type == 1 {
                let count = 1 + ((control >> 3) & 3)
                let high = count == 4 ? 0 : (control & 7) << (8 * count)
                let low = try integer(&index, count)
                var target = region.lowerBound + high + low + [0, 0, 2048, 526336, 0][count]
                guard region.contains(target), data[target] >> 5 != 1 else { throw Failure.invalid }
                return try read(&target, depth: depth + 1)
            }
            var count = control & 31
            if count >= 29 { count = try [29, 285, 65821][count - 29] + integer(&index, count - 28) }
            switch type {
            case 7:
                guard count <= remaining / 2 else { throw Failure.invalid }
                var map: [String: Field] = [:]
                for _ in 0..<count {
                    guard case let .string(key) = try read(&index, depth: depth + 1), map[key] == nil
                    else { throw Failure.invalid }
                    map[key] = try read(&index, depth: depth + 1)
                }
                return .map(map)
            case 11:
                guard count <= remaining else { throw Failure.invalid }
                for _ in 0..<count { _ = try read(&index, depth: depth + 1) }
                return .other
            case 14: return .other
            case 5, 6, 9:
                if count <= 7 { return .number(try integer(&index, count)) }
            default: break
            }
            guard count <= bytes, index + count <= region.upperBound else { throw Failure.invalid }
            bytes -= count
            defer { index += count }
            if type == 2 {
                guard let text = String(data: data[index..<(index + count)], encoding: .utf8) else { throw Failure.invalid }
                return .string(text)
            }
            return .other
        }
    }
}
