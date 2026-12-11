import SwiftUI
import UniformTypeIdentifiers

private nonisolated struct QueuedDownloadDrag: Codable, Transferable {
    let id: UUID
    static let sessionID = UUID()
    var session = sessionID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "co.hapy.harbor.queued-download", conformingTo: .data))
    }
}

struct DownloadsContentView: View {
    let center: DownloadCenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage("downloads.table.columnCustomization")
    private var columnCustomization = TableColumnCustomization<DownloadItem>()
    @State private var pendingDataRemovalIDs: Set<UUID> = []

    var body: some View {
        @Bindable var center = center
        let downloads = center.filteredDownloads

        VStack(spacing: 0) {
            if !center.selectedTags.isEmpty {
                DownloadTagFilterBar(center: center)
            }
            if downloads.isEmpty {
                emptyState
            } else {
                Table(
                    of: DownloadItem.self,
                    selection: downloadSelection,
                    sortOrder: $center.sortOrder,
                    columnCustomization: $columnCustomization
                ) {
                    TableColumn("Name", value: \.displayName) { item in
                        DownloadNameCell(item: item)
                            .accessibilityIdentifier(HarborAccessibility.downloadRow(item.id))
                    }
                    .width(min: 160, ideal: 240)
                    .customizationID("name")
                    .defaultVisibility(.visible)
                    .disabledCustomizationBehavior(.visibility)

                    TableColumn("Status", value: \.status.rawValue) { item in
                        DownloadStatusBadge(status: item.status, downloadID: item.id)
                    }
                    .width(min: 50, ideal: 135)
                    .customizationID("status")
                    .defaultVisibility(.visible)

                    TableColumn("Transfer", value: \.progress) { item in
                        DownloadTransferCell(item: item)
                    }
                    .width(min: 150, ideal: 190)
                    .customizationID("transfer")
                    .defaultVisibility(.visible)

                    TableColumn("Source", value: \.sourceDisplayText) { item in
                        DownloadSourceCell(item: item)
                    }
                    .width(min: 90, ideal: 120)
                    .customizationID("source")
                    .defaultVisibility(.visible)

                    TableColumn("Speed", value: \.displayedSpeedBytesPerSecond) { item in
                        HStack(spacing: 6) {
                            if let mode = center.differingTrafficModeOverride(for: item) {
                                Image(systemName: mode.systemImage)
                                    .symbolVariant(.fill)
                                    .foregroundStyle(.secondary)
                                    .help(Text(mode.title))
                                    .accessibilityLabel(Text(mode.title))
                            }
                            Text(
                                item.status == .seeding
                                    ? DownloadFormatting.throughputString(item.uploadBytesPerSecond)
                                    : item.speedText
                            )
                            .monospacedDigit()
                        }
                    }
                    .width(min: 100, ideal: 140)
                    .customizationID("speed")
                    .defaultVisibility(.visible)

                    TableColumn("Created", value: \.createdAt) { item in
                        Text(DownloadFormatting.dateString(item.createdAt))
                            .font(.caption)
                    }
                    .width(min: 110, ideal: 170)
                    .customizationID("created")
                    .defaultVisibility(.visible)
                } rows: {
                    ForEach(downloads) { item in
                        if item.status == .queued {
                            TableRow(item)
                                .draggable(QueuedDownloadDrag(id: item.id))
                                .dropDestination(for: QueuedDownloadDrag.self) { items in
                                    guard items.allSatisfy({ $0.session == QueuedDownloadDrag.sessionID }),
                                          let target = downloads.firstIndex(where: { $0.id == item.id }) else { return }
                                    let ids = Set(items.map(\.id))
                                    let movingDown = downloads.prefix(target).contains { ids.contains($0.id) }
                                    center.moveQueuedDownloads(in: downloads, ids: ids, to: movingDown ? target + 1 : target)
                                }
                        } else {
                            TableRow(item)
                        }
                    }
                    .dropDestination(for: QueuedDownloadDrag.self) { index, items in
                        guard items.allSatisfy({ $0.session == QueuedDownloadDrag.sessionID }) else { return }
                        center.moveQueuedDownloads(in: downloads, ids: Set(items.map(\.id)), to: index)
                    }
                }
                .contextMenu(forSelectionType: UUID.self) { ids in
                    if !ids.isEmpty {
                        if ids.count == 1, let id = ids.first {
                            queueActions(for: id, in: downloads)
                        }
                        DownloadSelectionActions(
                            center: center,
                            ids: ids,
                            singleItem: ids.count == 1 ? downloads.first { ids.contains($0.id) } : nil
                        ) { pendingDataRemovalIDs = $0 }
                    }
                } primaryAction: { ids in
                    center.openFinishedDownloads(ids: ids)
                }
                .harborSurface()
                .accessibilityIdentifier(HarborAccessibility.downloadsTable)
            }
        }
        .navigationTitle(center.selectedFilter.title)
        .modifier(DownloadDataRemovalConfirmation(center: center, ids: $pendingDataRemovalIDs))
    }

