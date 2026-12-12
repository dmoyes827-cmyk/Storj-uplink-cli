import Foundation
import XCTest
@testable import StorjBucketCore

final class S3ClientTests: XCTestCase {
    func testPathEncodingPreservesSeparatorsAndEscapesUnsafeCharacters() {
        XCTAssertEqual(S3Client.encodedPath("src/My File.swift"), "src/My%20File.swift")
    }

    func testCanonicalQuerySortsAndEncodesParameters() {
        XCTAssertEqual(
            S3Client.canonicalQuery([("prefix", "src/My File.swift"), ("list-type", "2")]),
            "list-type=2&prefix=src%2FMy%20File.swift"
        )
    }

    func testDestinationPreservesSafeRelativeKey() throws {
        let root = URL(fileURLWithPath: "/tmp/downloads", isDirectory: true)
        XCTAssertEqual(
            try S3Client.destination(for: "src/main.swift", in: root).path,
            "/tmp/downloads/src/main.swift"
        )
    }

    func testDestinationRejectsTraversalAndAbsoluteKeys() {
        let root = URL(fileURLWithPath: "/tmp/downloads", isDirectory: true)
        XCTAssertThrowsError(try S3Client.destination(for: "../outside.swift", in: root))
        XCTAssertThrowsError(try S3Client.destination(for: "/outside.swift", in: root))
    }

    func testConfigurationRequiresHTTPS() {
        XCTAssertThrowsError(
            try S3Configuration(
                endpoint: URL(string: "http://example.com")!,
                bucket: "source",
                accessKey: "access",
                secretKey: "secret"
            )
        )
    }
}
