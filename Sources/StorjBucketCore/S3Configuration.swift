import Foundation

public struct S3Configuration: Sendable {
    public let endpoint: URL
    public let region: String
    public let bucket: String
    public let accessKey: String
    public let secretKey: String

    public init(
        endpoint: URL,
        region: String = "us-east-1",
        bucket: String,
        accessKey: String,
        secretKey: String
    ) throws {
        guard endpoint.scheme?.lowercased() == "https",
              endpoint.host != nil,
              endpoint.user == nil,
              endpoint.password == nil,
              endpoint.query == nil,
              endpoint.fragment == nil else {
            throw S3Error.invalidConfiguration
        }
        guard !bucket.isEmpty, !region.isEmpty, !accessKey.isEmpty, !secretKey.isEmpty else {
            throw S3Error.invalidConfiguration
        }

        self.endpoint = endpoint
        self.region = region
        self.bucket = bucket
        self.accessKey = accessKey
        self.secretKey = secretKey
    }
}

public struct S3Object: Identifiable, Sendable, Equatable {
    public let key: String
    public let size: Int64
    public let lastModified: String

    public var id: String { key }

    public init(key: String, size: Int64, lastModified: String) {
        self.key = key
        self.size = size
        self.lastModified = lastModified
    }
}

public enum S3Error: LocalizedError {
    case invalidConfiguration
    case invalidObjectKey
    case invalidResponse
    case httpStatus(Int, String)

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration:
            "Enter a valid HTTPS endpoint, bucket, region, access key, and secret key."
        case .invalidObjectKey:
            "The object key is not a safe relative file path."
        case .invalidResponse:
            "The storage service returned an invalid response."
        case let .httpStatus(status, detail):
            "S3 request failed (\(status)): \(detail)"
        }
    }
}
