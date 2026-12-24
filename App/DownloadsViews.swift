import AppKit
import MergeKit
import SwiftUI

enum DownloadScope {
    case active
    case completed
}

private enum DownloadSort: String, CaseIterable, Identifiable {
    case recent, oldest, name, size
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recent: return "Newest first"
        case .oldest: return "Oldest first"
        case .name: return "Name"
        case .size: return "Size"
        }
    }
}

private enum StatusFilter: String, CaseIterable, Identifiable {
    case all, downloading, paused, failed
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "All"
        case .downloading: return "Active"
        case .paused: return "Paused"
        case .failed: return "Failed"
        }
    }
}

struct DownloadsPage: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var state: AppState
    var scope: DownloadScope
    var onNewDownload: () -> Void
    var onBatchDownload: () -> Void

    @State private var search = ""
    @State private var filter: StatusFilter = .all
    @State private var categoryFilter: DownloadCategory? = nil
    @State private var sort: DownloadSort = .recent
    @State private var selectionMode = false
    @State private var selected: Set<UUID> = []
    @State private var confirmDelete = false
    @State private var confirmClear = false
    @State private var refreshTarget: DownloadItem? = nil
    @State private var checksumTarget: DownloadItem? = nil

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider().overlay(Palette.cardBorder(scheme, opacity: 0.08))
            summary

            if scope == .active, let clipURL = clipboardURL {
                clipboardBanner(clipURL)
            }

            if items.isEmpty {
                EmptyDownloads(scope: scope, onNewDownload: onNewDownload, onBatchDownload: onBatchDownload)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 9) {
                        ForEach(items) { item in
                            DownloadCard(
                                state: state,
                                item: item,
                                selectionMode: selectionMode,
                                isSelected: selected.contains(item.id),
                                onToggle: {
                                    if selected.contains(item.id) { selected.remove(item.id) }
                                    else { selected.insert(item.id) }
                                },
                                onRefreshLink: { refreshTarget = item },
                                onVerifyChecksum: { checksumTarget = item }
                            )
                        }
                    }
                    .padding(16)
                }
            }
        }
        .sheet(item: $refreshTarget) { item in
            RefreshLinkSheet(state: state, item: item)
        }
        .sheet(item: $checksumTarget) { item in
            VerifyChecksumSheet(state: state, item: item)
        }
        .confirmationDialog("Delete selected downloads?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Remove from list") {
                state.deleteDownloads(selected, removeFiles: false)
                finishSelection()
            }
            Button("Delete files too", role: .destructive) {
                state.deleteDownloads(selected, removeFiles: true)
                finishSelection()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(selected.count) item(s) selected.")
        }
        .confirmationDialog("Clear completed downloads?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Keep files, clear list") { state.clearCompletedDownloads() }
            Button("Delete files too", role: .destructive) { state.clearAllHistory(removeFiles: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can keep the downloaded files on disk.")
        }
    }

    private func clipboardBanner(_ url: URL) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.on.clipboard.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.readable(Palette.accent, scheme: scheme))
            Text("Link in clipboard:")
                .font(.system(size: 11, weight: .semibold))
            Text(url.host ?? url.absoluteString)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button("Download now") {
                state.addDownload(url: url)
                state.showToast("Added from clipboard")
            }
            .buttonStyle(GlassButtonStyle(tint: Palette.accent, isProminent: true))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Palette.accent.opacity(0.08))
        .overlay(Rectangle().fill(Palette.accent.opacity(0.20)).frame(height: 1), alignment: .bottom)
    }

    @ViewBuilder
    private var toolbar: some View {
        if selectionMode {
            HStack(spacing: 10) {
                Button {
                    selected = (selected.count == items.count) ? [] : Set(items.map(\.id))
                } label: {
                    Image(systemName: selected.count == items.count && !items.isEmpty ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14))
                        .foregroundStyle(selected.isEmpty ? Color.secondary : Palette.accent)
                }
                .buttonStyle(.plain)

                Text("\(selected.count) selected")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Resume") { state.resumeDownloads(selected) }
                    .buttonStyle(GlassButtonStyle())
                    .disabled(selected.isEmpty)
                Button("Pause") { state.pauseDownloads(selected) }
                    .buttonStyle(GlassButtonStyle())
                    .disabled(selected.isEmpty)
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label("Delete", systemImage: "trash")
                }
                .buttonStyle(GlassButtonStyle(tint: Palette.rose))
                .disabled(selected.isEmpty)
                Button("Done") { finishSelection() }
                    .buttonStyle(GlassButtonStyle(tint: Palette.accent, isProminent: true))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        } else {
            HStack(spacing: 8) {
                SearchField(text: $search, placeholder: scope == .completed ? "Search history" : "Search downloads")

                if scope == .active {
                    StatusFilterBar(selection: $filter, counts: filterCounts)
                } else {
                    Menu {
                        Button("All Categories") { categoryFilter = nil }
                        Divider()
                        ForEach(DownloadCategory.allCases) { cat in
                            Button(cat.rawValue) { categoryFilter = cat }
                        }
                    } label: {
                        Label(categoryFilter?.rawValue ?? "Category", systemImage: "line.3.horizontal.decrease.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                Spacer(minLength: 4)

                if scope == .active {
                    speedLimitMenu
                }

                Menu {
                    ForEach(DownloadSort.allCases) { option in
                        Button {
                            sort = option
                        } label: {
                            if sort == option { Label(option.title, systemImage: "checkmark") }
                            else { Text(option.title) }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Sort downloads")

                if !items.isEmpty {
                    Button {
                        withAnimation(Motion.morph) {
                            selectionMode = true
                            selected.removeAll()
                        }
                    } label: { Image(systemName: "checkmark.circle") }
                    .buttonStyle(IconActionStyle())
                    .help("Select multiple")
                }

                if scope == .active {
                    if state.pausedDownloadsCount > 0 || state.failedDownloadsCount > 0 {
                        Button { state.resumeAllDownloads() } label: { Image(systemName: "play.fill") }
                            .buttonStyle(IconActionStyle(tint: Palette.mint))
                            .help("Resume all (Cmd+Opt+R)")
                    }
                    if state.activeDownloadsCount > 0 {
                        Button { state.pauseAllDownloads() } label: { Image(systemName: "pause.fill") }
                            .buttonStyle(IconActionStyle(tint: Palette.amber))
                            .help("Pause all (Cmd+Opt+P)")
                    }
                    Button(action: onBatchDownload) {
                        Image(systemName: "list.bullet.rectangle")
                    }
                    .buttonStyle(IconActionStyle())
                    .help("Batch import links (Cmd+Shift+N)")
                } else {
                    Button { state.openDefaultDownloadFolder() } label: { Image(systemName: "folder") }
                        .buttonStyle(IconActionStyle())
                        .help("Open downloads folder")
                    if state.completedDownloadsCount > 0 {
                        Button(role: .destructive) { confirmClear = true } label: { Image(systemName: "trash") }
                            .buttonStyle(IconActionStyle(tint: Palette.rose))
                            .help("Clear history")
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
        }
    }

    private var speedLimitMenu: some View {
        let presets: [(String, Int64)] = [
            ("Unlimited", 0),
            ("500 KB/s", 500_000),
            ("1 MB/s", 1_000_000),
            ("2 MB/s", 2_000_000),
            ("5 MB/s", 5_000_000),
            ("10 MB/s", 10_000_000)
        ]
        let activeLabel = presets.first(where: { $0.1 == state.speedLimitBytesPerSec })?.0 ?? ByteFormat.rate(Double(state.speedLimitBytesPerSec))
        return Menu {
            ForEach(presets, id: \.1) { label, bytes in
                Button {
                    state.speedLimitBytesPerSec = bytes
                } label: {
                    if state.speedLimitBytesPerSec == bytes {
                        Label(label, systemImage: "checkmark")
                    } else {
                        Text(label)
                    }
                }
            }
        } label: {
            Label(state.speedLimitBytesPerSec == 0 ? "No Cap" : activeLabel, systemImage: "speedometer")
                .font(.system(size: 10.5, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Global download speed limit")
    }

    @ViewBuilder
    private var summary: some View {
        if !items.isEmpty {
            let totalSpeed = items.reduce(0.0) { $0 + $1.speedBytesPerSec }
            let downloaded = items.reduce(Int64(0)) { $0 + max(0, $1.downloadedBytes) }
            let total = items.reduce(Int64(0)) { $0 + max($1.totalBytes, $1.downloadedBytes) }

            HStack(spacing: 8) {
                Text("\(items.count) item\(items.count == 1 ? "" : "s")")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                if total > 0 {
                    Text("-").foregroundStyle(.secondary.opacity(0.4))
                    Text(scope == .active ? "\(ByteFormat.size(downloaded)) of \(ByteFormat.size(total))" : ByteFormat.size(total))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if totalSpeed > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.down").font(.system(size: 9, weight: .bold))
                        Text(ByteFormat.rate(totalSpeed))
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(Palette.readable(Palette.accent, scheme: scheme))
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
    }

    private var filterCounts: [StatusFilter: Int] {
        let active = state.downloads.filter { $0.status != .completed }
        return [
            .all: active.count,
            .downloading: state.activeDownloadsCount,
            .paused: state.pausedDownloadsCount,
            .failed: state.failedDownloadsCount
        ]
    }

    private var items: [DownloadItem] {
        var list = state.downloads
        switch scope {
        case .active:
            list = list.filter { $0.status != .completed }
            switch filter {
            case .all: break
            case .downloading: list = list.filter { $0.status.isActive }
            case .paused: list = list.filter { $0.status == .paused }
            case .failed: list = list.filter { $0.status.isFailed }
            }
        case .completed:
            list = list.filter { $0.status == .completed }
            if let categoryFilter {
                list = list.filter { $0.category == categoryFilter }
            }
        }

        let keyword = search.trimmingCharacters(in: .whitespaces)
        if !keyword.isEmpty {
            list = list.filter {
                $0.filename.localizedCaseInsensitiveContains(keyword)
                    || $0.url.absoluteString.localizedCaseInsensitiveContains(keyword)
            }
        }

        switch sort {
        case .recent: list.sort { $0.addedDate > $1.addedDate }
        case .oldest: list.sort { $0.addedDate < $1.addedDate }
        case .name: list.sort { $0.filename.localizedStandardCompare($1.filename) == .orderedAscending }
        case .size: list.sort { $0.totalBytes > $1.totalBytes }
        }
        return list
    }

    private var clipboardURL: URL? {
        guard let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: text),
              let s = url.scheme?.lowercased(),
              s == "http" || s == "https",
              !state.downloads.contains(where: { $0.url == url }) else {
            return nil
        }
        // Only suggest URLs that look like files/downloads to avoid nagging on random web links.
        let ext = url.pathExtension.lowercased()
        let downloadExts: Set<String> = ["zip", "dmg", "pkg", "iso", "tar", "gz", "7z", "rar", "mp4", "mkv", "mov", "pdf", "exe", "msi", "apk", "deb", "bin", "safetensors", "gguf"]
        return downloadExts.contains(ext) ? url : nil
    }

    private func finishSelection() {
        withAnimation(Motion.morph) {
            selectionMode = false
            selected.removeAll()
        }
    }
}

// MARK: - Download Card

struct DownloadCard: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var state: AppState
    var item: DownloadItem
    var selectionMode: Bool = false
    var isSelected: Bool = false
    var onToggle: (() -> Void)? = nil
    var onRefreshLink: (() -> Void)? = nil
    var onVerifyChecksum: (() -> Void)? = nil

    @State private var hover = false

    var body: some View {
        let chunks = item.snapshotChunks()
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 11) {
                if selectionMode {
                    Button { onToggle?() } label: {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 15))
                            .foregroundStyle(isSelected ? Palette.accent : Color.secondary)
                    }
                    .buttonStyle(.plain)
                }

                FileGlyph(filename: item.filename)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(item.filename)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        StatusPill(text: shortStatus, color: Palette.forStatus(item.status))
                        if item.stolenSplits > 0 {
                            StatusPill(text: "\(item.stolenSplits) split\(item.stolenSplits == 1 ? "" : "s")", color: Palette.cyan, showsDot: false)
                        }
                        if item.linkPolicy != .allLinks {
                            StatusPill(text: item.linkPolicy.title, color: Palette.amber, showsDot: false)
                        }
                        if let match = item.checksumMatches {
                            StatusPill(text: match ? "SHA OK" : "Hash Fail", color: match ? Palette.mint : Palette.rose, showsDot: false)
                        }
                    }

                    Text(metaLine(chunks: chunks))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                HStack(spacing: 5) { primaryAction }
                    .opacity(hover || selectionMode ? 1 : 0.7)

                Menu { menuItems } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 24, height: 24)
            }

            if showsProgress {
                ProgressTrack(
                    progress: item.progress,
                    tint: Palette.forStatus(item.status),
                    animated: item.status == .downloading
                )
                if chunks.count > 1 {
                    ChunkStrip(chunks: chunks)
                }
            }

            if case .failed(let reason) = item.status {
                failureRow(reason: reason)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isSelected ? Palette.accent.opacity(0.10) : Palette.cardFill(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isSelected ? Palette.accent.opacity(0.55) : Palette.cardBorder(scheme, opacity: hover ? 0.14 : 0.08), lineWidth: 0.8)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(Motion.fade) { hover = hovering }
        }
        .onTapGesture {
            if selectionMode { onToggle?() }
        }
        .contextMenu { menuItems }
    }

    private var showsProgress: Bool {
        switch item.status {
        case .downloading, .paused, .queued, .probing: return true
        default: return false
        }
    }

    private var shortStatus: String {
        switch item.status {
        case .completed: return "Done"
        case .downloading: return "Downloading"
        case .paused: return "Paused"
        case .probing: return "Preparing"
        case .queued: return "Queued"
        case .failed: return "Failed"
        }
    }

    private func metaLine(chunks: [ChunkState]) -> String {
        var parts: [String] = []
        if item.totalBytes > 0 {
            parts.append("\(ByteFormat.size(item.downloadedBytes)) of \(ByteFormat.size(item.totalBytes))")
        } else if item.downloadedBytes > 0 {
            parts.append(ByteFormat.size(item.downloadedBytes))
        }
        if item.speedBytesPerSec > 1024 {
            parts.append(ByteFormat.rate(item.speedBytesPerSec))
        } else if item.status == .completed && item.averageSpeedBytesPerSec > 1024 {
            parts.append("avg \(ByteFormat.rate(item.averageSpeedBytesPerSec))")
        }
        if let eta = item.etaSeconds, item.status == .downloading {
            parts.append("ETA \(ByteFormat.duration(eta))")
        }
        if chunks.count > 1 && item.status != .completed {
            let uniqueIfaces = Set(chunks.compactMap(\.assignedInterface))
            if uniqueIfaces.count > 1 {
                parts.append("\(uniqueIfaces.count) links · \(chunks.count) chunks")
            } else {
                parts.append("\(chunks.count) chunks")
            }
        }
        if parts.isEmpty {
            parts.append(item.url.host ?? "Waiting")
        }
        return parts.joined(separator: "  ·  ")
    }

    @ViewBuilder
    private var primaryAction: some View {
        switch item.status {
        case .downloading:
            Button { state.pauseDownload(item.id) } label: { Image(systemName: "pause.fill") }
                .buttonStyle(IconActionStyle())
                .help("Pause")
        case .paused, .failed:
            Button { state.resumeDownload(item.id) } label: { Image(systemName: "play.fill") }
                .buttonStyle(IconActionStyle(tint: Palette.mint))
                .help("Resume")
        case .completed:
            Button { state.openDownloadedFile(item) } label: { Image(systemName: "arrow.up.forward.app") }
                .buttonStyle(IconActionStyle())
                .help("Open")
        case .queued, .probing:
            ProgressView().controlSize(.mini).scaleEffect(0.7)
        }
    }

    private func failureRow(reason: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(Palette.readable(Palette.rose, scheme: scheme))
            Text(reason)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 4)
            if item.isExpiredLinkError, let onRefreshLink {
                Button("Refresh Link", action: onRefreshLink)
                    .buttonStyle(GlassButtonStyle(tint: Palette.amber, isProminent: true))
            }
            Button("Retry") { state.resumeDownload(item.id) }
                .buttonStyle(GlassButtonStyle(tint: Palette.rose))
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.rose.opacity(0.08)))
    }

    @ViewBuilder
    private var menuItems: some View {
        if item.status == .downloading {
            Button("Pause") { state.pauseDownload(item.id) }
        } else if item.status == .paused || item.status.isFailed {
            Button("Resume") { state.resumeDownload(item.id) }
            if let onRefreshLink {
                Button("Refresh Expired Link...") { onRefreshLink() }
            }
        } else if item.status == .completed {
            Button("Open") { state.openDownloadedFile(item) }
            if let onVerifyChecksum {
                Button("Verify SHA-256 / MD5...") { onVerifyChecksum() }
            } else {
                Button("Copy SHA-256") { state.verifyChecksum(item.id) }
            }
        }

        Button("Show in Finder") { state.revealInFinder(item) }
        Button("Copy URL") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.url.absoluteString, forType: .string)
        }
        Button("Copy as curl") {
            let cmd = "curl -L -C - -o \"\(item.filename)\" \"\(item.url.absoluteString)\""
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(cmd, forType: .string)
            state.showToast("Copied curl command")
        }

        if item.status == .completed || item.status.isFailed {
            Button("Restart") { state.restartDownload(item.id) }
        }

        Divider()
        Button("Remove from list", role: .destructive) { state.deleteDownload(item.id, removeFile: false) }
        Button("Delete file", role: .destructive) { state.deleteDownload(item.id, removeFile: true) }
    }
}

// MARK: - Progress Visuals

struct ProgressTrack: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var progress: Double
    var tint: Color
    var animated: Bool

    @State private var shimmer = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.subtleTrack(scheme))
                Capsule()
                    .fill(LinearGradient(colors: [tint, tint.opacity(0.62)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(4, geo.size.width * min(1, max(0, progress))))
                    .overlay(alignment: .trailing) {
                        if animated && !reduceMotion {
                            LinearGradient(
                                colors: [.clear, Color.white.opacity(0.55), .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: 46)
                            .offset(x: shimmer ? 6 : -52)
                            .clipShape(Capsule())
                        }
                    }
            }
            .clipShape(Capsule())
        }
        .frame(height: 6)
        .onAppear {
            guard animated && !reduceMotion else { return }
            withAnimation(.linear(duration: 1.8).repeatForever(autoreverses: false)) {
                shimmer = true
            }
        }
    }
}

