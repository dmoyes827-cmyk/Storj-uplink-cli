#if canImport(SwiftUI)
import Observation
import SwiftUI
import StorjBucketCore

@main
struct StorjBucketBrowserApp: App {
    var body: some Scene {
        WindowGroup {
            BucketBrowserView()
        }
    }
}

@MainActor
@Observable
final class BucketBrowserModel {
    var endpoint = "https://gateway.storjshare.io"
    var region = "us-east-1"
    var bucket = ""
    var accessKey = ""
    var secretKey = ""
    var prefix = ""
    var objects: [S3Object] = []
    var message: String?
    var isLoading = false

    func refresh() async {
        guard let endpointURL = URL(string: endpoint) else {
            message = "Enter a valid endpoint URL."
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let configuration = try S3Configuration(
                endpoint: endpointURL,
                region: region,
                bucket: bucket,
                accessKey: accessKey,
                secretKey: secretKey
            )
            objects = try await S3Client(configuration: configuration).listObjects(prefix: prefix)
            message = nil
        } catch {
            message = error.localizedDescription
        }
    }

    func download(_ object: S3Object) async {
        do {
            guard let endpointURL = URL(string: endpoint) else {
                throw S3Error.invalidConfiguration
            }
            let configuration = try S3Configuration(
                endpoint: endpointURL,
                region: region,
                bucket: bucket,
                accessKey: accessKey,
                secretKey: secretKey
            )
            let directory = try FileManager.default.url(
                for: .documentDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            ).appendingPathComponent("Storj Downloads", isDirectory: true)
            let fileURL = try await S3Client(configuration: configuration).download(object, to: directory)
            message = "Downloaded to \(fileURL.path)"
        } catch {
            message = error.localizedDescription
        }
    }
}

struct BucketBrowserView: View {
    @State private var model = BucketBrowserModel()

    var body: some View {
        NavigationStack {
            Form {
                Section("S3 connection") {
                    TextField("Endpoint URL", text: $model.endpoint)
                        .connectionTextEntry()
                    TextField("Region", text: $model.region)
                        .connectionTextEntry()
                    TextField("Bucket", text: $model.bucket)
                        .connectionTextEntry()
                    TextField("Access key", text: $model.accessKey)
                        .connectionTextEntry()
                    SecureField("Secret key", text: $model.secretKey)
                        .connectionTextEntry()
                    TextField("Key prefix (optional)", text: $model.prefix)
                        .connectionTextEntry()
                    Button {
                        Task { await model.refresh() }
                    } label: {
                        if model.isLoading {
                            ProgressView()
                        } else {
                            Text("Connect and list objects")
                        }
                    }
                    .disabled(model.isLoading)
                }

                if let message = model.message {
                    Section {
                        Text(message)
                            .textSelection(.enabled)
                    }
                }

                Section("Bucket objects") {
                    if model.objects.isEmpty {
                        Text("Connect to a bucket to list its objects.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.objects) { object in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(object.key)
                                    .textSelection(.enabled)
                                Text(ByteCountFormatter.string(fromByteCount: object.size, countStyle: .file))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Download") {
                                Task { await model.download(object) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Storj Bucket Browser")
        }
    }
}

private extension View {
    @ViewBuilder
    func connectionTextEntry() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        #else
        autocorrectionDisabled()
        #endif
    }
}
#else
import Foundation

@main
enum StorjBucketBrowserApp {
    static func main() {
        print("StorjBucketBrowser requires macOS or iOS with SwiftUI.")
    }
}
#endif
