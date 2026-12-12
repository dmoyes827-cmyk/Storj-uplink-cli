import Foundation
import FoundationXML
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

    func testDownloadDestinationRejectsSymlinkedDirectories() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let outside = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: outside, withIntermediateDirectories: true)
        defer {
            try? fileManager.removeItem(at: root)
            try? fileManager.removeItem(at: outside)
        }
        try fileManager.createSymbolicLink(
            at: root.appendingPathComponent("linked"),
            withDestinationURL: outside
        )

        let destination = try S3Client.destination(for: "linked/source.swift", in: root)
        XCTAssertThrowsError(try S3Client.rejectSymlinkComponents(for: destination, under: root))
    }

    func testListParserReadsPageTokenAndSkipsFolderMarkers() {
        let xml = """
        <ListBucketResult>
          <IsTruncated>true</IsTruncated>
          <NextContinuationToken>next&amp;page</NextContinuationToken>
          <Contents><Key>src/main.swift</Key><Size>42</Size><LastModified>2026-01-01T00:00:00Z</LastModified></Contents>
          <Contents><Key>src/</Key><Size>0</Size><LastModified>2026-01-01T00:00:00Z</LastModified></Contents>
        </ListBucketResult>
        """
        let parser = ObjectListParser()
        let xmlParser = XMLParser(data: Data(xml.utf8))
        xmlParser.delegate = parser

        XCTAssertTrue(xmlParser.parse())
        XCTAssertTrue(parser.isTruncated)
        XCTAssertEqual(parser.continuationToken, "next&page")
        XCTAssertEqual(parser.objects, [S3Object(key: "src/main.swift", size: 42, lastModified: "2026-01-01T00:00:00Z")])
    }

    func testListParserAccumulatesTruncatedFlagCallbacks() {
        let xmlParser = XMLParser(data: Data())
        let parser = ObjectListParser()
        parser.parser(xmlParser, didStartElement: "IsTruncated", namespaceURI: nil, qualifiedName: nil)
        parser.parser(xmlParser, foundCharacters: "tr")
        parser.parser(xmlParser, foundCharacters: "ue")
        parser.parser(xmlParser, didEndElement: "IsTruncated", namespaceURI: nil, qualifiedName: nil)

        XCTAssertTrue(parser.isTruncated)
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
