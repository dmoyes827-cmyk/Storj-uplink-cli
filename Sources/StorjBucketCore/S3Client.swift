import Crypto
import Foundation
import FoundationXML
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct S3Client: Sendable {
    private let configuration: S3Configuration
    private let session: URLSession

    public init(configuration: S3Configuration, session: URLSession = .shared) {
        self.configuration = configuration
        self.session = session
    }

    public func listObjects(prefix: String = "") async throws -> [S3Object] {
        var objects: [S3Object] = []
        var continuationToken: String?
        var seenTokens = Set<String>()

        repeat {
            var query = [("list-type", "2"), ("prefix", prefix)]
            if let continuationToken {
                query.append(("continuation-token", continuationToken))
            }
            let response = try await data(for: signedRequest(query: query))
            let parser = ObjectListParser()
            let xmlParser = XMLParser(data: response)
            xmlParser.delegate = parser
            guard xmlParser.parse() else {
                throw S3Error.invalidResponse
            }
            objects.append(contentsOf: parser.objects)
            guard parser.isTruncated else { break }
            guard let nextToken = parser.continuationToken,
                  !nextToken.isEmpty,
                  seenTokens.insert(nextToken).inserted else {
                throw S3Error.invalidResponse
            }
            continuationToken = nextToken
        }
        while true
        return objects
    }

    @discardableResult
    public func download(_ object: S3Object, to directory: URL) async throws -> URL {
        let destination = try Self.destination(for: object.key, in: directory)
        try Self.rejectSymlinkComponents(for: destination, under: directory)
        let request = try signedRequest(objectKey: object.key)
        let (temporaryURL, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        guard let httpResponse = response as? HTTPURLResponse else {
            throw S3Error.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            let handle = try FileHandle(forReadingFrom: temporaryURL)
            let detailData = (try? handle.read(upToCount: 512)) ?? nil
            try? handle.close()
            let detail = detailData.flatMap { String(data: $0, encoding: .utf8) } ?? "Unexpected response"
            throw S3Error.httpStatus(httpResponse.statusCode, detail)
        }
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Self.rejectSymlinkComponents(for: destination, under: directory)
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporaryURL)
        } else {
            try FileManager.default.moveItem(at: temporaryURL, to: destination)
        }
        return destination
    }

    static func rejectSymlinkComponents(for destination: URL, under directory: URL) throws {
        let root = directory.standardizedFileURL
        let relativePath = destination.path.dropFirst(root.path.count + 1)
        var current = root
        for component in relativePath.split(separator: "/") {
            current.appendPathComponent(String(component))
            if let attributes = try? FileManager.default.attributesOfItem(atPath: current.path),
               attributes[.type] as? FileAttributeType == .typeSymbolicLink {
                throw S3Error.invalidObjectKey
            }
        }
    }

    static func encodedPath(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false)
            .map { encodeComponent(String($0)) }
            .joined(separator: "/")
    }

    static func canonicalQuery(_ items: [(String, String)]) -> String {
        var encodedItems: [(name: String, value: String)] = []
        for item in items {
            encodedItems.append((encodeComponent(item.0), encodeComponent(item.1)))
        }
        encodedItems.sort { left, right in
            left.name == right.name ? left.value < right.value : left.name < right.name
        }
        return encodedItems.map { $0.name + "=" + $0.value }.joined(separator: "&")
    }

    static func destination(for key: String, in directory: URL) throws -> URL {
        let components = key.split(separator: "/", omittingEmptySubsequences: false)
        guard !key.isEmpty,
              !key.hasPrefix("/"),
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw S3Error.invalidObjectKey
        }
        let destination = components.reduce(directory) {
            $0.appendingPathComponent(String($1), isDirectory: false)
        }.standardizedFileURL
        let root = directory.standardizedFileURL.path
        guard destination.path.hasPrefix(root + "/") else {
            throw S3Error.invalidObjectKey
        }
        return destination
    }

    private func data(for request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw S3Error.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            let detail = String(data: data.prefix(512), encoding: .utf8) ?? "Unexpected response"
            throw S3Error.httpStatus(httpResponse.statusCode, detail)
        }
        return data
    }

    private func signedRequest(
        objectKey: String? = nil,
        query: [(String, String)] = []
    ) throws -> URLRequest {
        guard var urlComponents = URLComponents(url: configuration.endpoint, resolvingAgainstBaseURL: false) else {
            throw S3Error.invalidConfiguration
        }

        let bucketPath = Self.encodedPath(configuration.bucket)
        let objectPath = objectKey.map { "/" + Self.encodedPath($0) } ?? ""
        let basePath = urlComponents.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        urlComponents.percentEncodedPath = "/" + [basePath, bucketPath + objectPath]
            .filter { !$0.isEmpty }
            .joined(separator: "/")
        let canonicalQuery = Self.canonicalQuery(query)
        urlComponents.percentEncodedQuery = canonicalQuery.isEmpty ? nil : canonicalQuery
        guard let url = urlComponents.url, let host = url.host else {
            throw S3Error.invalidConfiguration
        }
        let authority = if let port = urlComponents.port, port != 443 {
            "\(host):\(port)"
        } else {
            host
        }

        let now = Date()
        let timestamp = Self.timestamp(now)
        let date = String(timestamp.prefix(8))
        let payloadHash = Data(SHA256.hash(data: Data())).hexString
        let signedHeaders = "host;x-amz-content-sha256;x-amz-date"
        let canonicalHeaders =
            "host:\(authority)\n" +
            "x-amz-content-sha256:\(payloadHash)\n" +
            "x-amz-date:\(timestamp)\n"
        let canonicalRequest = [
            "GET",
            urlComponents.percentEncodedPath,
            canonicalQuery,
            canonicalHeaders,
            signedHeaders,
            payloadHash
        ].joined(separator: "\n")
        let scope = "\(date)/\(configuration.region)/s3/aws4_request"
        let stringToSign = [
            "AWS4-HMAC-SHA256",
            timestamp,
            scope,
            Data(SHA256.hash(data: Data(canonicalRequest.utf8))).hexString
        ].joined(separator: "\n")
        let signature = Self.hmac(
            key: Self.signingKey(secret: configuration.secretKey, date: date, region: configuration.region),
            message: Data(stringToSign.utf8)
        ).hexString

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(payloadHash, forHTTPHeaderField: "x-amz-content-sha256")
        request.setValue(timestamp, forHTTPHeaderField: "x-amz-date")
        request.setValue(
            "AWS4-HMAC-SHA256 Credential=\(configuration.accessKey)/\(scope), SignedHeaders=\(signedHeaders), Signature=\(signature)",
            forHTTPHeaderField: "Authorization"
        )
        return request
    }

    private static func encodeComponent(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date)
    }

    private static func signingKey(secret: String, date: String, region: String) -> Data {
        let dateKey = hmac(key: Data(("AWS4" + secret).utf8), message: Data(date.utf8))
        let regionKey = hmac(key: dateKey, message: Data(region.utf8))
        let serviceKey = hmac(key: regionKey, message: Data("s3".utf8))
        return hmac(key: serviceKey, message: Data("aws4_request".utf8))
    }

    private static func hmac(key: Data, message: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key)))
    }
}

final class ObjectListParser: NSObject, XMLParserDelegate {
    private(set) var objects: [S3Object] = []
    private(set) var isTruncated = false
    private(set) var continuationToken: String?
    private var element = ""
    private var key = ""
    private var size = ""
    private var lastModified = ""
    private var inContents = false
    private var truncatedText = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        element = elementName
        if elementName == "Contents" {
            inContents = true
            key = ""
            size = ""
            lastModified = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        switch element {
        case "Key" where inContents: key += string
        case "Size" where inContents: size += string
        case "LastModified" where inContents: lastModified += string
        case "IsTruncated": truncatedText += string
        case "NextContinuationToken": continuationToken = (continuationToken ?? "") + string
        default: break
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if elementName == "IsTruncated" {
            isTruncated = truncatedText.trimmingCharacters(in: .whitespacesAndNewlines) == "true"
            truncatedText = ""
        }
        if elementName == "Contents" {
            if let parsedSize = Int64(size), !key.isEmpty, !key.hasSuffix("/") {
                objects.append(S3Object(key: key, size: parsedSize, lastModified: lastModified))
            }
            inContents = false
        }
        element = ""
    }
}

private extension Data {
    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}