struct ChunkStrip: View {
    @Environment(\.colorScheme) private var scheme
    var chunks: [ChunkState]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(chunks.prefix(32)) { chunk in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.subtleTrack(scheme))
                    Capsule()
                        .fill(color(for: chunk))
                        .scaleEffect(x: max(0.02, chunk.progress), y: 1, anchor: .leading)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 3.5)
                .help("Chunk \(chunk.id + 1) · \(chunk.assignedInterface ?? "auto") · \(Int(chunk.progress * 100))%")
            }
        }
    }

    private func color(for chunk: ChunkState) -> Color {
        if chunk.isCompleted { return Palette.mint }
        if let iface = chunk.assignedInterface {
            if iface.hasPrefix("feth") || iface == "en5" || iface == "en6" { return Palette.amber }
        }
        return Palette.accent
    }
}

struct FileGlyph: View {
    @Environment(\.colorScheme) private var scheme
    var filename: String

    var body: some View {
        let style = Self.style(for: filename)
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(style.color.opacity(0.14))
                .frame(width: 36, height: 36)
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(style.color.opacity(0.22), lineWidth: 0.7)
                .frame(width: 36, height: 36)
            Image(systemName: style.icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Palette.readable(style.color, scheme: scheme))
        }
    }

    static func style(for filename: String) -> (icon: String, color: Color) {
        switch DownloadCategory.classify(filename: filename) {
        case .archives: return ("doc.zipper", Palette.amber)
        case .installers: return ("opticaldiscdrive", Palette.violet)
        case .videos: return ("film", Palette.violet)
        case .audio: return ("waveform", Palette.rose)
        case .images: return ("photo", Palette.mint)
        case .documents: return ("doc.richtext", Palette.rose)
        case .code: return ("curlybraces", Palette.cyan)
        case .other: return ("arrow.down.doc", Palette.accent)
        }
    }
}

