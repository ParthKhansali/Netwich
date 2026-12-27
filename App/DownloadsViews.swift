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
    enum SubTab: String, CaseIterable, Identifiable {
        case queue = "Queue"
        case browser = "Browser Extension"
        var id: String { rawValue }
    }

    @Environment(\.showsSidebar) private var showsSidebar
    @Bindable var state: AppState
    var scope: DownloadScope
    @Binding var subTab: SubTab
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
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .bottom, spacing: 14) {
                    PageTitle(
                        title: scope == .completed ? "History" : "Downloads",
                        subtitle: scope == .completed
                            ? "Completed transfers with SHA-256 and MD5 integrity checks."
                            : "Dynamic chunking with automatic work stealing across active links."
                    )

                    HStack(spacing: 8) {
                        if scope == .active {
                            CapsuleButton(title: "Batch Import", leadingImage: "list.bullet.rectangle", action: onBatchDownload)
                        } else {
                            CapsuleButton(title: "Open Folder", leadingImage: "folder") {
                                state.openDefaultDownloadFolder()
                            }
                        }
                        CapsuleButton(title: "New Download", leadingImage: "plus", prominent: true, action: onNewDownload)
                    }
                }
                .padding(.top, showsSidebar ? 26 : TrafficLights.clearance + 14)

                if scope == .active {
                    HStack(spacing: 8) {
                        ForEach(SubTab.allCases) { item in
                            CapsuleButton(title: item.rawValue, isSelected: subTab == item) {
                                withAnimation(Motion.snappy) { subTab = item }
                            }
                        }
                        Spacer()
                    }
                }

                if scope == .active && subTab == .browser {
                    ExtensionPage(state: state, embedded: true)
                } else {
                    toolbar

                    if scope == .active, let clipURL = clipboardURL {
                        clipboardBanner(clipURL)
                    }

                    if scope == .active && !state.isExtensionConnected {
                        extensionPromptBanner
                    }

                    if items.isEmpty {
                        EmptyDownloads(scope: scope, onNewDownload: onNewDownload, onBatchDownload: onBatchDownload)
                            .frame(minHeight: 360)
                    } else {
                        VStack(spacing: 4) {
                            summaryRow
                            ForEach(items) { item in
                                DownloadRow(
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
                    }
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, Theme.bottomRoom)
        }
        .scrollIndicators(.never)
        .background(Theme.background)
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

    private var extensionPromptBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "puzzlepiece.extension")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.secondaryText)
            VStack(alignment: .leading, spacing: 2) {
                Text("Want automatic browser downloads?")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Add the Netwich extension once to send downloads from Brave, Chrome, Edge, Arc, or Firefox straight here.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            CapsuleButton(title: "Add Extension", leadingImage: "plus") {
                withAnimation(Motion.snappy) { subTab = .browser }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .darkPanel(cornerRadius: 14, strokeOpacity: 0.10)
    }

    private func clipboardBanner(_ url: URL) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
            Text("Link in clipboard:")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
            Text(url.host ?? url.absoluteString)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            CapsuleButton(title: "Download", leadingImage: "arrow.down", prominent: true) {
                state.addDownload(url: url)
                state.showToast("Added from clipboard")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .darkPanel(cornerRadius: 12, strokeOpacity: 0.12)
    }

    @ViewBuilder
    private var toolbar: some View {
        if selectionMode {
            HStack(spacing: 10) {
                Button {
                    selected = (selected.count == items.count) ? [] : Set(items.map(\.id))
                } label: {
                    Image(systemName: selected.count == items.count && !items.isEmpty ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15))
                        .foregroundStyle(selected.isEmpty ? Theme.secondaryText : .white)
                }
                .buttonStyle(.plain)

                Text("\(selected.count) selected")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                CapsuleButton(title: "Resume") { state.resumeDownloads(selected) }
                    .disabled(selected.isEmpty)
                CapsuleButton(title: "Pause") { state.pauseDownloads(selected) }
                    .disabled(selected.isEmpty)
                CapsuleButton(title: "Delete") { confirmDelete = true }
                    .disabled(selected.isEmpty)
                CapsuleButton(title: "Done", prominent: true) { finishSelection() }
            }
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
                        HStack(spacing: 5) {
                            Image(systemName: "line.3.horizontal.decrease")
                            Text(categoryFilter?.rawValue ?? "Category")
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(Capsule().fill(Color.white.opacity(0.10)))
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
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Sort downloads")

                if !items.isEmpty {
                    BarButton(systemImage: "checkmark.circle", size: 28, iconSize: 12, help: "Select multiple") {
                        withAnimation(Motion.morph) {
                            selectionMode = true
                            selected.removeAll()
                        }
                    }
                }

                if scope == .active {
                    if state.pausedDownloadsCount > 0 || state.failedDownloadsCount > 0 {
                        BarButton(systemImage: "play.fill", size: 28, iconSize: 11, help: "Resume all (Cmd+Opt+R)") {
                            state.resumeAllDownloads()
                        }
                    }
                    if state.activeDownloadsCount > 0 {
                        BarButton(systemImage: "pause.fill", size: 28, iconSize: 11, help: "Pause all (Cmd+Opt+P)") {
                            state.pauseAllDownloads()
                        }
                    }
                } else if state.completedDownloadsCount > 0 {
                    BarButton(systemImage: "trash", size: 28, iconSize: 11, help: "Clear history") {
                        confirmClear = true
                    }
                }
            }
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
            HStack(spacing: 5) {
                Image(systemName: "speedometer").font(.system(size: 10.5))
                Text(state.speedLimitBytesPerSec == 0 ? "No Cap" : activeLabel)
            }
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(Capsule().fill(Color.white.opacity(state.speedLimitBytesPerSec == 0 ? 0.08 : 0.16)))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Global download speed limit")
    }

    private var summaryRow: some View {
        let totalSpeed = items.reduce(0.0) { $0 + $1.speedBytesPerSec }
        let downloaded = items.reduce(Int64(0)) { $0 + max(0, $1.downloadedBytes) }
        let total = items.reduce(Int64(0)) { $0 + max($1.totalBytes, $1.downloadedBytes) }

        return HStack(spacing: 8) {
            Text("\(items.count) item\(items.count == 1 ? "" : "s")")
            if total > 0 {
                Text("·")
                Text(scope == .active ? "\(ByteFormat.size(downloaded)) of \(ByteFormat.size(total))" : ByteFormat.size(total))
            }
            Spacer()
            if totalSpeed > 0 {
                HStack(spacing: 5) {
                    LiveDot(color: Palette.mint, size: 6, pulsing: true)
                    Text(ByteFormat.rate(totalSpeed))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                }
            }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(Theme.tertiaryText)
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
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

// MARK: - Clean Hairline-Free Download Row (Mochy SongRow Rhythm)

struct DownloadRow: View {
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                if selectionMode {
                    Button { onToggle?() } label: {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 15))
                            .foregroundStyle(isSelected ? .white : Theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                }

                FileGlyph(filename: item.filename, isActive: item.status == .downloading)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text(item.filename)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if item.stolenSplits > 0 {
                            StatusPill(text: "\(item.stolenSplits) splits", color: Palette.cyan, showsDot: false)
                        }
                        if item.linkPolicy != .allLinks {
                            StatusPill(text: item.linkPolicy.title, color: Palette.amber, showsDot: false)
                        }
                        if let match = item.checksumMatches {
                            StatusPill(text: match ? "SHA OK" : "Hash Fail", color: match ? Palette.mint : Palette.rose, showsDot: false)
                        }
                    }

                    Text(metaLine(chunks: chunks))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if item.status == .downloading {
                    Text("\(Int(item.progress * 100))%")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                } else {
                    Text(shortStatus)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(item.status.isFailed ? Palette.rose : Theme.secondaryText)
                }

                HStack(spacing: 4) { primaryAction }
                    .opacity(hover || selectionMode ? 1 : 0.72)

                Menu { menuItems } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 24, height: 24)
                .opacity(hover ? 1 : 0.45)
            }

            if showsProgress {
                ProgressTrack(progress: item.progress, tint: .white, animated: item.status == .downloading)
                if chunks.count > 1 {
                    ChunkStrip(chunks: chunks)
                }
            }

            if case .failed(let reason) = item.status {
                failureRow(reason: reason)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Theme.selected : (hover ? Theme.hover : .clear))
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
        case .downloading: return "Active"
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
            parts.append(uniqueIfaces.count > 1 ? "\(uniqueIfaces.count) links · \(chunks.count) chunks" : "\(chunks.count) chunks")
        }
        if parts.isEmpty {
            parts.append(item.url.host ?? "Waiting")
        }
        return parts.joined(separator: " · ")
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
                .buttonStyle(IconActionStyle())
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
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Palette.rose)
            Text(reason)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(2)
            Spacer(minLength: 4)
            if item.isExpiredLinkError, let onRefreshLink {
                CapsuleButton(title: "Refresh Link", prominent: true, action: onRefreshLink)
            }
            CapsuleButton(title: "Retry") { state.resumeDownload(item.id) }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.rose.opacity(0.10)))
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

