import Foundation
import ProfileLibrary
import XCTest

final class ScopeProviderLinkTests: XCTestCase {
    private let prefix = "gobullscope://import?url="

    private func wrap(_ text: String) throws -> String {
        prefix + (try XCTUnwrap(text.addingPercentEncoding(withAllowedCharacters: .alphanumerics)))
    }

    func testDocumentedLinkAndExactRoundTrip() throws {
        let subscription = try XCTUnwrap(URL(string: "https://sub.example.org/feed?a=1&b=2"))
        let literal = prefix + "https%3A%2F%2Fsub.example.org%2Ffeed%3Fa%3D1%26b%3D2"
        XCTAssertEqual(try ScopeProviderLink.make(subscription).absoluteString, literal)
        XCTAssertEqual(try ScopeProviderLink.parse(literal), subscription)
        for text in ["https://sub.example.org:8443/path%2Ftoken?x=a+b&url=%23value&x=b%20c",
                     "https://[2001:db8::1]:443/api", "https://192.0.2.1/sub", "https://xn--e1afmkfd.xn--p1ai/",
                     "https://a.example/sub/%D1%82%D0%B5%D1%81%D1%82"] {
            let input = try XCTUnwrap(URL(string: text))
            let link = try ScopeProviderLink.make(input)
            XCTAssertEqual(try ScopeProviderLink.parse(link).absoluteString, text)
            XCTAssertEqual(try ScopeProviderLink.parse(link.absoluteString).absoluteString, text)
        }
    }

    func testRejectsUntrustedEnvelope() throws {
        let value = "https%3A%2F%2Fsub.example.org%2Ffeed"
        let valid = prefix + value
        for bad in ["", prefix, valid + "&url=" + value, valid + "&name=1", valid + "#", valid + "#foo",
                    valid + "&", valid + ";a=b", valid + "\r\n", prefix + "https://sub.example.org/feed",
                    prefix + "%", prefix + "%ZZ", prefix + "%FF", prefix + "https%253A%252F%252Fa.example",
                    "gobullscope://name@import?url=", "https://import?url=" + value,
                    "gobullscope://import/?url=" + value, "gobullscope://import:80?url=" + value,
                    "gobullscope://x@import?url=" + value, "gobullscope://import?%75rl=" + value,
                    "gobullscope://import?x=1&url=" + value, "gobullscope://other?url=" + value] {
            XCTAssertThrowsError(try ScopeProviderLink.parse(bad))
        }
    }

    func testMalformedSubscriptionsNeverLeakInput() throws {
        for text in ["http://sub.example.org/", "ss://example.org", "file:///local", "https:/path", "https://",
                     "https://@example.org/", "https://user:secret@example.org/", "https://x%40y.example/",
                     "https:///empty", "https://:443/", "https://example.org:0/", "https://example.org:65536/",
                     "https://example.org:bad", "https://example.org:", "https://[bogus]/", "https://127.1/",
                     "https://300.0.0.1/", "https://example..org", "https://-host.example/", "https://x_y.org",
                     "https://example.org/#secret", "https://example.org/#", "https://example.org/secret%0D",
                     "https://example.org/x y", "https://example.org%2Fa", "https://example.org/\\path",
                     "https://example.org/%zz", "https://example.org/" + String(repeating: "a", count: 8192)] {
            let link = try wrap(text)
            XCTAssertThrowsError(try ScopeProviderLink.parse(link)) { error in
                XCTAssertFalse(String(describing: error).contains("secret"))
            }
        }
        let invalid = try XCTUnwrap(URL(string: "https://u:secret@example.org/s"))
        XCTAssertThrowsError(try ScopeProviderLink.make(invalid))
    }
}