// MARK: - Toolbar Pieces

private struct SearchField: View {
    @Environment(\.colorScheme) private var scheme
    @Binding var text: String
    var placeholder: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(width: 170)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.cardFill(scheme)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.cardBorder(scheme, opacity: 0.08), lineWidth: 0.7))
    }
}

private struct StatusFilterBar: View {
    @Environment(\.colorScheme) private var scheme
    @Binding var selection: StatusFilter
    var counts: [StatusFilter: Int]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(StatusFilter.allCases) { option in
                let isSelected = selection == option
                Button {
                    withAnimation(Motion.snappy) { selection = option }
                } label: {
                    HStack(spacing: 4) {
                        Text(option.title)
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                        let count = counts[option] ?? 0
                        if count > 0, option != .all {
                            Text("\(count)")
                                .font(.system(size: 9.5, weight: .bold))
                                .monospacedDigit()
                        }
                    }
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background {
                        if isSelected {
                            Capsule().fill(scheme == .dark ? Color.white.opacity(0.11) : Color.white.opacity(0.9))
                                .overlay(Capsule().strokeBorder(Palette.cardBorder(scheme, opacity: 0.12), lineWidth: 0.6))
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Capsule().fill(Palette.cardFill(scheme)))
    }
}

private struct EmptyDownloads: View {
    @Environment(\.colorScheme) private var scheme
    var scope: DownloadScope
    var onNewDownload: () -> Void
    var onBatchDownload: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            ZStack {
                Circle()
                    .fill(Palette.accent.opacity(0.12))
                    .frame(width: 72, height: 72)
                Image(systemName: scope == .completed ? "clock.arrow.circlepath" : "arrow.down.circle")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(Palette.readable(Palette.accent, scheme: scheme))
            }
            VStack(spacing: 5) {
                Text(scope == .completed ? "No finished downloads yet" : "Nothing in the queue")
                    .font(.system(size: 14, weight: .semibold))
                Text(scope == .completed
                     ? "Completed transfers are kept here with SHA-256 verification."
                     : "Add a link, batch import a list, or send a download from your browser.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
            }
            HStack(spacing: 8) {
                if scope == .active {
                    Button("Batch Import", action: onBatchDownload)
                        .buttonStyle(GlassButtonStyle())
                }
                Button(action: onNewDownload) {
                    Label("New Download", systemImage: "plus")
                }
                .buttonStyle(GlassButtonStyle(tint: Palette.accent, isProminent: true))
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
    }
}

// MARK: - Sheets

struct NewDownloadSheet: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var state: AppState
    @Binding var isPresented: Bool

    @State private var urlString = ""
    @State private var filename = ""
    @State private var checksum = ""
    @State private var folder: URL
    @State private var concurrency: Int
    @State private var linkPolicy: DownloadLinkPolicy = .allLinks
    @State private var errorText: String?

    init(state: AppState, isPresented: Binding<Bool>) {
        self.state = state
        self._isPresented = isPresented
        self._folder = State(initialValue: state.defaultDestinationFolder)
        self._concurrency = State(initialValue: state.defaultConcurrency)
    }

    var body: some View {
        ZStack {
            AuroraBackdrop(isActive: true)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(Palette.accent.opacity(0.14)).frame(width: 30, height: 30)
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.readable(Palette.accent, scheme: scheme))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("New download").font(.system(size: 14, weight: .semibold))
                        Text("Dynamic chunking with automatic work stealing")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { isPresented = false } label: { Image(systemName: "xmark") }
                        .buttonStyle(IconActionStyle())
                }
                .padding(16)

                Divider().overlay(Palette.cardBorder(scheme, opacity: 0.08))

                VStack(alignment: .leading, spacing: 12) {
                    field(title: "Link") {
                        TextField("https://example.com/file.zip", text: $urlString)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .onSubmit(start)
                    }

                    HStack(spacing: 10) {
                        field(title: "Save as (optional)") {
                            TextField("Auto-detected", text: $filename)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12))
                        }
                        field(title: "Link policy") {
                            Picker("", selection: $linkPolicy) {
                                Text("All Links").tag(DownloadLinkPolicy.allLinks)
                                Text("Unmetered Only").tag(DownloadLinkPolicy.unmeteredOnly)
                                ForEach(state.linkRows) { row in
                                    Text("Only \(row.name)").tag(DownloadLinkPolicy.pinned(row.name))
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                        }
                    }

                    field(title: "SHA-256 or MD5 checksum (optional)") {
                        TextField("Paste expected hash to auto-verify", text: $checksum)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5, design: .monospaced))
                    }

                    field(title: "Folder") {
                        HStack(spacing: 8) {
                            Text(folder.path)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button("Choose...") { chooseFolder() }
                                .buttonStyle(GlassButtonStyle())
                        }
                    }

                    field(title: "Parallel streams") {
                        HStack(spacing: 10) {
                            Slider(value: Binding(
                                get: { Double(concurrency) },
                                set: { concurrency = Int($0 / 2) * 2 }
                            ), in: 2...32, step: 2)
                            .tint(Palette.accent)
                            Text("\(concurrency)")
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .frame(width: 24, alignment: .trailing)
                        }
                    }

                    if let errorText {
                        Text(errorText).font(.system(size: 11)).foregroundStyle(Palette.readable(Palette.rose, scheme: scheme))
                    }
                }
                .padding(18)

