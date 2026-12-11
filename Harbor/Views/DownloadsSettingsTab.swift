import SwiftUI

struct DownloadsSettingsTab: View {
    let settings: AppSettingsStore
    @State private var showsAdvanced = false

    var body: some View {
        @Bindable var settings = settings

        Form {
            Section("Save Locations") {
                DestinationFolderRow(
                    title: "Regular Downloads",
                    path: settings.defaultDestinationPath,
                    choose: settings.chooseDefaultDestination,
                    reveal: settings.revealDefaultDestination
                )

                DestinationFolderRow(
                    title: "Torrent Downloads",
                    path: settings.torrentDestinationPath,
                    choose: settings.chooseTorrentDestination,
                    reveal: settings.revealTorrentDestination
                )
            }

            TagFolderSettings(settings: settings)

            Section("Downloading") {
                Toggle("Start downloads immediately", isOn: $settings.startDownloadsAutomatically)
                    .accessibilityIdentifier("settings.downloads.startImmediately")
                Stepper(value: $settings.maxConcurrentDownloads, in: AppSettingsStore.maxConcurrentDownloadsRange) {
                    LabeledContent("Maximum active downloads", value: "\(settings.maxConcurrentDownloads)")
                }
                Toggle("Prevent sleep while downloading", isOn: $settings.preventSleepWhileDownloading)
            }

            Section("Download List") {
                Toggle("Remove completed downloads from the list", isOn: $settings.removeCompletedDownloadsAutomatically)
                Text("Downloaded files are kept. Torrents stay listed until seeding stops. Watched .torrent files move to Trash to prevent another import.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("Import") {
                Toggle("Import links from a file (Experimental)", isOn: $settings.manifestImportEnabled)
                    .accessibilityIdentifier("settings.downloads.manifest")
                if settings.manifestImportEnabled {
                    Text("One download link per line.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                DisclosureGroup("Advanced", isExpanded: $showsAdvanced) {
                    Toggle(
                        "Use custom temporary-file location",
                        isOn: Binding(
                            get: { settings.usesCustomDownloadStaging },
                            set: { enabled in
                                if enabled {
                                    settings.enableCustomDownloadStaging()
                                } else {
                                    settings.useDefaultDownloadStaging()
                                }
                            }
                        )
                    )

                    if settings.usesCustomDownloadStaging {
                        DestinationFolderRow(
                            title: "Temporary files",
                            path: settings.downloadStagingRootURL.path,
                            choose: settings.chooseDownloadStaging,
                            reveal: settings.revealDownloadStaging
                        )

                        Text("Applies to new downloads.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .harborSurface()
    }
}

private struct TagFolderSettings: View {
    let settings: AppSettingsStore
    @State private var tag = ""

    var body: some View {
        Section("Tag Folders") {
            ForEach(settings.tagFolders.keys.sorted(), id: \.self) { key in
                if let path = settings.tagFolders[key] {
                    HStack {
                        Text("#" + key)
                        Spacer()
                        Button { chooseFolder(for: key) } label: {
                            Text(path).lineLimit(1).truncationMode(.head)
                        }
                        .buttonStyle(.link)
                        .help(path)
                        Button("Remove Folder Rule", systemImage: "minus.circle") {
                            settings.tagFolders[key] = nil
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                    }
                }
            }
            HStack {
                TextField("Tag", text: $tag)
                Button("Choose Folder…") {
                    if let name = DownloadTags.normalized([tag]).first {
                        chooseFolder(for: DownloadTags.key(name))
                    }
                }
                .disabled(DownloadTags.normalized([tag]).isEmpty)
            }
        }
    }

    private func chooseFolder(for key: String) {
        let current = settings.tagFolders[key].map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let folder = FolderSelectionService.chooseFolder(startingAt: current ?? settings.defaultDestinationURL) {
            settings.tagFolders[key] = folder.path
            tag = ""
        }
    }
}
