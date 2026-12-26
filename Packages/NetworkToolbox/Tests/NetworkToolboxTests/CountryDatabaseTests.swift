import Foundation
import XCTest
import NetworkToolbox

final class CountryDatabaseTests: XCTestCase {
    // One node. The zero branch points to a nested country record, the one branch has no match.
    private func sample(width: UInt8, version: UInt8, pointer: Bool = false) -> Data {
        func string(_ s: String) -> [UInt8] { [64 + UInt8(s.utf8.count)] + Array(s.utf8) }
        var bytes: [UInt8] = width == 32 ? [0, 0, 0, 17, 0, 0, 0, 1] :
            width == 28 ? [0, 0, 17, 0, 0, 0, 1] : [0, 0, 17, 0, 0, 1]
        bytes += [UInt8](repeating: 0, count: 16)
        bytes += [225] + string("country") + [225] + string("iso_code")
        if pointer { bytes += [32, 21] }
        bytes += string("DE")
        bytes += [171, 205, 239] + Array("MaxMind.com".utf8) + [229]
        bytes += string("node_count") + [193, 1]
        bytes += string("record_size") + [161, width]
        bytes += string("ip_version") + [161, version]
        bytes += string("database_type") + string("GeoLite2-Country")
        bytes += string("binary_format_major_version") + [161, 2]
        return Data(bytes)
    }

    func testTreeWidthsAndAddressFamilies() throws {
        for width: UInt8 in [24, 28, 32] {
            for version: UInt8 in [4, 6] {
                let db = try CountryDatabase(data: sample(width: width, version: version, pointer: true))
                XCTAssertEqual(try db.country(address: Data([10, 0, 0, 1])), "DE")
                XCTAssertEqual(try db.country(address: Data([192, 0, 2, 1])), version == 6 ? "DE" : nil)
                XCTAssertNil(try db.country(address: Data(repeating: 255, count: 16)))
            }
        }
    }

    func testBadDatabase() throws {
        var data = sample(width: 24, version: 4)
        XCTAssertThrowsError(try CountryDatabase(data: data.dropLast()))
        data[0] = 255
        let db = try CountryDatabase(data: data)
        XCTAssertThrowsError(try db.country(address: Data([10, 0, 0, 1])))
        XCTAssertThrowsError(try db.country(address: Data()))
    }
}