// MARK: - Progress Visuals (Hover-Thickening SeekBar Feel)

struct ProgressTrack: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var progress: Double
    var tint: Color = .white
    var animated: Bool

    @State private var isHovered = false
    @State private var shimmer = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.16))
                Capsule()
                    .fill(tint.opacity(0.92))
                    .frame(width: max(4, geo.size.width * min(1, max(0, progress))))
                    .overlay(alignment: .trailing) {
                        if animated && !reduceMotion {
                            LinearGradient(colors: [.clear, .white.opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 46)
                                .offset(x: shimmer ? 6 : -52)
                                .clipShape(Capsule())
                        }
                    }
            }
            .frame(height: isHovered ? 7 : 4.5)
            .frame(maxHeight: .infinity)
            .clipShape(Capsule())
        }
        .frame(height: 10)
        .onHover { isHovered = $0 }
        .animation(Motion.press, value: isHovered)
        .onAppear {
            guard animated && !reduceMotion else { return }
            withAnimation(.linear(duration: 1.8).repeatForever(autoreverses: false)) {
                shimmer = true
            }
        }
    }
}

struct ChunkStrip: View {
    var chunks: [ChunkState]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(chunks.prefix(32)) { chunk in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.10))
                    Capsule()
                        .fill(color(for: chunk))
                        .scaleEffect(x: max(0.02, chunk.progress), y: 1, anchor: .leading)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 3)
                .help("Chunk \(chunk.id + 1) · \(chunk.assignedInterface ?? "auto") · \(Int(chunk.progress * 100))%")
            }
        }
    }

    private func color(for chunk: ChunkState) -> Color {
        if chunk.isCompleted { return Palette.mint }
        if let iface = chunk.assignedInterface, iface.hasPrefix("feth") || iface == "en5" || iface == "en6" {
            return Palette.amber
        }
        return .white.opacity(0.85)
    }
}

