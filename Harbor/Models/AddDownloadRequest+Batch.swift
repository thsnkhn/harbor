import Foundation

extension AddDownloadRequest {
    /// Builds one request per supported URL, all sharing the same destination
    /// folder and start behavior. The queue resolves pending media links.
    ///
    /// Used by `AddDownloadSheet` when the source field contains more than one
    /// link, so a pasted list can be queued in a single step.
    static func batch(
        from urls: [URL],
        destinationFolder: URL,
        shouldStartImmediately: Bool,
        requestHeaders: [RequestHeader] = [],
        tags: [String] = [],
        mediaMetadata: [URL: MediaDownloadMetadata] = [:],
        mediaDefaults: MediaDownloadDefaults = .init(),
        pendingMedia: Set<URL> = [],
        scheduledStart: Date? = nil
    ) -> [AddDownloadRequest] {
        urls.compactMap { url in
            guard let sourceKind = DownloadSourceKind.detect(from: url) else {
                return nil
            }

            let metadata = mediaMetadata[url]
            let isMedia = metadata != nil || pendingMedia.contains(url)
            if AddDownloadMediaResolver.isKnownMediaHost(url), !isMedia { return nil }
            if isMedia, !requestHeaders.isEmpty { return nil }

            // TODO: Reuse the single-link format picker when batch rows support format overrides.
            let preference: MediaDownloadFormatPreference?
            if let metadata {
                guard let resolved = try? mediaDefaults.preference(for: metadata) else { return nil }
                preference = resolved
            } else {
                preference = nil
            }

            var request = AddDownloadRequest(
                sourceKind: isMedia ? .mediaURL : sourceKind,
                sourceURL: url,
                customFilename: nil,
                destinationFolder: destinationFolder,
                shouldStartImmediately: shouldStartImmediately,
                requestHeaders: requestHeaders,
                mediaMetadata: metadata,
                mediaFormatPreference: preference,
                tags: tags
            )
            request.scheduledStart = scheduledStart
            if isMedia, metadata == nil { request.mediaOptions = MediaSaveOptions(defaults: mediaDefaults) }
            return request
        }
    }
}