                Divider().overlay(Palette.cardBorder(scheme, opacity: 0.08))

                HStack {
                    Button("Cancel") { isPresented = false }
                        .buttonStyle(GlassButtonStyle())
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Start Download", action: start)
                        .buttonStyle(GlassButtonStyle(tint: Palette.accent, isProminent: true))
                        .keyboardShortcut(.defaultAction)
                        .disabled(urlString.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(15)
            }
            .frame(width: 500)
            .glassSurface(cornerRadius: 20)
            .padding(18)
        }
        .frame(width: 540, height: 500)
        .onAppear(perform: prefillFromClipboard)
    }

    private func field<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased()).microLabel()
            content()
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.cardFill(scheme)))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.cardBorder(scheme, opacity: 0.08), lineWidth: 0.7))
        }
    }

    private func prefillFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: text),
              let s = url.scheme?.lowercased(), s == "http" || s == "https" else { return }
        urlString = text
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use This Folder"
        if panel.runModal() == .OK, let selected = panel.url { folder = selected }
    }

    private func start() {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let s = url.scheme?.lowercased(), s == "http" || s == "https" else {
            errorText = "Enter a valid http or https link."
            return
        }
        let name = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        let hash = checksum.trimmingCharacters(in: .whitespacesAndNewlines)
        state.downloadManager.addDownload(
            url: url,
            destinationFolder: folder,
            customFilename: name.isEmpty ? nil : name,
            expectedChecksum: hash.isEmpty ? nil : hash,
            linkPolicy: linkPolicy,
            concurrency: concurrency
        )
        isPresented = false
    }
}

