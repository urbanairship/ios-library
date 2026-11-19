/* Copyright Airship and Contributors */

public import Foundation
@_spi(AirshipInternal) import AirshipBasement

/// - NOTE: For internal use only. :nodoc:
/// Download task wrapper used for testing the default asset downloader.
/// The file passed to `completion` is only valid until it returns.
@_spi(AirshipInternal)
public protocol AssetDownloaderSession: Sendable {
    func autoResumingDownloadTask(with url: URL, completion: @Sendable @escaping (URL?, URLResponse?, (any Error)?) -> Void) -> any AirshipCancellable
}

/// - NOTE: For internal use only. :nodoc:
@_spi(AirshipInternal)
extension URLSession: AssetDownloaderSession {
    public func autoResumingDownloadTask(with url: URL, completion: @Sendable @escaping (URL?, URLResponse?, (any Error)?) -> Void) -> any AirshipCancellable {
        let task = self.downloadTask(with: url, completionHandler: { location, response, error in
            completion(location, response, error)
        })
        task.resume()
        return CancellableValueHolder(value: task) { task in
            task.cancel()
        }
    }
}

/// - NOTE: For internal use only. :nodoc:
@_spi(AirshipInternal)
public struct DefaultAssetDownloader: AssetDownloader, Sendable {
    public var session: any AssetDownloaderSession

    public init(session: any AssetDownloaderSession = URLSession.airshipSecureSession) {
        self.session = session
    }

    public func downloadAsset(remoteURL: URL) async throws -> URL {
        let cancellable = CancellableValueHolder<any AirshipCancellable>() { cancellable in
            cancellable.cancel()
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                cancellable.value = session.autoResumingDownloadTask(with: remoteURL) { location, response, error in
                    if let error = error {
                        continuation.resume(throwing: error)
                        return
                    }

                    if let httpResponse = response as? HTTPURLResponse,
                       !(200..<300).contains(httpResponse.statusCode) {
                        continuation.resume(
                            throwing: AirshipErrors.error(
                                "Asset download failed for \(remoteURL) with status \(httpResponse.statusCode)"
                            )
                        )
                        return
                    }

                    guard let location = location else {
                        continuation.resume(throwing: URLError(.badServerResponse))
                        return
                    }

                    do {
                        // The session deletes `location` once this returns, so move it now
                        let tempDirectory = FileManager.default.temporaryDirectory
                        let tempFileURL = tempDirectory.appendingPathComponent(UUID().uuidString + remoteURL.lastPathComponent)
                        try FileManager.default.moveItem(at: location, to: tempFileURL)
                        continuation.resume(returning: tempFileURL)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            cancellable.cancel()
        }
    }
}
