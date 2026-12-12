import Crypto
import Foundation
import FoundationXML

public struct S3Client: Sendable {
    private let configuration: S3Configuration
    private let session: URLSession

    public init(configuration: S3Configuration, session: URLSession = .shared) {
        self.configuration = configuration
        self.session = session
    }

    public func listObjects(prefix: String = "") async throws -> [S3Object] {
        let response = try await request(query: [("list-type", "2"), ("prefix", prefix)])
        let parser = ObjectListParser()
        let xmlParser = XMLParser(data: response)
        xmlParser.delegate = parser
        guard xmlParser.parse() else {
            throw S3Error.invalidResponse
        }
        return parser.objects
    }

    @discardableResult
    public func download(_ object: S3Object, to directory: URL) async throws -> URL {
        let destination = try Self.destination(for: object.key, in: directory)
        let response = try await request(objectKey: object.key)
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try response.write(to: destination, options: .atomic)
        return destination
    }

    static func encodedPath(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false)
            .map { encodeComponent(String($0)) }
            .joined(separator: "/")
    }

    static func canonicalQuery(_ items: [(String, String)]) -> String {
        items
            .map { (encodeComponent($0.0), encodeComponent($0.1)) }
            .sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }
            .map { "\($0.0)=\($0.1)" }
            .joined(separator: "&")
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

    private func request(
        objectKey: String? = nil,
        query: [(String, String)] = []
    ) async throws -> Data {
        var components = URLComponents(url: configuration.endpoint, resolvingAgainstBaseURL: false)
        guard var urlComponents = components else {
            throw S3Error.invalidConfiguration
        }

        let bucketPath = Self.encodedPath(configuration.bucket)
        let objectPath = objectKey.map { "/" + Self.encodedPath($0) } ?? ""
        urlComponents.percentEncodedPath =
            urlComponents.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                .map { "/" + $0 }
                .joined()
                + "/" + bucketPath + objectPath
        let canonicalQuery = Self.canonicalQuery(query)
        urlComponents.percentEncodedQuery = canonicalQuery.isEmpty ? nil : canonicalQuery
        guard let url = urlComponents.url, let host = url.host else {
            throw S3Error.invalidConfiguration
        }

        let now = Date()
        let timestamp = Self.timestamp(now)
        let date = String(timestamp.prefix(8))
        let payloadHash = SHA256.hash(data: Data()).hexString
        let signedHeaders = "host;x-amz-content-sha256;x-amz-date"
        let canonicalHeaders =
            "host:\(host)\n" +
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
            SHA256.hash(data: Data(canonicalRequest.utf8)).hexString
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

private final class ObjectListParser: NSObject, XMLParserDelegate {
    private(set) var objects: [S3Object] = []
    private var element = ""
    private var key = ""
    private var size = ""
    private var lastModified = ""
    private var inContents = false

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
        guard inContents else { return }
        switch element {
        case "Key": key += string
        case "Size": size += string
        case "LastModified": lastModified += string
        default: break
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if elementName == "Contents" {
            if let parsedSize = Int64(size), !key.isEmpty {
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
