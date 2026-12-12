# Storj Bucket Browser

A SwiftUI app for macOS and iOS that lists objects in a Storj S3-compatible bucket and downloads source files into the app's `Documents/Storj Downloads` directory.

## Requirements

- macOS 14 or iOS 17+
- Xcode with Swift 6 support
- A Storj S3-compatible gateway endpoint, bucket name, region, access key, and secret key

Storj Access Grants and satellite addresses are used with Storj Uplink, not as S3 credentials. This app connects to the S3-compatible gateway (the default endpoint is `https://gateway.storjshare.io`) using S3 access and secret keys. The region defaults to `us-east-1`; change it if your gateway setup requires another region.

## Run

Open the package in Xcode and run the `StorjBucketBrowser` executable on macOS or an iOS simulator/device. Enter the endpoint, region, bucket, access key, and secret key, then select **Connect and list objects**. Optionally enter a key prefix to narrow the listing. Select **Download** next to a file to save it under the app's documents directory while preserving its bucket path.

Credentials are kept in app memory only and are not persisted. Downloaded files are not built or executed by the app.

## Test

Run `swift test` from the package directory.
