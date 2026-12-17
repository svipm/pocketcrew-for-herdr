import SwiftUI

/// Sheet for browsing directories on the connected Mac/Windows host via Host Companion.
struct HostDirectoryPickerSheet: View {
    @EnvironmentObject private var inbox: InboxStore
    @Environment(\.dismiss) private var dismiss

    let initialPath: String?
    let onSelect: (String) -> Void

    @State private var listing: HostDirectoryListing?
    @State private var requestedPath: String?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var searchText = ""

    init(initialPath: String? = nil, onSelect: @escaping (String) -> Void) {
        self.initialPath = initialPath
        self.onSelect = onSelect
    }

    private var filteredDirectories: [HostDirectoryEntry] {
        guard let directories = listing?.directories else { return [] }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return directories }
        return directories.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PocketPalette.canvas.ignoresSafeArea()

                if listing == nil && isLoading {
                    loadingState
                } else if listing == nil, let errorMessage {
                    errorState(errorMessage)
                } else if let listing {
                    directoryContent(listing)
                } else {
                    loadingState
                }
            }
            .navigationTitle("浏览电脑目录")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "筛选当前目录下的文件夹")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        PocketHaptics.selection()
                        Task { await loadDirectory(at: nil) }
                    } label: {
                        Image(systemName: "house")
                    }
                    .disabled(isLoading)
                    .accessibilityLabel("回到默认目录")

                    Button {
                        Task { await loadDirectory(at: listing?.path ?? requestedPath) }
                    } label: {
                        if isLoading && listing != nil {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(isLoading)
                    .accessibilityLabel("刷新目录")
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let listing {
                    bottomSelectionBar(listing)
                }
            }
            .task {
                await initialLoad()
            }
        }
    }

    private var loadingState: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
                .tint(PocketPalette.accent)
            Text("正在读取电脑目录…")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(PocketPalette.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 16) {
            ContentUnavailableView {
                Label("无法读取目录", systemImage: "folder.badge.questionmark")
                    .foregroundStyle(PocketPalette.ink)
            } description: {
                Text(message)
                    .foregroundStyle(PocketPalette.muted)
            } actions: {
                HStack(spacing: 12) {
                    Button("重试") {
                        Task { await loadDirectory(at: requestedPath) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(PocketPalette.accent)

                    if requestedPath != nil {
                        Button("回到默认目录") {
                            Task { await loadDirectory(at: nil) }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
        .padding(20)
    }

    private func directoryContent(_ listing: HostDirectoryListing) -> some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                pathBreadcrumbCard(listing)

                if let errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(PocketPalette.amber)
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(PocketPalette.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            self.errorMessage = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(PocketPalette.muted)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(12)
                    .background(PocketPalette.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(PocketPalette.amber.opacity(0.28), lineWidth: 1)
                    }
                }

                if let parent = listing.parent {
                    Button {
                        PocketHaptics.selection()
                        searchText = ""
                        Task { await loadDirectory(at: parent) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.turn.up.left")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(PocketPalette.accent)
                                .frame(width: 34, height: 34)
                                .background(PocketPalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                            VStack(alignment: .leading, spacing: 2) {
                                Text("返回上一级")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(PocketPalette.ink)
                                Text(parent)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(PocketPalette.muted)
                                    .lineLimit(1)
                                    .truncationMode(.head)
                            }

                            Spacer()

                            Image(systemName: "chevron.up")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(PocketPalette.muted)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(PocketPalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(PocketPalette.line, lineWidth: 1)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(isLoading)
                }

                if filteredDirectories.isEmpty {
                    emptyDirectoryCard
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(filteredDirectories.enumerated()), id: \.element.id) { index, entry in
                            directoryRow(entry)
                            if index < filteredDirectories.count - 1 {
                                Divider()
                                    .overlay(PocketPalette.line)
                                    .padding(.leading, 56)
                            }
                        }
                    }
                    .background(PocketPalette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(PocketPalette.line, lineWidth: 1)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 20)
        }
        .refreshable {
            await loadDirectory(at: listing.path)
        }
    }

    private func pathBreadcrumbCard(_ listing: HostDirectoryListing) -> some View {
        let segments = breadcrumbSegments(for: listing.path, rootPath: listing.rootPath)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("当前路径", systemImage: "folder.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PocketPalette.muted)

                Spacer()

                if listing.isGitRepo {
                    Label("Git 仓库", systemImage: "arrow.triangle.branch")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(PocketPalette.success)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(PocketPalette.success.opacity(0.12), in: Capsule())
                }
            }

            if !segments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                            let isLast = index == segments.count - 1
                            Button {
                                guard !isLast else { return }
                                PocketHaptics.selection()
                                searchText = ""
                                Task { await loadDirectory(at: segment.path) }
                            } label: {
                                Text(segment.title)
                                    .font(.caption.monospaced().weight(isLast ? .bold : .medium))
                                    .foregroundStyle(isLast ? PocketPalette.accent : PocketPalette.ink)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(
                                        isLast ? PocketPalette.accent.opacity(0.12) : PocketPalette.surface,
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(isLast || isLoading)

                            if !isLast {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(PocketPalette.muted.opacity(0.7))
                            }
                        }
                    }
                }
            }

            Text(listing.path)
                .font(.caption2.monospaced())
                .foregroundStyle(PocketPalette.muted)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(PocketPalette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(PocketPalette.line, lineWidth: 1)
        }
    }

    private func directoryRow(_ entry: HostDirectoryEntry) -> some View {
        Button {
            PocketHaptics.selection()
            searchText = ""
            Task { await loadDirectory(at: entry.path) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: entry.isGitRepo ? "folder.fill.badge.gearshape" : "folder.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(entry.isGitRepo ? PocketPalette.accent : PocketPalette.amber)
                    .frame(width: 34, height: 34)
                    .background(
                        (entry.isGitRepo ? PocketPalette.accent : PocketPalette.amber).opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )

                Text(entry.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(PocketPalette.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 8)

                if entry.isGitRepo {
                    Label("Git", systemImage: "arrow.triangle.branch")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(PocketPalette.success)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(PocketPalette.success.opacity(0.12), in: Capsule())
                }

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PocketPalette.muted.opacity(0.75))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
    }

    private var emptyDirectoryCard: some View {
        VStack(spacing: 10) {
            Image(systemName: searchText.isEmpty ? "folder" : "magnifyingglass")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(PocketPalette.muted)
            Text(searchText.isEmpty ? "此目录下没有子文件夹" : "没有匹配的文件夹")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(PocketPalette.ink)
            Text(searchText.isEmpty ? "你可以直接点击下方按钮选择当前目录。" : "尝试清空筛选词或切换其他目录。")
                .font(.caption)
                .foregroundStyle(PocketPalette.muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 16)
        .background(PocketPalette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(PocketPalette.line, lineWidth: 1)
        }
    }

    private func bottomSelectionBar(_ listing: HostDirectoryListing) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PocketPalette.accent)
                Text(listing.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(PocketPalette.muted)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer()
            }

            Button {
                PocketHaptics.notify(.success)
                onSelect(listing.path)
                dismiss()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "folder.badge.plus")
                        .font(.subheadline.weight(.semibold))
                    Text("选择当前目录")
                        .font(.subheadline.weight(.bold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(PocketPalette.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isLoading)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(PocketPalette.line)
                .frame(height: 1)
        }
    }

    // MARK: - Loading

    private func initialLoad() async {
        let trimmedInitial = initialPath?.trimmingCharacters(in: .whitespacesAndNewlines)
        let startPath = (trimmedInitial?.isEmpty == false) ? trimmedInitial : nil
        let loaded = await loadDirectory(at: startPath)
        if !loaded && startPath != nil {
            errorMessage = nil
            await loadDirectory(at: nil)
        }
    }

    @discardableResult
    private func loadDirectory(at path: String?) async -> Bool {
        requestedPath = path
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let result = try await inbox.listDirectories(at: path)
            listing = result
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Breadcrumb Parsing

    private struct BreadcrumbSegment {
        let title: String
        let path: String
    }

    private func breadcrumbSegments(for path: String, rootPath: String? = nil) -> [BreadcrumbSegment] {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let isWindows = trimmed.contains("\\") && !trimmed.contains("/")
        var allSegments: [BreadcrumbSegment] = []

        if isWindows {
            let parts = trimmed.split(separator: "\\", omittingEmptySubsequences: true).map(String.init)
            var running = ""
            for (index, part) in parts.enumerated() {
                if index == 0 {
                    running = part + "\\"
                    allSegments.append(BreadcrumbSegment(title: part, path: running))
                } else {
                    running = running.hasSuffix("\\") ? running + part : running + "\\" + part
                    allSegments.append(BreadcrumbSegment(title: part, path: running))
                }
            }
        } else {
            if trimmed.hasPrefix("/") {
                allSegments.append(BreadcrumbSegment(title: "/", path: "/"))
            }
            let parts = trimmed.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            var running = ""
            for part in parts {
                running = trimmed.hasPrefix("/")
                    ? running + "/" + part
                    : (running.isEmpty ? part : running + "/" + part)
                allSegments.append(BreadcrumbSegment(title: part, path: running))
            }
        }

        // Filter out unreachable ancestor segments above the host's allowed root so tapping
        // any breadcrumb segment never hits a 403 Forbidden error.
        guard let rawRoot = rootPath?.trimmingCharacters(in: .whitespacesAndNewlines), !rawRoot.isEmpty else {
            return allSegments
        }
        let normalizedRoot = isWindows ? rawRoot.lowercased() : rawRoot
        if let rootIdx = allSegments.firstIndex(where: { seg in
            let cmp = isWindows ? seg.path.lowercased() : seg.path
            return cmp == normalizedRoot || cmp.trimmingCharacters(in: CharacterSet(charactersIn: "/\\")) == normalizedRoot.trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))
        }) {
            return Array(allSegments[rootIdx...])
        }
        return allSegments
    }
}