struct BatchDownloadSheet: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var state: AppState
    @Binding var isPresented: Bool
    @State private var rawText = ""
    @State private var linkPolicy: DownloadLinkPolicy = .allLinks

    private var parsedURLs: [URL] {
        rawText
            .components(separatedBy: .newlines)
            .compactMap { line in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let url = URL(string: trimmed),
                      let s = url.scheme?.lowercased(), s == "http" || s == "https" else { return nil }
                return url
            }
    }

    var body: some View {
        ZStack {
            AuroraBackdrop(isActive: true)
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Batch import links").font(.system(size: 14.5, weight: .semibold))
                        Text("Paste one http or https URL per line").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { isPresented = false } label: { Image(systemName: "xmark") }
                        .buttonStyle(IconActionStyle())
                }

                TextEditor(text: $rawText)
                    .font(.system(size: 11.5, design: .monospaced))
                    .frame(height: 190)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Palette.cardFill(scheme)))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.cardBorder(scheme, opacity: 0.09), lineWidth: 0.7))

                HStack {
                    Picker("Policy", selection: $linkPolicy) {
                        Text("All Links").tag(DownloadLinkPolicy.allLinks)
                        Text("Unmetered Only").tag(DownloadLinkPolicy.unmeteredOnly)
                    }
                    .frame(width: 200)
                    Spacer()
                    Text("\(parsedURLs.count) valid link\(parsedURLs.count == 1 ? "" : "s")")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Button("Cancel") { isPresented = false }
                        .buttonStyle(GlassButtonStyle())
                    Spacer()
                    Button("Queue \(parsedURLs.count) Download\(parsedURLs.count == 1 ? "" : "s")") {
                        state.addBatchDownloads(urls: parsedURLs, linkPolicy: linkPolicy)
                        isPresented = false
                    }
                    .buttonStyle(GlassButtonStyle(tint: Palette.accent, isProminent: true))
                    .disabled(parsedURLs.isEmpty)
                }
            }
            .padding(20)
            .frame(width: 500)
            .glassSurface(cornerRadius: 20)
            .padding(18)
        }
        .frame(width: 540, height: 370)
    }
}