struct FileGlyph: View {
    var filename: String
    var isActive: Bool = false

    var body: some View {
        let style = Self.style(for: filename)
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isActive ? Palette.accent.opacity(0.16) : Theme.surface)
                .frame(width: 38, height: 38)
            Image(systemName: isActive ? "arrow.down" : style.icon)
                .font(.system(size: 15, weight: isActive ? .bold : .medium))
                .foregroundStyle(isActive ? Palette.accent : .white.opacity(0.86))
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

// MARK: - Search & Filter Pills

private struct SearchField: View {
    @Binding var text: String
    var placeholder: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.secondaryText)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.white)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.secondaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(width: 196, height: 30)
        .background(Capsule().fill(Color.white.opacity(0.08)))
    }
}

private struct StatusFilterBar: View {
    @Binding var selection: StatusFilter
    var counts: [StatusFilter: Int]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(StatusFilter.allCases) { option in
                let isSelected = selection == option
                let count = counts[option] ?? 0
                let label = (count > 0 && option != .all) ? "\(option.title) \(count)" : option.title
                CapsuleButton(title: label, isSelected: isSelected) {
                    withAnimation(Motion.snappy) { selection = option }
                }
            }
        }
    }
}

private struct EmptyDownloads: View {
    var scope: DownloadScope
    var onNewDownload: () -> Void
    var onBatchDownload: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            ZStack {
                Circle().fill(Theme.panel).frame(width: 72, height: 72)
                Image(systemName: scope == .completed ? "clock" : "arrow.down")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(Theme.secondaryText)
            }
            VStack(spacing: 5) {
                Text(scope == .completed ? "No finished downloads yet" : "Nothing in the queue")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                Text(scope == .completed
                     ? "Completed transfers live here with SHA-256 verification."
                     : "Add a link, batch import a list, or send a download from your browser.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }
            HStack(spacing: 8) {
                if scope == .active {
                    CapsuleButton(title: "Batch Import", action: onBatchDownload)
                }
                CapsuleButton(title: "New Download", leadingImage: "plus", prominent: true, action: onNewDownload)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Sheets

struct NewDownloadSheet: View {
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
            AmbientBackdrop(palette: .stack, animate: false)
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("New Download")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                        Text("Dynamic chunking with automatic work stealing")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                    BarButton(systemImage: "xmark", size: 28, iconSize: 11) { isPresented = false }
                }
                .padding(20)

                Rectangle().fill(Theme.hairline).frame(height: 1)

                VStack(alignment: .leading, spacing: 14) {
                    field(title: "Link") {
                        TextField("https://example.com/file.zip", text: $urlString)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.white)
                            .onSubmit(start)
                    }

                    HStack(spacing: 10) {
                        field(title: "Save as (optional)") {
                            TextField("Auto-detected", text: $filename)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.white)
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
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.white)
                    }

                    field(title: "Folder") {
                        HStack(spacing: 8) {
                            Text(folder.path)
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.secondaryText)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            CapsuleButton(title: "Choose...") { chooseFolder() }
                        }
                    }

                    field(title: "Parallel streams") {
                        HStack(spacing: 10) {
                            Slider(value: Binding(
                                get: { Double(concurrency) },
                                set: { concurrency = Int($0 / 2) * 2 }
                            ), in: 2...32, step: 2)
                            .tint(.white)
                            Text("\(concurrency)")
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white)
                                .frame(width: 24, alignment: .trailing)
                        }
                    }

