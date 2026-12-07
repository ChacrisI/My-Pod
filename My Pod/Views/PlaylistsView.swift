import SwiftUI
import UniformTypeIdentifiers

private let wholeLibraryPlaylistReason =
    "Sync is set to your entire music library, so every playlist goes. Change it in General to pick what syncs."

struct PlaylistsView: View {
    @Bindable var playlistStore: PlaylistStore
    @Bindable var libraryStore: MusicLibraryStore

    @State private var selection: URL?
    @State private var draft: PlaylistDraft?
    @State private var showRecent = false
    @State private var playlistToDelete: Playlist?
    @State private var errorMessage: String?
    @State private var errorTitle = "Could Not Open Playlist"

    var body: some View {
        HSplitView {
            // Give the split view stable sizing inputs, independent of the
            // selected playlist, its title and its track list.
            GeometryReader { _ in
                playlistList
            }
            .frame(minWidth: 280, idealWidth: 450)

            GeometryReader { _ in
                detail
            }
            .frame(minWidth: 360, idealWidth: 450)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .sheet(item: $draft) { draft in
            PlaylistEditor(draft: draft, store: playlistStore, library: libraryStore.library)
        }
        .sheet(isPresented: $showRecent) {
            if let root = libraryStore.libraryRoot {
                RecentPlaylistSheet(root: root, store: playlistStore)
            }
        }
        .confirmationDialog("Delete Playlist?", isPresented: Binding(
            get: { playlistToDelete != nil }, set: { if !$0 { playlistToDelete = nil } }
        ), titleVisibility: .visible, presenting: playlistToDelete) { playlist in
            Button("Move to Trash", role: .destructive) { delete(playlist) }
        } message: { playlist in
            Text("Move “\(playlist.name)” to the Trash? The song files will stay in your library.")
        }
        .alert(errorTitle, isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func newPlaylist() {
        draft = PlaylistDraft(name: "Untitled Playlist", entries: [], directory: playlistStore.directory)
    }

    private func edit(_ playlist: Playlist) {
        do {
            let bytes = try Data(contentsOf: playlist.fileURL)
            let parsed = try M3UParser.parse(bytes)
            let currentName = parsed.name.flatMap { $0.isEmpty ? nil : $0 }
                ?? playlist.fileURL.deletingPathExtension().lastPathComponent
            var original = playlist
            original.name = currentName
            draft = PlaylistDraft(name: currentName, entries: parsed.entries, directory: playlistStore.directory,
                                  original: original, originalBytes: bytes)
        } catch { showError("Could Not Open Playlist", error) }
    }

    private func importPlaylist() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["m3u", "m3u8"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let parsed = try M3UParser.parse(url, relativeTo: url.deletingLastPathComponent())
            guard !parsed.entries.contains(where: { $0.path.contains("://") && !$0.isAbsolute }) else {
                throw PlaylistFileError.message("This editor imports playlists with local file paths.")
            }
            draft = PlaylistDraft(name: parsed.name ?? url.deletingPathExtension().lastPathComponent,
                                  entries: parsed.entries, directory: playlistStore.directory)
        } catch { showError("Could Not Open Playlist", error) }
    }

    private func delete(_ playlist: Playlist) {
        do {
            try playlistStore.delete(id: playlist.id)
            if selection == playlist.fileURL { selection = nil }
        } catch {
            showError("Could Not Delete Playlist", error)
        }
    }

    private func showError(_ title: String, _ error: Error) {
        errorTitle = title
        errorMessage = error.localizedDescription
    }

    // MARK: - Left: list of playlists

    private var playlistList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TristateCheckbox(
                    state: libraryStore.selectionIsLocked ? .on : playlistStore.selectionState,
                    locked: libraryStore.selectionIsLocked,
                    lockReason: wholeLibraryPlaylistReason
                ) {
                    // Same rule as the library tree: mixed resolves to on.
                    if playlistStore.selectionState == .on {
                        playlistStore.clearSelection()
                    } else {
                        playlistStore.selectAll()
                    }
                }
                .help("Check every playlist for sync")
                .disabled(playlistStore.playlists.isEmpty)

                Text("Playlists")
                    .font(.headline)

                Spacer()

                if playlistStore.newCount > 0 {
                    Label("\(playlistStore.newCount) new", systemImage: "circle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                        .imageScale(.small)
                        .monospacedDigit()
                        .help("Playlists that aren't on the iPod yet")
                }

                Button(action: newPlaylist) {
                    Label("New Playlist", systemImage: "plus")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("New Playlist")

                Button {
                    showRecent = true
                } label: {
                    Label("Detect Recent Add", systemImage: "clock.arrow.circlepath")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Detect Recent Add")
                .disabled(libraryStore.libraryRoot == nil)

                Menu {
                    Button("Import Playlist…", action: importPlaylist)
                    Divider()
                    Button("Select All") { playlistStore.selectAll() }
                        .disabled(playlistStore.playlists.isEmpty || libraryStore.selectionIsLocked)
                    Button("Deselect All") { playlistStore.clearSelection() }
                        .disabled(playlistStore.selectionCount == 0 || libraryStore.selectionIsLocked)
                    Divider()
                    Toggle("Select new playlists automatically", isOn: $playlistStore.autoSelectNewPlaylists)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Selection options")

                Button {
                    Log.ui.info("user refreshed playlists")
                    playlistStore.reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Re-read the playlist folder — use this after editing a .m3u file elsewhere")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            if playlistStore.playlists.isEmpty {
                emptyFolderState
            } else {
                List(selection: $selection) {
                    ForEach(playlistStore.playlists) { playlist in
                        PlaylistRow(
                            playlist: playlist,
                            checkState: isChecked(playlist) ? .on : .off,
                            locked: libraryStore.selectionIsLocked,
                            isNew: playlistStore.isNew(playlist),
                            onToggle: { playlistStore.toggleSelected(playlist) },
                            onDelete: { playlistToDelete = playlist }
                        )
                        .tag(playlist.fileURL)
                        .listRowSeparator(.hidden)
                        .contextMenu {
                            Button(playlistStore.isSelected(playlist) ? "Don't Sync" : "Sync to iPod") {
                                playlistStore.toggleSelected(playlist)
                            }
                            .disabled(libraryStore.selectionIsLocked)
                            Divider()
                            Button("Show in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([playlist.fileURL])
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }

            HStack {
                Text(libraryStore.selectionIsLocked
                     ? "All \(playlistStore.playlists.count) syncing"
                     : "\(playlistStore.selectionCount) of \(playlistStore.playlists.count) selected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .help("Only checked playlists are written to the iPod")
                Spacer()
                Text(playlistStore.directory.path)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .truncationMode(.middle)
                    .lineLimit(1)
                    .help(playlistStore.directory.path)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .overlay(alignment: .top) { Divider() }
        }
    }

    private var emptyFolderState: some View {
        VStack(spacing: 10) {
            Image(systemName: "music.note.list")
                .font(.system(size: 40))
                .foregroundStyle(.tertiary)
            Text("No playlists")
                .font(.headline)
            Text("Create a playlist or import an existing M3U or M3U8 file.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Right: selected playlist contents

    @ViewBuilder
    private var detail: some View {
        if let url = selection, let playlist = playlistStore.playlists.first(where: { $0.fileURL == url }) {
            PlaylistDetailView(
                playlist: playlist,
                isChecked: isChecked(playlist),
                isNew: playlistStore.isNew(playlist),
                libraryStore: libraryStore,
                onEdit: { edit(playlist) }
            )
            .id(playlist.fileURL)
        } else {
            ContentUnavailableView(
                "Select a Playlist",
                systemImage: "music.note.list",
                description: Text("Choose a playlist to see its tracks and sync status.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Whole-library mode syncs every playlist, so the row reads as checked
    /// even though nothing is stored in the playlist store's selection.
    private func isChecked(_ playlist: Playlist) -> Bool {
        libraryStore.selectionIsLocked || playlistStore.isSelected(playlist)
    }

}

private struct PlaylistRow: View {
    let playlist: Playlist
    let checkState: SelectionCheckState
    let locked: Bool
    let isNew: Bool
    let onToggle: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TristateCheckbox(
                state: checkState,
                locked: locked,
                lockReason: wholeLibraryPlaylistReason,
                toggle: onToggle
            )
            Image(systemName: "music.note.list").foregroundStyle(.secondary)
            Text(playlist.name)
                .lineLimit(1)
                .foregroundStyle(checkState == .on ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            if isNew {
                Image(systemName: "circle.fill")
                    .font(.system(size: 6))
                    .foregroundStyle(Color.accentColor)
                    .help("Not on the iPod yet")
            }
            Spacer()
            Text("\(playlist.trackCount)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Delete \(playlist.name)")
            .help("Delete Playlist…")
        }
    }
}

private struct PlaylistDetailView: View {
    let playlist: Playlist
    let isChecked: Bool
    let isNew: Bool
    let libraryStore: MusicLibraryStore
    let onEdit: () -> Void

    var body: some View {
        let entries = playlist.entries.map { entry in
            let url = entry.resolvedURL(libraryRoot: libraryStore.libraryRoot)
            return (entry: entry, url: url, track: libraryStore.track(matchingFilePath: url.path))
        }
        let unmatched = entries.count { $0.track == nil }

        VStack(spacing: 0) {
            header
            Divider()

            if entries.isEmpty {
                ContentUnavailableView(
                    "No Tracks",
                    systemImage: "music.note",
                    description: Text("Click Edit to add tracks.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if unmatched > 0 {
                    Label("\(unmatched) of \(entries.count) tracks couldn’t be matched to the music library",
                          systemImage: "exclamationmark.circle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                    Divider()
                }

                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.element.entry.id) { offset, item in
                            PlaylistDetailTrackRow(
                                position: offset + 1,
                                entry: item.entry,
                                url: item.url,
                                track: item.track
                            )
                            if offset + 1 < entries.count {
                                Divider().padding(.leading, 52)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "music.note.list")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 38, height: 38)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(playlist.name)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                    .help(playlist.name)
                    .accessibilityAddTraits(.isHeader)

                Text(playlist.trackCount == 1 ? "1 track" : "\(playlist.trackCount) tracks")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 4) {
                Button("Edit", action: onEdit)
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Edit Playlist")
                    .help("Edit this playlist")

                Label(isChecked ? "Selected for sync" : "Not selected for sync",
                      systemImage: isChecked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isChecked ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                if isNew {
                    Text("Not on iPod yet")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Label(playlist.fileURL.lastPathComponent, systemImage: "doc")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(playlist.fileURL.path)
            Spacer(minLength: 0)
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([playlist.fileURL])
            }
            .buttonStyle(.borderless)
            .fixedSize()
        }
        .font(.caption)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

private struct PlaylistDetailTrackRow: View {
    let position: Int
    let entry: PlaylistEntry
    let url: URL
    let track: LibraryTrack?

    var body: some View {
        let title = track?.title ?? entry.displayTitle
        let subtitle = track.map { "\($0.artist) — \($0.album)" } ?? entry.displayArtistAlbum

        HStack(spacing: 10) {
            Text(position, format: .number)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .trailing)
                .accessibilityLabel("Track \(position)")

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !FileManager.default.fileExists(atPath: url.path) {
                status("File missing", icon: "exclamationmark.triangle")
            } else if track == nil {
                status("Not in library", icon: "music.note")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .frame(minHeight: 38)
        .help([title, subtitle, entry.path].filter { !$0.isEmpty }.joined(separator: "\n"))
    }

    private func status(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.caption)
            .foregroundStyle(.orange)
            .fixedSize()
    }
}