    @ViewBuilder
    private func queueActions(for id: UUID, in downloads: [DownloadItem]) -> some View {
        let queue = downloads.filter { $0.status == .queued }.sorted(by: DownloadItem.precedesInQueue)
        if queue.count > 1, let index = queue.firstIndex(where: { $0.id == id }) {
            if !center.sortOrder.isEmpty {
                Button("Show Queue Order") { center.sortOrder = [] }
            }
            Button("Move to Top") {
                center.moveQueuedDownloads(in: queue, ids: [id], to: 0)
            }.disabled(index == 0)
            Button("Move Up") {
                center.moveQueuedDownloads(in: queue, ids: [id], to: index - 1)
            }.disabled(index == 0)
            Button("Move Down") {
                center.moveQueuedDownloads(in: queue, ids: [id], to: index + 2)
            }.disabled(index == queue.count - 1)
            Button("Move to Bottom") {
                center.moveQueuedDownloads(in: queue, ids: [id], to: queue.count)
            }.disabled(index == queue.count - 1)
            Divider()
        }
    }

    private var downloadSelection: Binding<Set<UUID>> {
        Binding(
            get: { center.selectedDownloadIDs },
            set: { ids in
                let changesInspectorVisibility = center.selectedDownloadIDs.isEmpty != ids.isEmpty
                // Animate the original selection update, not a later onChange callback.
                withAnimation(changesInspectorVisibility && reduceMotion == false ? .default : nil) {
                    center.selectedDownloadIDs = ids
                }
            }
        )
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(emptyTitle, systemImage: emptyImage)
        } description: {
            Text(emptyDescription)
        } actions: {
            Button {
                center.presentAddSheet()
            } label: {
                Label("Add Download", systemImage: "plus")
            }
            .buttonStyle(LiquidPillButtonStyle(prominent: true))
            .accessibilityIdentifier(HarborAccessibility.newDownload)
            .disabled(center.canAddDownloads == false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyTitle: LocalizedStringResource {
        if !center.selectedTags.isEmpty || !center.searchText.isEmpty {
            return "No Matching Downloads"
        }
        return switch center.selectedFilter {
        case .all:
            "No Downloads Yet"
        case .active:
            "Nothing Running"
        case .paused:
            "No Paused Downloads"
        case .completed:
            "Nothing Completed"
        case .failed:
            "No Failures"
        case .cancelled:
            "No Cancelled Downloads"
        }
    }

    private var emptyImage: String {
        center.selectedFilter.systemImage
    }

    private var emptyDescription: LocalizedStringResource {
        if !center.selectedTags.isEmpty || !center.searchText.isEmpty {
            return "No downloads match the selected status, tags, and search. Change or clear the filters to see more downloads."
        }
        return switch center.selectedFilter {
        case .all:
            "Paste an HTTP or HTTPS URL to start building your queue."
        case .active:
            "Queued and running transfers appear here."
        case .paused:
            "Paused transfers and browser-required downloads stay here until you continue them."
        case .completed:
            "Finished files will stay listed until you clear them."
        case .failed:
            "Network or filesystem errors surface here with retry support."
        case .cancelled:
            "Cancelled items stay in history until you remove them."
        }
    }

}

private struct DownloadNameCell: View {
    let item: DownloadItem

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if item.status == .queued {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                    .help("Drag to change queue order")
            } else {
                Image(systemName: item.sourceBadgeImage)
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(item.displayName)
                    .fontWeight(.medium)
                    .lineLimit(1)

                Text(item.scheduledStart.map { $0.formatted(date: .abbreviated, time: .shortened) }
                     ?? item.partialTorrentSelectionText ?? item.sourceDisplayText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

private struct DownloadTransferCell: View {
    let item: DownloadItem

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            progressView

            Text(transferSummary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private var transferSummary: String {
        if item.status == .seeding {
            return "↑ \(item.uploadedText) • \(item.shareRatioText) ratio"
        }

        if item.status == .downloading, let eta = item.etaText {
            return String(localized: "\(item.progressText) • ETA \(eta)", comment: "Download progress followed by estimated time remaining")
        }

        return item.progressText
    }

    @ViewBuilder
    private var progressView: some View {
        if let progressValue = item.progressValue {
            ProgressView(value: progressValue, total: 1)
                .progressViewStyle(.linear)
        } else if item.status == .downloading || item.status == .preparing {
            ProgressView()
                .controlSize(.small)
        } else {
            ProgressView(value: item.progress, total: 1)
                .progressViewStyle(.linear)
        }
    }
}

private struct DownloadSourceCell: View {
    let item: DownloadItem

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.sourceBadgeTitle)
                .lineLimit(1)

            Text(item.sourceHost)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}