struct RefreshLinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var state: AppState
    var item: DownloadItem
    @State private var freshURL = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Refresh expired link").font(.system(size: 15, weight: .semibold))
            Text("Paste a new download URL for \(item.filename). Netwich keeps your \(ByteFormat.size(item.downloadedBytes)) of saved progress.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            TextField("https://...", text: $freshURL)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(GlassButtonStyle())
                Spacer()
                Button("Update & Resume") {
                    if let url = URL(string: freshURL.trimmingCharacters(in: .whitespacesAndNewlines)),
                       let s = url.scheme?.lowercased(), s == "http" || s == "https" {
                        state.refreshExpiredLink(item.id, newURL: url)
                        dismiss()
                    }
                }
                .buttonStyle(GlassButtonStyle(tint: Palette.mint, isProminent: true))
                .disabled(URL(string: freshURL.trimmingCharacters(in: .whitespacesAndNewlines)) == nil)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

struct VerifyChecksumSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var state: AppState
    var item: DownloadItem
    @State private var expected = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Verify file integrity").font(.system(size: 15, weight: .semibold))
            Text("Enter a SHA-256 (64 hex chars) or MD5 (32 hex chars) hash, or leave blank to compute and copy SHA-256.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            TextField("Expected hash (optional)", text: $expected)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5, design: .monospaced))
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(GlassButtonStyle())
                Spacer()
                Button("Verify") {
                    let trimmed = expected.trimmingCharacters(in: .whitespacesAndNewlines)
                    state.verifyChecksum(item.id, expected: trimmed.isEmpty ? nil : trimmed)
                    dismiss()
                }
                .buttonStyle(GlassButtonStyle(tint: Palette.accent, isProminent: true))
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { expected = item.expectedChecksum ?? "" }
    }
}
