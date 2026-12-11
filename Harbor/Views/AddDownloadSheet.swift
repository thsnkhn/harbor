import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AddDownloadSheet: View {
    private struct TorrentPreviewSource: Identifiable {
        let sourceKind: DownloadSourceKind
        let sourceURL: URL

        var id: String { "\(sourceKind.rawValue):\(sourceURL.absoluteString)" }
    }

    private enum PendingSensitiveTorrentAction {
        case preview(TorrentPreviewSource)
        case submit([AddDownloadRequest])
        case manifest
    }

    private enum Layout {
        static let groupedFormHorizontalExpansion: CGFloat = 20
    }

    private enum Field: Hashable {
        case sourceURL
    }

    var availableTags: [String] = []
    @State private var tags: [String] = []

    let settings: AppSettingsStore
    private enum StartMode { case now, paused, scheduled }
    @State private var startMode: StartMode
    @State private var startDate = Date.now.addingTimeInterval(3600)
    @State private var mediaName = ""
    @State private var selectedSubtitles: Set<MediaSubtitle> = []
    @State private var subtitleFormat: MediaSaveOptions.SubtitleFormat = .vtt

    private var shouldStartImmediately: Bool { startMode == .now }
    private var scheduledStart: Date? { startMode == .scheduled ? startDate : nil }
    let mediaPreviewProvider: @MainActor (URL) async throws -> MediaDownloadMetadata?
    let torrentPreviewProvider: @MainActor (DownloadSourceKind, URL, [RequestHeader]) async throws -> TorrentContentsPreview
    let onSubmit: @MainActor ([AddDownloadRequest]) -> Void
    let onImport: (@MainActor ([AddDownloadRequest]) async -> Void)?

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: Field?

    @State private var entryMode: AddDownloadEntryMode
    @State private var sourceURLText: String
    @State private var cachedBatchEntries: [DownloadSourceImportService.TextEntry]
    @State private var manifestURL: URL?
    @State private var manifest: DownloadManifest?
    @State private var manifestTask: Task<Void, Never>?
    @State private var isReadingManifest = false
    @State private var importedCount = 0
    @State private var sourceFieldFrame: CGRect = .zero
    @State private var torrentFileURL: URL?
    @State private var destinationPath: String
    @State private var hasCustomizedDestination = false
    @State private var requestHeaders: [RequestHeader] = []
    @State private var isRequestHeadersEditorPresented = false
    @State private var validationMessage: String?
    @State private var mediaPreview: MediaDownloadMetadata?
    @State private var mediaPreviewError: String?
    @State private var batchMedia: [URL: MediaDownloadMetadata] = [:]
    @State private var batchErrors: [URL: String] = [:]
    @State private var requestedBatchMediaURLs: Set<URL> = []
    @State private var isLoadingMediaFireFolder = false
    @State private var mediaDefaultsError: String?
    @State private var mediaFormatPreference: MediaDownloadFormatPreference = .bestAvailable
    @State private var hasMediaSavePermission = true
    @State private var isResolvingMedia = false
    @State private var isSubmitting = false
    @State private var mediaPreviewTask: Task<Void, Never>?
    @State private var mediaPreviewGeneration = 0
    @State private var torrentPreviewSource: TorrentPreviewSource?
    @State private var downloadsTorrentPiecesSequentially = false
    @State private var isSequentialDownloadHelpPresented = false
    @State private var hasApprovedSensitiveTorrentHeaders = false
    @State private var pendingSensitiveTorrentAction: PendingSensitiveTorrentAction?

    init(
        settings: AppSettingsStore,
        availableTags: [String] = [],
        draft: AddDownloadSheetDraft,
        mediaPreviewProvider: @escaping @MainActor (URL) async throws -> MediaDownloadMetadata? = { _ in nil },
        torrentPreviewProvider: @escaping @MainActor (DownloadSourceKind, URL, [RequestHeader]) async throws -> TorrentContentsPreview = { _, _, _ in
            throw TorrentEngineError.invalidSource
        },
        onImport: (@MainActor ([AddDownloadRequest]) async -> Void)? = nil,
        onSubmit: @escaping @MainActor ([AddDownloadRequest]) -> Void
    ) {
        self.availableTags = availableTags
        self.settings = settings
        _startMode = State(initialValue: draft.shouldStartImmediately ? .now : .paused)
        self.mediaPreviewProvider = mediaPreviewProvider
        self.torrentPreviewProvider = torrentPreviewProvider
        self.onSubmit = onSubmit
        self.onImport = onImport
        _entryMode = State(initialValue: draft.entryMode)
        _sourceURLText = State(initialValue: draft.sourceURLText)
        _cachedBatchEntries = State(initialValue: DownloadSourceImportService.textEntries(from: draft.sourceURLText))
        _torrentFileURL = State(initialValue: draft.torrentFileURL)
        _destinationPath = State(initialValue: draft.destinationFolderURL.path)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            sourceModePicker
                .frame(width: 220)
                .accessibilityIdentifier(HarborAccessibility.addSourceMode)
                .frame(maxWidth: .infinity, alignment: .center)
                .overlay(alignment: .trailing) {
                    if settings.manifestImportEnabled, entryMode == .linkOrMagnet {
                        Button("Import…", action: chooseManifest)
                            .help("Import Links from File…")
                            .accessibilityIdentifier("add.manifest.choose")
                    }
                }
                .disabled(isSubmitting)

            Form {
                Section {
                    if entryMode == .linkOrMagnet {
                        if let manifestURL {
                            HStack {
                                Image(systemName: "doc.text")
                                TextField("Download list file", text: .constant(manifestURL.path))
                                    .textFieldStyle(.plain)
                                    .disabled(true)
                                Button("Remove Download List", systemImage: "xmark.circle.fill") { clearManifest() }
                                    .labelStyle(.iconOnly)
                            }
                            .accessibilityIdentifier("add.manifest.path")
                        } else {
                            TextField(
                                "Source",
                                text: $sourceURLText,
                                prompt: Text("Add URL(s) or magnet link"),
                                axis: .vertical
                            )
                            .labelsHidden()
                            .textFieldStyle(.plain)
                            .lineLimit(1...8)
                            .accessibilityIdentifier(HarborAccessibility.addSource)
                            .focused($focusedField, equals: Field.sourceURL)
                            .onGeometryChange(for: CGRect.self) { geometry in
                                geometry.frame(in: .named("add-download-sheet"))
                            } action: { sourceFieldFrame = $0 }
                            .onChange(of: sourceURLText) {
                                cachedBatchEntries = DownloadSourceImportService.textEntries(from: sourceURLText)
                                scheduleMediaPreviewRefresh()
                                updateDestinationForDetectedSourceIfNeeded()
                            }
                        }
                        if isReadingManifest {
                            ProgressView("Reading download list…")
                        }
                        if isSubmitting, manifest != nil {
                            ProgressView("Added \(importedCount) downloads…")
                        }
                        if isBatchEntry {
                            batchSummaryRow
                        } else {
                            mediaPreviewRows
                            if let url = parsedLinkURL, MediaFireSourceResolver.isFolderURL(url) {
                                Button("Load Folder") { loadMediaFireFolder(url) }
                                    .disabled(isResolvingMedia)
                                Text("Lists files in this public MediaFire folder and its subfolders. Files use the selected save folder.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if let url = parsedLinkURL, MediaFireSourceResolver.isFileURL(url) {
                                Text("Harbor will resolve the MediaFire download link automatically.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        LabeledContent("Torrent File") {
                            HStack(spacing: 8) {
                                Text(torrentFileURL?.path ?? "No file selected")
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .textSelection(.enabled)

                                Button("Choose…") {
                                    torrentFileURL = TorrentFileSelectionService.chooseTorrentFile(
                                        startingAt: URL(fileURLWithPath: destinationPath, isDirectory: true)
                                    )
                                }
                                .accessibilityIdentifier(HarborAccessibility.addChooseTorrent)
                            }
                        }
                    }
                }
                Section {
                    tagsSection
                    destinationPicker
                    if startMode == .scheduled {
                        DatePicker("Start at", selection: $startDate, in: Date.now...)
                    }
                    advancedSettingsSection
                }
            }
            .formStyle(.grouped)
            .harborSurface()
            .disabled(isSubmitting)
            .padding(.horizontal, -Layout.groupedFormHorizontalExpansion)

            if let validationMessage {
                Text(validationMessage)
                    .foregroundStyle(.red)
            }

            HStack {
                Picker("Start", selection: $startMode) {
                    Text("Start Now").tag(StartMode.now)
                    Text("Add Paused").tag(StartMode.paused)
                    Text("Schedule…").tag(StartMode.scheduled)
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("add-download.start-mode")
                .disabled(isSubmitting)
                Spacer()

                Button(isSubmitting ? "Stop Import" : "Cancel") {
                    manifestTask?.cancel()
                    dismiss()
                }
                .accessibilityIdentifier(HarborAccessibility.addCancel)
                .keyboardShortcut(.cancelAction)

                if let torrentPreviewCandidate {
                    Button("Preview") {
                        presentTorrentPreview(torrentPreviewCandidate)
                    }
                    .accessibilityIdentifier(HarborAccessibility.addPreview)
                }

                Button(addButtonTitle) { submit() }
                .accessibilityIdentifier(HarborAccessibility.addSubmit)
                .keyboardShortcut(.defaultAction)
                .disabled(canSubmit == false || isSubmitting || isReadingManifest)
            }
        }
        .padding(24)
        .frame(minWidth: 540, idealWidth: 620, maxWidth: 720)
        .harborSurface()
        .background(AddDownloadSheetTitleHider())
        .coordinateSpace(name: "add-download-sheet")
        .simultaneousGesture(SpatialTapGesture().onEnded { tap in
            if entryMode == .linkOrMagnet,
               sourceFieldFrame.contains(tap.location) == false {
                focusedField = nil
            }
        })
        .navigationTitle("")
        .onAppear {
            if entryMode == .linkOrMagnet {
                focusSourceField()
                scheduleMediaPreviewRefresh()
            }
        }
        .onDisappear {
            manifestTask?.cancel()
            mediaPreviewTask?.cancel()
            mediaPreviewGeneration += 1
        }
        .onChange(of: tags) { updateDestinationForDetectedSourceIfNeeded() }
        .onChange(of: settings.manifestImportEnabled) { _, enabled in
            if !enabled { clearManifest() }
        }
        .onChange(of: entryMode) { _, newMode in
            clearManifest()
            validationMessage = nil
            mediaPreviewGeneration += 1
            resetMediaPreview()
            if newMode == .linkOrMagnet {
                focusSourceField()
                scheduleMediaPreviewRefresh()
            } else {
                focusedField = nil
            }
            updateDestinationForDetectedSourceIfNeeded()
        }
        .sheet(item: $torrentPreviewSource) { source in
            TorrentContentsSelectionSheet(
                loadPreview: {
                    try await torrentPreviewProvider(
                        source.sourceKind,
                        source.sourceURL,
                        requestHeaders
                    )
                },
                onAdd: { preview, selection in
                    submitTorrentPreview(
                        source: source,
                        preview: preview,
                        selection: selection
                    )
                }
            )
        }
        .sheet(isPresented: $isRequestHeadersEditorPresented) {
            RequestHeadersEditor(
                requestHeaders: requestHeaders
            ) { updatedHeaders in
                requestHeaders = updatedHeaders
                hasApprovedSensitiveTorrentHeaders = false
                validationMessage = nil
            }
        }
        .alert(
            "Sensitive headers may be shared",
            isPresented: Binding(
                get: { pendingSensitiveTorrentAction != nil },
                set: { isPresented in
                    if isPresented == false {
                        pendingSensitiveTorrentAction = nil
                    }
                }
            )
        ) {
            Button("Cancel", role: .cancel) {
                pendingSensitiveTorrentAction = nil
            }

            Button("Continue") {
                continuePendingSensitiveTorrentAction()
            }
        } message: {
            Text(
                "The supplied headers contain Cookie or Authorization information. Aria2 Next sends them to each configured HTTP/HTTPS web seed and preserves them on same-origin redirects. It removes them when a redirect changes origin. Proceed?"
            )
        }
    }

    @ViewBuilder
    private var sourceModePicker: some View {
        if #available(macOS 27.0, *) {
            sourceModeControl.pickerStyle(.tabs)
        } else {
            sourceModeControl.pickerStyle(.segmented)
        }
    }

    private var sourceModeControl: some View {
        Picker("Source", selection: $entryMode) {
            Text("URL & Magnets").tag(AddDownloadEntryMode.linkOrMagnet)
            Text("Torrent").tag(AddDownloadEntryMode.torrentFile)
        }
        .labelsHidden()
    }

    private func focusSourceField() {
        Task { @MainActor in
            await Task.yield()
            if entryMode == .linkOrMagnet {
                focusedField = .sourceURL
            }
        }
    }

    private var torrentPreviewCandidate: TorrentPreviewSource? {
        switch entryMode {
        case .torrentFile:
            guard let torrentFileURL,
                  DownloadSourceKind.detect(from: torrentFileURL) == .torrentFile else {
                return nil
            }
            return TorrentPreviewSource(sourceKind: .torrentFile, sourceURL: torrentFileURL)
        case .linkOrMagnet:
            guard manifestURL == nil, isBatchEntry == false,
                  let parsedLinkURL,
                  let sourceKind = DownloadSourceKind.detect(from: parsedLinkURL),
                  sourceKind == .torrentFile || sourceKind == .magnetLink else {
                return nil
            }
            return TorrentPreviewSource(sourceKind: sourceKind, sourceURL: parsedLinkURL)
        }
    }

    private func presentTorrentPreview(_ source: TorrentPreviewSource) {
        if requestHeaders.triggersSensitiveTorrentWarning,
           hasApprovedSensitiveTorrentHeaders == false {
            pendingSensitiveTorrentAction = .preview(source)
            return
        }

        torrentPreviewSource = source
    }

    @MainActor
    private func submitTorrentPreview(
        source: TorrentPreviewSource,
        preview: TorrentContentsPreview,
        selection: TorrentFileSelection?
    ) {
        let request = AddDownloadRequest(
            sourceKind: source.sourceKind,
            sourceURL: source.sourceURL,
            customFilename: nil,
            destinationFolder: URL(fileURLWithPath: destinationPath, isDirectory: true),
            shouldStartImmediately: shouldStartImmediately,
            requestHeaders: requestHeaders,
            torrentFileSelection: selection,
            downloadsTorrentPiecesSequentially: downloadsTorrentPiecesSequentially,
            preparedTorrentMetainfo: preview.metainfoData,
            torrentMetadataName: preview.name
        )
        submitRequests([request])
    }

    @ViewBuilder
    private var mediaPreviewRows: some View {
        if isResolvingMedia {
            LabeledContent("Media") {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(isLoadingMediaFireFolder ? "Loading folder…" : "Checking link…")
                        .foregroundStyle(.secondary)
                }
            }
        }

        else if let mediaPreview {
            LabeledContent("Media") {
                HStack(spacing: 12) {
                    mediaThumbnail(for: mediaPreview)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(mediaPreview.title)
                            .font(.callout.weight(.semibold))
                            .lineLimit(2)

                        Text(mediaSummary(for: mediaPreview))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier(HarborAccessibility.addMediaMetadata)
                    .accessibilityValue(
                        "extractor=\(mediaPreview.extractorKey ?? "");type=\(mediaPreview.mediaType.rawValue)"
                    )
                }
            }

            if !mediaPreview.isCollection {
                TextField("Filename", text: $mediaName, prompt: Text(mediaPreview.title))
                    .multilineTextAlignment(.trailing)
                    .accessibilityIdentifier("add.media.filename")
                if !mediaPreview.subtitles.isEmpty {
                    SubtitlePicker(tracks: mediaPreview.subtitles, selection: $selectedSubtitles, format: $subtitleFormat)
                }
            }

            if let mediaDefaultsError {
                Text(mediaDefaultsError)
                    .foregroundStyle(.red)
                Button("Use Best Available for This Download") {
                    mediaFormatPreference = .bestAvailable
                    self.mediaDefaultsError = nil
                }
            }

            if mediaPreview.capabilities.supportsMediaFormatSelection {
                LabeledContent("Format") {
                    Picker("Format", selection: primaryFormatSelection) {
                        Text("Best available").tag(String?.none)
                        ForEach(mediaPreview.capabilities.formatOptions) { format in
                            Text("\(format.formatTitle) · \(format.formatDetails)")
                                .tag(Optional(format.id))
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }

                if let selectedFormat {
                    if selectedFormat.isVideoOnly {
                        LabeledContent("Audio") {
                            if mediaPreview.capabilities.audioFormatOptions.isEmpty {
                                Text("No audio available")
                                    .foregroundStyle(.secondary)
                            } else {
                                Picker("", selection: audioFormatSelection) {
                                    Text("No audio")
                                        .tag(String?.none)

                                    ForEach(mediaPreview.capabilities.audioFormatOptions) { audioFormat in
                                        Text(audioFormat.audioFormatTitle)
                                            .tag(Optional(audioFormat.id))
                                    }
                                }
                                .pickerStyle(.menu)
                                .labelsHidden()
                                .frame(maxWidth: 360, alignment: .trailing)
                            }
                        }
                    } else if selectedFormat.hasVideo, selectedFormat.hasAudio {
                        LabeledContent("Audio") {
                            Text("Included in selected format")
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let mergeOutputFormat = mediaFormatPreference.selection?.mergeOutputFormat {
                        LabeledContent("Output") {
                            Text(mergeOutputFormat.uppercased())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

        } else if let mediaPreviewError {
            LabeledContent("Media") {
                VStack(alignment: .trailing, spacing: 8) {
                    Label(mediaPreviewError, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)

                    if canTryAsMedia {
                        Button("Try as Media") {
                            tryAsMedia()
                        }
                        .accessibilityIdentifier(HarborAccessibility.addTryAsMedia)
                    }
                }
            }
        } else if parsedLinkURL.map(isKnownMediaHost) == true {
            LabeledContent("Media") {
                Text("Ready to queue")
                    .foregroundStyle(.secondary)
            }
        } else if canTryAsMedia {
            LabeledContent("Media") {
                Button("Try as Media") {
                    tryAsMedia()
                }
                .accessibilityIdentifier(HarborAccessibility.addTryAsMedia)
            }
        }
        if mediaPreview != nil || parsedLinkURL.map(isKnownMediaHost) == true {
            Toggle("I own this content or have permission to save it", isOn: $hasMediaSavePermission)
                .accessibilityIdentifier(HarborAccessibility.addMediaPermission)
        }
    }

    private var selectedFormat: MediaDownloadFormatOption? {
        mediaPreview?.capabilities.selectedFormat(in: mediaFormatPreference)
    }

    private var primaryFormatSelection: Binding<String?> {
        Binding(
            get: {
                mediaFormatPreference.selection?.formatID
            },
            set: { formatID in
                guard let mediaPreview,
                      let preference = mediaPreview.capabilities.preference(
                          selectingPrimaryFormatID: formatID
                      ) else {
                    return
                }
                mediaFormatPreference = preference
                mediaDefaultsError = nil
            }
        )
    }

    private var audioFormatSelection: Binding<String?> {
        Binding(
            get: {
                mediaFormatPreference.selection?.audioFormatID
            },
            set: { audioFormatID in
                guard let mediaPreview,
                      let preference = mediaPreview.capabilities.preference(
                          mediaFormatPreference,
                          selectingAudioFormatID: audioFormatID
                      ) else {
                    return
                }
                mediaFormatPreference = preference
                mediaDefaultsError = nil
            }
        )
    }

    private var destinationPicker: some View {
        HStack(spacing: 16) {
            Text("Destination")
                .fixedSize()
            HStack(spacing: 8) {
                Text(destinationPath)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
                    .help(destinationPath)
                    .textSelection(.enabled)

                Button("Choose…") {
                    guard let folder = FolderSelectionService.chooseFolder(
                        startingAt: URL(fileURLWithPath: destinationPath, isDirectory: true)
                    ) else {
                        return
                    }

                    destinationPath = folder.path
                    hasCustomizedDestination = true
                }
                .fixedSize()

                if hasCustomizedDestination {
                    Button("Use Default") {
                        destinationPath = sourceAwareDefaultDestinationPath
                        hasCustomizedDestination = false
                    }
                    .fixedSize()
                }
            }
        }
    }

    private var advancedSettingsSection: some View {
        DisclosureGroup("Advanced Settings") {
            LabeledContent("Request Headers") {
                Button("Configure…") {
                    isRequestHeadersEditorPresented = true
                }
            }
            .padding(.top, 10)
            .padding(.leading, 24)

            if showsTorrentOptions {
                HStack(spacing: 6) {
                    Toggle(
                        "Download pieces sequentially",
                        isOn: $downloadsTorrentPiecesSequentially
                    )

                    Button {
                        isSequentialDownloadHelpPresented.toggle()
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("About sequential torrent downloads")
                    .accessibilityLabel("About sequential torrent downloads")
                    .popover(isPresented: $isSequentialDownloadHelpPresented) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Sequential torrent downloads")
                                .font(.headline)

                            Text(
                                "Aria2 Next prefers earlier pieces when peers make them available. Availability and piece priorities can still affect the order. This mode may reduce swarm efficiency and does not guarantee playback before the download finishes."
                            )
                        }
                        .padding()
                        .frame(width: 300)
                    }
                }
                .padding(.top, 8)
                .padding(.leading, 24)
            }
        }
        .disclosureGroupStyle(AdvancedSettingsDisclosureStyle())
    }

    private var tagsSection: some View {
        HStack(spacing: 16) {
            Text("Tags")
            Spacer(minLength: 8)
            DownloadTagChips(
                tags: $tags,
                availableTags: availableTags,
                usesSingleRow: true
            )
        }
    }

    private var showsTorrentOptions: Bool {
        guard isBatchEntry == false else {
            return false
        }

        switch entryMode {
        case .torrentFile:
            return true
        case .linkOrMagnet:
            return parsedLinkURL
                .flatMap { DownloadSourceKind.detect(from: $0) }?
                .usesAria2 == true
        }
    }

    private var sourceAwareDefaultDestinationPath: String {
        if let folder = settings.destinationForTags(tags) { return folder.path }
        switch entryMode {
        case .torrentFile:
            return settings.torrentDestinationPath
        case .linkOrMagnet:
            let sourceURL = isBatchEntry ? parsedBatchURLs.first : parsedLinkURL
            guard let sourceURL,
                  let sourceKind = DownloadSourceKind.detect(from: sourceURL) else {
                return settings.defaultDestinationPath
            }

            switch sourceKind {
            case .magnetLink, .torrentFile:
                return settings.torrentDestinationPath
            case .directURL, .mediaURL:
                return settings.defaultDestinationPath
            }
        }
    }

    private func updateDestinationForDetectedSourceIfNeeded() {
        guard hasCustomizedDestination == false else {
            return
        }

        destinationPath = sourceAwareDefaultDestinationPath
    }

    private var canSubmit: Bool {
        if let scheduledStart, scheduledStart <= .now { return false }
        switch entryMode {
        case .linkOrMagnet:
            if manifestURL != nil, manifest == nil { return false }
            if isBatchEntry {
                return !readyBatchURLs.isEmpty && (hasMediaSavePermission || !readyBatchURLs.contains(where: requiresBatchMediaResolution))
            }

            let trimmedURL = sourceURLText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsedURL = URL(string: trimmedURL),
                  let detectedKind = DownloadSourceKind.detect(from: parsedURL) else {
                return false
            }
            if MediaFireSourceResolver.isFolderURL(parsedURL) { return false }

            guard detectedKind == .directURL || detectedKind == .magnetLink || detectedKind == .torrentFile else {
                return false
            }

            if let mediaPreview {
                return mediaPreview.supportsMediaDownload
                    && hasMediaSavePermission
                    && mediaDefaultsError == nil
            }

            if isKnownMediaHost(parsedURL) { return hasMediaSavePermission }
            return !isResolvingMedia

        case .torrentFile:
            guard let torrentFileURL else {
                return false
            }

            return DownloadSourceKind.detect(from: torrentFileURL) == .torrentFile
        }
    }

    private var parsedLinkURL: URL? {
        guard manifestURL == nil else { return nil }
        let trimmedURL = sourceURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        return URL(string: trimmedURL)
    }

    private var batchEntries: [DownloadSourceImportService.TextEntry] {
        manifest?.preview ?? cachedBatchEntries
    }

    // Multiple entered lines switch the sheet to batch mode even when some
    // lines are invalid or duplicates. This keeps those lines from being
    // percent-encoded into one bogus URL by Foundation's lenient parser.
    private var parsedBatchURLs: [URL] {
        manifest?.urls ?? cachedBatchEntries.compactMap(\.url)
    }

    private var readyBatchURLs: [URL] {
        parsedBatchURLs.filter { url in
            !MediaFireSourceResolver.isFolderURL(url)
                && batchErrors[url] == nil && batchDefaultError(for: url) == nil
                && (!requiresBatchMediaResolution(url) || requestHeaders.isEmpty)
        }
    }

    private func batchDefaultError(for url: URL) -> String? {
        guard let metadata = batchMedia[url] else { return nil }
        do {
            _ = try settings.mediaDefaults.preference(for: metadata)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func batchStatus(for entry: DownloadSourceImportService.TextEntry) -> String {
        guard let url = entry.url else {
            return entry.status == .duplicate ? String(localized: "Duplicate") : String(localized: "Skipped")
        }
        if let error = batchErrors[url] ?? batchDefaultError(for: url) { return error }
        if MediaFireSourceResolver.isFolderURL(url) { return String(localized: "Load this folder separately to list its files.") }
        if requiresBatchMediaResolution(url), !requestHeaders.isEmpty {
            return String(localized: "Remove request headers to add media downloads.")
        }
        if requiresBatchMediaResolution(url), batchMedia[url] == nil {
            return String(localized: "Check in queue")
        }
        return batchMedia[url] == nil ? String(localized: "Ready") : String(localized: "Media ready")
    }

    private func requiresBatchMediaResolution(_ url: URL) -> Bool {
        isKnownMediaHost(url) || requestedBatchMediaURLs.contains(url)
    }

    private var isBatchEntry: Bool {
        entryMode == .linkOrMagnet && (manifest != nil || batchEntries.count > 1
            || parsedBatchURLs.contains { batchErrors[$0] != nil || requestedBatchMediaURLs.contains($0) })
    }

    private var skippedBatchLineCount: Int {
        manifest?.skippedCount ?? batchEntries.filter { $0.status != .ready }.count
    }

    @ViewBuilder
    private var batchSummaryRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label(batchReadyDescription, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)

                if skippedBatchLineCount > 0 {
                    Text("·")
                        .foregroundStyle(.secondary)
                    Label(batchSkippedDescription, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            .font(.callout)

            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(batchEntries.prefix(50)) { entry in
                        HStack(spacing: 8) {
                            if let url = entry.url, requiresBatchMediaResolution(url),
                               batchMedia[url] == nil, batchErrors[url] == nil {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: entry.url.flatMap { batchErrors[$0] ?? batchDefaultError(for: $0) } == nil
                                      ? batchEntrySystemImage(for: entry.status) : "exclamationmark.triangle.fill")
                                    .foregroundStyle(entry.url.flatMap { batchErrors[$0] ?? batchDefaultError(for: $0) } == nil
                                                     ? batchEntryColor(for: entry.status) : .orange)
                            }
                            Text(entry.text)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 8)
                            Text(batchStatus(for: entry))
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption)
                    }
                }
            }
            .frame(maxHeight: 140)
            if (manifest?.lineCount ?? cachedBatchEntries.count) > 50 {
                Text("Showing the first 50 entries.").font(.caption).foregroundStyle(.secondary)
            }
            if canTryAsMedia {
                Button("Try as Media") { tryAsMedia() }
                    .accessibilityIdentifier(HarborAccessibility.addTryAsMedia)
            }
            if parsedBatchURLs.contains(where: requiresBatchMediaResolution) {
                Toggle("I own this content or have permission to save it", isOn: $hasMediaSavePermission)
            }
            if !batchErrors.isEmpty {
                Button("Retry Failed Links") {
                    batchErrors = [:]
                    scheduleMediaPreviewRefresh()
                }
            }
        }
    }

    private func batchEntrySystemImage(for status: DownloadSourceImportService.TextEntry.Status) -> String {
        switch status {
        case .ready:
            "checkmark.circle.fill"
        case .duplicate:
            "doc.on.doc.fill"
        case .unsupported:
            "exclamationmark.triangle.fill"
        }
    }

    private func batchEntryColor(for status: DownloadSourceImportService.TextEntry.Status) -> Color {
        switch status {
        case .ready:
            .green
        case .duplicate, .unsupported:
            .orange
        }
    }

    private var batchReadyDescription: String {
        let template = String(
            localized: "add.batch.ready",
            defaultValue: "%d links ready to add",
            comment: "Add Download summary showing how many valid links were detected when adding several at once. Parameter is the count."
        )
        return String(format: template, readyBatchURLs.count)
    }

    private var batchSkippedDescription: String {
        let template = String(
            localized: "add.batch.skipped",
            defaultValue: "%d lines skipped",
            comment: "Add Download summary showing how many pasted lines could not be read as links. Parameter is the count."
        )
        return String(format: template, skippedBatchLineCount)
    }

    private var addButtonTitle: String {
        if isSubmitting {
            return String(
                localized: "add.button.submitting",
                defaultValue: "Adding…",
                comment: "Add Download button title while the download is being queued."
            )
        }

        if isBatchEntry {
            let template = String(
                localized: "add.button.batch",
                defaultValue: "Add %d Downloads",
                comment: "Add Download button title when adding several links at once. Parameter is the count."
            )
            return String(format: template, readyBatchURLs.count)
        }

        return String(
            localized: "add.button.single",
            defaultValue: "Add Download",
            comment: "Add Download button title when adding a single download."
        )
    }

    private var canTryAsMedia: Bool {
        if isBatchEntry {
            return !isResolvingMedia && !batchMediaCandidates.isEmpty
        }
        guard entryMode == .linkOrMagnet,
              isBatchEntry == false,
              let url = parsedLinkURL,
              DownloadSourceKind.detect(from: url) == .directURL,
              !MediaFireSourceResolver.isFileURL(url), !MediaFireSourceResolver.isFolderURL(url),
              isKnownMediaHost(url) == false,
              mediaPreview == nil,
              isResolvingMedia == false else {
            return false
        }

        return true
    }

    private var batchMediaCandidates: [URL] {
        parsedBatchURLs.filter {
            DownloadSourceKind.detect(from: $0) == .directURL && batchMedia[$0] == nil
                && !MediaFireSourceResolver.isFileURL($0) && !MediaFireSourceResolver.isFolderURL($0)
        }
    }

    @MainActor
    private func submit() {
        guard canSubmit, !isSubmitting else {
            return
        }
        if manifest != nil {
            beginManifestSubmission()
            return
        }

        isSubmitting = true
        defer { isSubmitting = false }

        validationMessage = nil
        mediaPreviewTask?.cancel()
        mediaPreviewGeneration += 1
        isResolvingMedia = false

        if entryMode == .linkOrMagnet, isBatchEntry {
            let folderURL = URL(fileURLWithPath: destinationPath, isDirectory: true)
            let requests = AddDownloadRequest.batch(
                from: readyBatchURLs,
                destinationFolder: folderURL,
                shouldStartImmediately: shouldStartImmediately,
                requestHeaders: requestHeaders,
                mediaMetadata: batchMedia,
                mediaDefaults: settings.mediaDefaults,
                pendingMedia: Set(readyBatchURLs.filter(requiresBatchMediaResolution))
            )

            guard requests.isEmpty == false else {
                return
            }

            submitRequests(requests)
            return
        }

        let sourceURL: URL
        let sourceKind: DownloadSourceKind
        var requestMediaMetadata: MediaDownloadMetadata?
        var requestMediaFormatPreference: MediaDownloadFormatPreference?

        switch entryMode {
        case .linkOrMagnet:
            let trimmedURL = sourceURLText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsedURL = URL(string: trimmedURL),
                  let detectedKind = DownloadSourceKind.detect(from: parsedURL),
                  detectedKind == .directURL || detectedKind == .magnetLink || detectedKind == .torrentFile else {
                validationMessage = String(
                    localized: "add.validation.linkOrMagnet",
                    defaultValue: "Enter a valid HTTP/HTTPS URL or magnet link.",
                    comment: "Validation message shown when the entered source is not an HTTP, HTTPS, or magnet URL."
                )
                focusedField = .sourceURL
                return
            }

            sourceURL = parsedURL

            if detectedKind == .directURL, mediaPreview != nil || isKnownMediaHost(parsedURL) {
                guard hasMediaSavePermission, mediaDefaultsError == nil else { return }
                sourceKind = .mediaURL
                requestMediaMetadata = mediaPreview
                requestMediaFormatPreference = mediaPreview == nil ? nil : mediaFormatPreference
            } else {
                sourceKind = detectedKind
            }

        case .torrentFile:
            guard let torrentFileURL,
                  DownloadSourceKind.detect(from: torrentFileURL) == .torrentFile else {
                validationMessage = String(
                    localized: "add.validation.torrentFile",
                    defaultValue: "Choose a valid `.torrent` file.",
                    comment: "Validation message shown when the selected torrent file is missing or invalid."
                )
                return
            }

            sourceURL = torrentFileURL
            sourceKind = .torrentFile
        }

        let folderURL = URL(fileURLWithPath: destinationPath, isDirectory: true)

        guard sourceKind != .mediaURL || requestHeaders.isEmpty else {
            validationMessage = String(
                localized: "add.validation.mediaHeadersUnsupported",
                defaultValue: "Request headers aren’t supported for media downloads.",
                comment: "Validation message shown when request headers are supplied for a yt-dlp media download."
            )
            return
        }

        var request = AddDownloadRequest(
            sourceKind: sourceKind,
            sourceURL: sourceURL,
            customFilename: nil,
            destinationFolder: folderURL,
            shouldStartImmediately: shouldStartImmediately,
            requestHeaders: requestHeaders,
            mediaMetadata: requestMediaMetadata,
            mediaFormatPreference: requestMediaFormatPreference,
            downloadsTorrentPiecesSequentially: sourceKind.usesAria2
                && downloadsTorrentPiecesSequentially
        )

        if sourceKind == .mediaURL {
            let name = MediaSaveOptions.filenameStem(mediaName)
            guard MediaSaveOptions.validFilename(name) else {
                validationMessage = String(localized: "Use a shorter filename without a leading dot, colon, or slash.")
                return
            }
            request.mediaOptions = MediaSaveOptions(
                filename: name.isEmpty ? nil : name,
                defaults: mediaPreview == nil ? settings.mediaDefaults : nil,
                subtitles: selectedSubtitles.sorted { $0.code < $1.code },
                subtitleFormat: subtitleFormat
            )
        }
        submitRequests([request])
    }

    @MainActor
    private func submitRequests(_ requests: [AddDownloadRequest]) {
        NSApp.keyWindow?.makeFirstResponder(nil)
        let requests = requests.map { request in
            var request = request
            request.tags = tags
            request.scheduledStart = scheduledStart
            return request
        }
        if requests.contains(where: {
            $0.sourceKind.usesAria2 && $0.requestHeaders.triggersSensitiveTorrentWarning
        }),
           hasApprovedSensitiveTorrentHeaders == false {
            pendingSensitiveTorrentAction = .submit(requests)
            return
        }

        performSubmission(requests)
    }

    @MainActor
    private func performSubmission(_ requests: [AddDownloadRequest]) {
        onSubmit(requests)
        if isBatchEntry {
            let submitted = Set(requests.map(\.sourceURL))
            let remaining = parsedBatchURLs.filter { !submitted.contains($0) }
            if !remaining.isEmpty {
                sourceURLText = remaining.map(\.absoluteString).joined(separator: "\n")
                validationMessage = String(localized: "Ready links were added. Check the remaining links.")
                return
            }
        }
        dismiss()
    }

    private func continuePendingSensitiveTorrentAction() {
        guard let action = pendingSensitiveTorrentAction else {
            return
        }

        pendingSensitiveTorrentAction = nil
        hasApprovedSensitiveTorrentHeaders = true

        switch action {
        case let .preview(source):
            torrentPreviewSource = source
        case .manifest:
            beginManifestSubmission()
        case let .submit(requests):
            guard isSubmitting == false else {
                return
            }
            isSubmitting = true
            defer { isSubmitting = false }
            performSubmission(requests)
        }
    }

    @ViewBuilder
    private func mediaThumbnail(for metadata: MediaDownloadMetadata) -> some View {
        if let thumbnailURL = metadata.thumbnailURL {
            AsyncImage(url: thumbnailURL) { phase in
                switch phase {
                case let .success(image):
                    image
                        .resizable()
                        .scaledToFill()
                case .empty:
                    ProgressView()
                        .controlSize(.small)
                case .failure:
                    Image(systemName: mediaIconName(for: metadata))
                        .font(.title3)
                        .foregroundStyle(.secondary)
                @unknown default:
                    EmptyView()
                }
            }
            .frame(width: 86, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(.quaternary)
            }
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(.quaternary)
                Image(systemName: mediaIconName(for: metadata))
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 86, height: 54)
        }
    }

    private func mediaSummary(for metadata: MediaDownloadMetadata) -> String {
        let type = mediaTypeTitle(for: metadata)
        let size: String? = metadata.expectedBytes > 0 ? DownloadFormatting.byteString(metadata.expectedBytes) : String(
            localized: "media.preview.sizeUnknown",
            defaultValue: "Size unknown",
            comment: "Media preview fallback shown when yt-dlp cannot estimate the final file size before downloading."
        )
        return [
            metadata.platform,
            type,
            size
        ]
            .compactMap { $0 }
            .joined(separator: " • ")
    }

    private func mediaTypeTitle(for metadata: MediaDownloadMetadata) -> String {
        if metadata.isCollection {
            let template = String(
                localized: "media.preview.collection",
                defaultValue: "%d items",
                comment: "Media preview summary for a collection. Parameter is the number of items."
            )
            return String(format: template, metadata.entryCount)
        }

        switch metadata.mediaType {
        case .video:
            return String(
                localized: "media.preview.video",
                defaultValue: "Video",
                comment: "Media preview type for video content."
            )
        case .audio:
            return String(
                localized: "media.preview.audio",
                defaultValue: "Audio",
                comment: "Media preview type for audio content."
            )
        case .image:
            return String(
                localized: "media.preview.image",
                defaultValue: "Image",
                comment: "Media preview type for image content."
            )
        case .collection:
            return String(
                localized: "media.preview.collectionFallback",
                defaultValue: "Collection",
                comment: "Media preview type for collection content."
            )
        case .unknown:
            return String(
                localized: "media.preview.media",
                defaultValue: "Media",
                comment: "Media preview type fallback."
            )
        }
    }

    private func mediaIconName(for metadata: MediaDownloadMetadata) -> String {
        switch metadata.mediaType {
        case .image:
            return "photo"
        case .audio:
            return "waveform"
        case .video, .collection, .unknown:
            return "play.rectangle"
        }
    }

    private func scheduleMediaPreviewRefresh() {
        mediaPreviewTask?.cancel()
        mediaPreviewGeneration += 1
        let generation = mediaPreviewGeneration
        resetMediaPreview()
        let currentURLs = Set(parsedBatchURLs)
        batchMedia = batchMedia.filter { currentURLs.contains($0.key) }
        batchErrors = batchErrors.filter { currentURLs.contains($0.key) }
        requestedBatchMediaURLs.formIntersection(currentURLs)

        if isBatchEntry {
            let urls = parsedBatchURLs.filter {
                requiresBatchMediaResolution($0) && batchMedia[$0] == nil && batchErrors[$0] == nil
            }
            isResolvingMedia = !urls.isEmpty
            mediaPreviewTask = Task { @MainActor in
                for url in urls {
                    do {
                        let metadata = try await AddDownloadMediaResolver.resolve(url, using: mediaPreviewProvider)
                        guard mediaPreviewGeneration == generation else { return }
                        batchMedia[url] = metadata
                    } catch {
                        guard !Task.isCancelled, mediaPreviewGeneration == generation else { return }
                        batchErrors[url] = DownloadItem.displayErrorMessage(from: error.localizedDescription)
                    }
                }
                if mediaPreviewGeneration == generation { isResolvingMedia = false }
            }
            return
        }

        guard entryMode == .linkOrMagnet,
              isBatchEntry == false,
              let url = parsedLinkURL,
              DownloadSourceKind.detect(from: url) == .directURL,
              isKnownMediaHost(url) else {
            return
        }

        mediaPreviewTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(550))
            guard Task.isCancelled == false,
                  mediaPreviewGeneration == generation,
                  parsedLinkURL == url else {
                return
            }

            _ = await resolveMediaPreview(
                for: url,
                showErrors: true,
                generation: generation
            )
        }
    }

    @MainActor
    private func tryAsMedia() {
        if isBatchEntry {
            requestedBatchMediaURLs.formUnion(batchMediaCandidates)
            batchErrors = [:]
            scheduleMediaPreviewRefresh()
            return
        }
        guard let url = parsedLinkURL,
              DownloadSourceKind.detect(from: url) == .directURL,
              isKnownMediaHost(url) == false else {
            return
        }

        validationMessage = nil
        mediaPreviewTask?.cancel()
        mediaPreviewGeneration += 1
        let generation = mediaPreviewGeneration

        mediaPreviewTask = Task { @MainActor in
            _ = await resolveMediaPreview(
                for: url,
                showErrors: true,
                generation: generation
            )
        }
    }

    @discardableResult
    @MainActor
    private func resolveMediaPreview(
        for url: URL,
        showErrors: Bool,
        generation: Int
    ) async -> MediaDownloadMetadata? {
        isResolvingMedia = true
        mediaPreviewError = nil
        defer {
            if mediaPreviewGeneration == generation {
                isResolvingMedia = false
            }
        }

        do {
            let metadata = try await AddDownloadMediaResolver.resolve(url, using: mediaPreviewProvider)

            guard mediaPreviewGeneration == generation,
                  parsedLinkURL == url else {
                return nil
            }

            mediaPreview = metadata
            do {
                mediaFormatPreference = try settings.mediaDefaults.preference(for: metadata)
                mediaDefaultsError = nil
            } catch {
                mediaFormatPreference = .bestAvailable
                mediaDefaultsError = error.localizedDescription
            }
            return metadata
        } catch {
            if showErrors, mediaPreviewGeneration == generation {
                mediaPreviewError = DownloadItem.displayErrorMessage(from: error.localizedDescription)
            }
            return nil
        }
    }

    private func resetMediaPreview() {
        isLoadingMediaFireFolder = false
        mediaPreview = nil
        mediaName = ""
        selectedSubtitles.removeAll()
        subtitleFormat = .vtt
        mediaDefaultsError = nil
        mediaPreviewError = nil
        isResolvingMedia = false
        hasMediaSavePermission = true
        mediaFormatPreference = .bestAvailable
    }

    private func isKnownMediaHost(_ url: URL) -> Bool {
        AddDownloadMediaResolver.isKnownMediaHost(url)
    }

    private func clearManifest() {
        manifestTask?.cancel()
        manifestTask = nil
        manifestURL = nil
        manifest = nil
        isReadingManifest = false
        isSubmitting = false
    }

    private func chooseManifest() {
        guard settings.manifestImportEnabled else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.plainText, .text, .data]
        panel.prompt = String(localized: "Import Links from File")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        clearManifest()
        manifestURL = url
        isReadingManifest = true
        validationMessage = nil
        mediaPreviewTask?.cancel()
        mediaPreviewGeneration += 1
        manifestTask = Task {
            do {
                let result = try await DownloadManifestImportService.read(url)
                guard !Task.isCancelled, settings.manifestImportEnabled else { return }
                manifest = result
                isReadingManifest = false
                if result.urls.isEmpty {
                    validationMessage = String(localized: "The download list has no supported links. Use a UTF-8 text file with one link per line.")
                }
                scheduleMediaPreviewRefresh()
                updateDestinationForDetectedSourceIfNeeded()
            } catch {
                guard !Task.isCancelled else { return }
                isReadingManifest = false
                validationMessage = error.localizedDescription
            }
        }
    }

    private func beginManifestSubmission() {
        guard settings.manifestImportEnabled, manifest != nil, !isSubmitting else { return }
        let urls = readyBatchURLs
        guard !urls.isEmpty else { return }
        if !hasApprovedSensitiveTorrentHeaders, requestHeaders.triggersSensitiveTorrentWarning,
           urls.contains(where: { DownloadSourceKind.detect(from: $0)?.usesAria2 == true }) {
            pendingSensitiveTorrentAction = .manifest
            return
        }
        mediaPreviewTask?.cancel()
        mediaPreviewGeneration += 1
        isResolvingMedia = false
        isSubmitting = true
        importedCount = 0
        let folder = URL(fileURLWithPath: destinationPath, isDirectory: true)
        manifestTask = Task { @MainActor in
            defer { isSubmitting = false }
            for start in stride(from: 0, to: urls.count, by: 32) {
                guard !Task.isCancelled, settings.manifestImportEnabled else { return }
                let requests = AddDownloadRequest.batch(
                    from: Array(urls[start..<min(start + 32, urls.count)]),
                    destinationFolder: folder,
                    shouldStartImmediately: shouldStartImmediately,
                    requestHeaders: requestHeaders,
                    tags: tags,
                    mediaMetadata: batchMedia,
                    mediaDefaults: settings.mediaDefaults,
                    pendingMedia: Set(urls[start..<min(start + 32, urls.count)].filter(requiresBatchMediaResolution)),
                    scheduledStart: scheduledStart
                )
                if let onImport { await onImport(requests) }
                else { onSubmit(requests) }
                importedCount += requests.count
                await Task.yield()
            }
            guard !Task.isCancelled else { return }
            let submitted = Set(urls)
            manifest?.urls.removeAll { submitted.contains($0) }
            if manifest?.urls.isEmpty == true { dismiss() }
            else {
                let remainingURLs = manifest?.urls ?? []
                manifest?.preview = remainingURLs.prefix(50).enumerated().map {
                    .init(id: $0.offset, text: $0.element.absoluteString, url: $0.element, status: .ready)
                }
                validationMessage = String(localized: "Ready links were added. Check the remaining links.")
            }
        }
    }

    private func loadMediaFireFolder(_ url: URL) {
        mediaPreviewTask?.cancel()
        mediaPreviewGeneration += 1
        let generation = mediaPreviewGeneration
        isLoadingMediaFireFolder = true
        isResolvingMedia = true
        mediaPreviewError = nil
        let proxy = settings.proxySettings
        mediaPreviewTask = Task { @MainActor in
            defer {
                if mediaPreviewGeneration == generation {
                    isLoadingMediaFireFolder = false
                    isResolvingMedia = false
                }
            }
            do {
                let urls = try await MediaFireSourceResolver.fileURLs(in: url, proxy: proxy)
                guard !Task.isCancelled, mediaPreviewGeneration == generation else { return }
                sourceURLText = urls.map(\.absoluteString).joined(separator: "\n")
            } catch {
                guard !Task.isCancelled, mediaPreviewGeneration == generation else { return }
                mediaPreviewError = error.localizedDescription
            }
        }
    }

}

private struct AddDownloadSheetTitleHider: NSViewRepresentable {
    func makeNSView(context: Context) -> TitleHidingView {
        TitleHidingView()
    }

    func updateNSView(_ nsView: TitleHidingView, context: Context) {}

    final class TitleHidingView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.titleVisibility = .hidden
        }
    }
}