                    if let errorText {
                        Text(errorText).font(.system(size: 11.5)).foregroundStyle(Palette.rose)
                    }
                }
                .padding(20)

                Rectangle().fill(Theme.hairline).frame(height: 1)

                HStack {
                    CapsuleButton(title: "Cancel") { isPresented = false }
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    CapsuleButton(title: "Start Download", leadingImage: "arrow.down", prominent: true, action: start)
                        .keyboardShortcut(.defaultAction)
                        .disabled(urlString.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(16)
            }
            .frame(width: 500)
            .glassCard(cornerRadius: 22, tint: 0.72)
            .padding(18)
        }
        .preferredColorScheme(.dark)
        .frame(width: 540, height: 520)
        .onAppear(perform: prefillFromClipboard)
    }

    private func field<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased()).microLabel()
            content()
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.06)))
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
            AmbientBackdrop(palette: .stack, animate: false)
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Batch import links").font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                        Text("Paste one http or https URL per line").font(.system(size: 11.5)).foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                    BarButton(systemImage: "xmark", size: 28, iconSize: 11) { isPresented = false }
                }

                TextEditor(text: $rawText)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.white)
                    .frame(height: 190)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.06)))

                HStack {
                    Picker("Policy", selection: $linkPolicy) {
                        Text("All Links").tag(DownloadLinkPolicy.allLinks)
                        Text("Unmetered Only").tag(DownloadLinkPolicy.unmeteredOnly)
                    }
                    .frame(width: 200)
                    Spacer()
                    Text("\(parsedURLs.count) valid link\(parsedURLs.count == 1 ? "" : "s")")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)
                }

                HStack {
                    CapsuleButton(title: "Cancel") { isPresented = false }
                    Spacer()
                    CapsuleButton(title: "Queue \(parsedURLs.count) Download\(parsedURLs.count == 1 ? "" : "s")", prominent: true) {
                        state.addBatchDownloads(urls: parsedURLs, linkPolicy: linkPolicy)
                        isPresented = false
                    }
                    .disabled(parsedURLs.isEmpty)
                }
            }
            .padding(22)
            .frame(width: 500)
            .glassCard(cornerRadius: 22, tint: 0.72)
            .padding(18)
        }
        .preferredColorScheme(.dark)
        .frame(width: 540, height: 390)
    }
}

struct RefreshLinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var state: AppState
    var item: DownloadItem
    @State private var freshURL = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Refresh expired link").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
            Text("Paste a new download URL for \(item.filename). Netwich keeps your \(ByteFormat.size(item.downloadedBytes)) of saved progress.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
            TextField("https://...", text: $freshURL)
                .textFieldStyle(.roundedBorder)
            HStack {
                CapsuleButton(title: "Cancel") { dismiss() }
                Spacer()
                CapsuleButton(title: "Update & Resume", prominent: true) {
                    if let url = URL(string: freshURL.trimmingCharacters(in: .whitespacesAndNewlines)),
                       let s = url.scheme?.lowercased(), s == "http" || s == "https" {
                        state.refreshExpiredLink(item.id, newURL: url)
                        dismiss()
                    }
                }
                .disabled(URL(string: freshURL.trimmingCharacters(in: .whitespacesAndNewlines)) == nil)
            }
        }
        .padding(22)
        .frame(width: 440)
        .background(Theme.panel)
        .preferredColorScheme(.dark)
    }
}

struct VerifyChecksumSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var state: AppState
    var item: DownloadItem
    @State private var expected = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Verify file integrity").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
            Text("Enter a SHA-256 (64 hex chars) or MD5 (32 hex chars) hash, or leave blank to compute and copy SHA-256.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
            TextField("Expected hash (optional)", text: $expected)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
            HStack {
                CapsuleButton(title: "Cancel") { dismiss() }
                Spacer()
                CapsuleButton(title: "Verify", prominent: true) {
                    let trimmed = expected.trimmingCharacters(in: .whitespacesAndNewlines)
                    state.verifyChecksum(item.id, expected: trimmed.isEmpty ? nil : trimmed)
                    dismiss()
                }
            }
        }
        .padding(22)
        .frame(width: 440)
        .background(Theme.panel)
        .preferredColorScheme(.dark)
        .onAppear { expected = item.expectedChecksum ?? "" }
    }
}