private struct AdvancedSettingsDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation {
                    configuration.isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .frame(width: 12)
                    configuration.label
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(configuration.isExpanded ? Text("Expanded") : Text("Collapsed"))

            if configuration.isExpanded {
                configuration.content
            }
        }
    }
}

private struct SubtitlePicker: View {
    let tracks: [MediaSubtitle]
    @Binding var selection: Set<MediaSubtitle>
    @Binding var format: MediaSaveOptions.SubtitleFormat

    var body: some View {
        LabeledContent("Subtitles") {
            if !selection.isEmpty {
                Picker("Subtitle Format", selection: $format) {
                    ForEach(MediaSaveOptions.SubtitleFormat.allCases, id: \.self) { format in
                        Text(format.rawValue.uppercased()).tag(format)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            Menu {
                ForEach([false, true], id: \.self) { automatic in
                    let group = tracks.filter { $0.automatic == automatic }
                    if !group.isEmpty {
                        Section(automatic ? "Automatic Captions" : "Creator Subtitles") {
                            ForEach(group) { track in
                                Toggle(isOn: Binding(
                                    get: { selection.contains(track) },
                                    set: { selected in
                                        if selected { selection.insert(track) }
                                        else { selection.remove(track) }
                                    }
                                )) {
                                    Text(Locale.current.localizedString(forIdentifier: track.code) ?? track.code)
                                }
                            }
                        }
                    }
                }
            } label: {
                Text(selection.isEmpty ? "None" : selection.map(\.code).sorted().joined(separator: ", "))
                    .lineLimit(1)
            }
            .frame(maxWidth: 200)
            .accessibilityIdentifier("add.media.subtitles")
        }
    }
}
