import Foundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct HostFileBrowserSheet: View {
    @EnvironmentObject private var inbox: InboxStore
    @Environment(\.dismiss) private var dismiss

    let initialPath: String?
    var onInsertPath: ((String) -> Void)? = nil

    @State private var listing: HostDirectoryListing?
    @State private var preview: HostFileReadResponse?
    @State private var previewImage: UIImage?
    @State private var isLoadingImage = false
    @State private var selectedFile: HostFileEntry?
    @State private var searchQuery = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var isDownloading = false
    @State private var shareURL: URL?
    @State private var showingFileImporter = false
    @State private var showingPhotoPicker = false
    @State private var photoSelection: PhotosPickerItem?
    @State private var isUploading = false
    @State private var uploadError: String?
    @State private var pendingUpload: PendingUpload?
    @State private var uploadedPath: String?

    private static let maximumUploadBytes = 25 * 1024 * 1024
    private static let maximumInlineImageBytes = 10 * 1024 * 1024

    private struct PendingUpload {
        let data: Data
        let directory: String
        let name: String
    }

    private struct BreadcrumbSegment {
        let title: String
        let path: String
    }

    private var filteredDirectories: [HostDirectoryEntry] {
        guard let dirs = listing?.directories else { return [] }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return dirs }
        return dirs.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    private var filteredFiles: [HostFileEntry] {
        let files = listing?.files ?? []
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return files }
        return files.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let preview {
                    filePreview(preview)
                } else if let listing {
                    directoryListing(listing)
                } else if isLoading {
                    ProgressView("正在读取电脑文件…")
                } else {
                    ContentUnavailableView {
                        Label("无法读取文件", systemImage: "folder.badge.questionmark")
                    } description: {
                        Text(errorMessage ?? "请检查电脑连接后重试。")
                    } actions: {
                        Button("重试") { Task { await loadDirectory(at: initialPath) } }
                            .buttonStyle(.borderedProminent)
                            .tint(PocketPalette.accent)
                    }
                }
            }
            .background(PocketPalette.canvas)
            .overlay(alignment: .top) {
                VStack(spacing: 8) {
                    if isUploading {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("正在上传…")
                                .font(.subheadline.weight(.medium))
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    if let uploadedPath {
                        uploadSuccessBanner(path: uploadedPath)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
            }
            .navigationTitle(preview?.name ?? "浏览电脑文件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(preview == nil ? "完成" : "返回") {
                        if preview != nil {
                            self.preview = nil
                            self.previewImage = nil
                        } else {
                            dismiss()
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if let preview {
                        HStack(spacing: 12) {
                            if let onInsertPath {
                                Button {
                                    PocketHaptics.notify(.success)
                                    onInsertPath(preview.path)
                                    dismiss()
                                } label: {
                                    Image(systemName: "text.insert")
                                }
                                .accessibilityLabel("引用路径到输入框")
                            }

                            if !preview.isBinary, let content = preview.content {
                                Button {
                                    UIPasteboard.general.string = content
                                    inbox.showToast("已复制文件内容", style: .success)
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                }
                                .accessibilityLabel("复制文件内容")
                            }

                            Button {
                                Task { await prepareDownload(preview) }
                            } label: {
                                if isDownloading { ProgressView() } else { Image(systemName: "square.and.arrow.down") }
                            }
                            .disabled(isDownloading)
                            .accessibilityLabel("下载并分享文件")
                        }
                    } else {
                        HStack(spacing: 14) {
                            Menu {
                                Button {
                                    showingFileImporter = true
                                } label: {
                                    Label("从文件上传", systemImage: "doc.badge.plus")
                                }
                                Button {
                                    showingPhotoPicker = true
                                } label: {
                                    Label("从相册上传照片", systemImage: "photo.badge.plus")
                                }
                            } label: {
                                Image(systemName: "arrow.up.doc")
                            }
                            .disabled(isUploading || isLoading || listing == nil)
                            .accessibilityLabel("上传文件")

                            Button {
                                Task { await loadDirectory(at: listing?.path ?? initialPath) }
                            } label: {
                                Group {
                                    if isLoading { ProgressView() }
                                    else { Image(systemName: "arrow.clockwise") }
                                }
                            }
                            .disabled(isLoading || isUploading)
                            .accessibilityLabel("刷新文件列表")
                        }
                    }
                }
            }
            .task { if listing == nil && preview == nil { await loadDirectory(at: initialPath) } }
            .sheet(isPresented: Binding(
                get: { shareURL != nil },
                set: { if !$0 { shareURL = nil } }
            )) {
                if let shareURL {
                    ActivityShareSheet(url: shareURL)
                        .presentationDetents([.medium, .large])
                }
            }
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: [.item],
                allowsMultipleSelection: false
            ) { result in
                guard case let .success(urls) = result, let url = urls.first else { return }
                Task { await uploadImportedFile(url) }
            }
            .photosPicker(
                isPresented: $showingPhotoPicker,
                selection: $photoSelection,
                matching: .images,
                photoLibrary: .shared()
            )
            .onChange(of: photoSelection) { _, selection in
                guard let selection else { return }
                Task {
                    await uploadPhoto(selection)
                    photoSelection = nil
                }
            }
            .alert("文件已存在", isPresented: Binding(
                get: { pendingUpload != nil },
                set: { if !$0 { pendingUpload = nil } }
            )) {
                Button("覆盖上传", role: .destructive) {
                    guard let pendingUpload else { return }
                    self.pendingUpload = nil
                    Task { await upload(pendingUpload, overwrite: true) }
                }
                Button("取消", role: .cancel) { pendingUpload = nil }
            } message: {
                Text("电脑端已有同名文件「\(pendingUpload?.name ?? "")」，是否覆盖？")
            }
            .alert("上传失败", isPresented: Binding(
                get: { uploadError != nil },
                set: { if !$0 { uploadError = nil } }
            )) {
                Button("好", role: .cancel) { uploadError = nil }
            } message: {
                Text(uploadError ?? "无法上传文件")
            }
        }
    }

    private func directoryListing(_ listing: HostDirectoryListing) -> some View {
        let segments = breadcrumbSegments(for: listing.path, rootPath: listing.rootPath)
        return List {
            Section {
                if !segments.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                                let isLast = index == segments.count - 1
                                Button {
                                    guard !isLast else { return }
                                    PocketHaptics.selection()
                                    searchQuery = ""
                                    Task { await loadDirectory(at: segment.path) }
                                } label: {
                                    Text(segment.title)
                                        .font(.caption.monospaced().weight(isLast ? .bold : .medium))
                                        .foregroundStyle(isLast ? PocketPalette.accent : PocketPalette.ink)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(
                                            isLast ? PocketPalette.accent.opacity(0.12) : PocketPalette.surface,
                                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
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
                if let parent = listing.parent {
                    Button {
                        PocketHaptics.selection()
                        searchQuery = ""
                        Task { await loadDirectory(at: parent) }
                    } label: {
                        Label("返回上一级", systemImage: "arrow.turn.up.left")
                            .foregroundStyle(PocketPalette.accent)
                    }
                }
            }

            if !filteredDirectories.isEmpty || searchQuery.isEmpty {
                Section("文件夹（\(filteredDirectories.count)）") {
                    if filteredDirectories.isEmpty {
                        Text("此目录没有子文件夹")
                            .foregroundStyle(PocketPalette.muted)
                    }
                    ForEach(filteredDirectories) { directory in
                        Button {
                            PocketHaptics.selection()
                            searchQuery = ""
                            Task { await loadDirectory(at: directory.path) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: directory.isGitRepo ? "folder.fill.badge.gearshape" : "folder.fill")
                                    .foregroundStyle(directory.isGitRepo ? PocketPalette.accent : PocketPalette.amber)
                                Text(directory.name)
                                    .foregroundStyle(PocketPalette.ink)
                                    .lineLimit(1)
                                Spacer()
                                if directory.isGitRepo {
                                    Text("Git")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(PocketPalette.success)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(PocketPalette.success.opacity(0.12), in: Capsule())
                                }
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(PocketPalette.muted)
                            }
                        }
                        .disabled(isLoading)
                    }
                }
            }

            Section("文件（\(filteredFiles.count)）") {
                if filteredFiles.isEmpty {
                    Text(searchQuery.isEmpty ? "此目录没有可显示的文件" : "没有匹配的文件")
                        .foregroundStyle(PocketPalette.muted)
                }
                ForEach(filteredFiles) { file in
                    Button {
                        PocketHaptics.selection()
                        Task { await loadFile(file) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: symbolForFile(file))
                                .foregroundStyle(colorForFile(file))
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(file.name)
                                    .foregroundStyle(PocketPalette.ink)
                                    .lineLimit(1)
                                Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                                    .font(.caption2)
                                    .foregroundStyle(PocketPalette.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(PocketPalette.muted)
                        }
                    }
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = file.path
                            inbox.showToast("已复制文件路径", detail: file.path, style: .success)
                        } label: {
                            Label("复制文件路径", systemImage: "doc.on.doc")
                        }
                        if let onInsertPath {
                            Button {
                                onInsertPath(file.path)
                                dismiss()
                            } label: {
                                Label("引用路径到输入框", systemImage: "text.insert")
                            }
                        }
                    }
                    .disabled(isLoading)
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(PocketPalette.danger)
                    Button("重试") {
                        Task {
                            if let selectedFile { await loadFile(selectedFile) }
                            else { await loadDirectory(at: listing.path) }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .searchable(text: $searchQuery, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "筛选文件夹或文件")
        .refreshable {
            await loadDirectory(at: listing.path)
        }
        .overlay { if isLoading { ProgressView().padding(14).background(.regularMaterial, in: Capsule()) } }
    }

    private func filePreview(_ file: HostFileReadResponse) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(file.path)
                    .font(.caption2.monospaced())
                    .foregroundStyle(PocketPalette.muted)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                    .font(.caption2.monospaced())
                    .foregroundStyle(PocketPalette.muted)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(PocketPalette.surface)

            Divider().overlay(PocketPalette.line)

            if isImageFile(name: file.name, mimeType: file.mimeType) {
                if let previewImage {
                    ScrollView([.vertical, .horizontal]) {
                        Image(uiImage: previewImage)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity)
                            .padding(16)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if isLoadingImage {
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large)
                        Text("正在加载图片预览…")
                            .font(.subheadline)
                            .foregroundStyle(PocketPalette.muted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView(
                        "图片预览不可用",
                        systemImage: "photo",
                        description: Text("点击右上角下载按钮可导出或查看原图。")
                    )
                }
            } else if file.isBinary {
                ContentUnavailableView(
                    "二进制文件",
                    systemImage: "doc.zipper",
                    description: Text("此文件无法作为文本预览。可使用右上角下载按钮导出或分享。")
                )
            } else {
                if file.truncated {
                    Label("预览已截断（最多读取 256 KB）", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(PocketPalette.amber)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PocketPalette.amber.opacity(0.12))
                }
                ScrollView([.vertical, .horizontal]) {
                    Text(file.content ?? "（文件没有可显示的文本内容）")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(PocketPalette.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(PocketPalette.danger)
                    .padding()
            }
        }
    }

    // MARK: - Loading & File Helpers

    @MainActor
    private func loadDirectory(at path: String?) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            if let path, !path.isEmpty {
                listing = try await inbox.listFiles(at: path)
            } else {
                let root = try await inbox.listDirectories(at: nil)
                listing = try await inbox.listFiles(at: root.path)
            }
            selectedFile = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func loadFile(_ file: HostFileEntry) async {
        selectedFile = file
        isLoading = true
        errorMessage = nil
        previewImage = nil
        defer { isLoading = false }
        do {
            let loaded = try await inbox.readHostFile(at: file.path)
            preview = loaded
            selectedFile = nil
            if isImageFile(name: loaded.name, mimeType: loaded.mimeType),
               loaded.size <= Self.maximumInlineImageBytes {
                isLoadingImage = true
                defer { isLoadingImage = false }
                if let data = try? await inbox.downloadHostFile(at: loaded.path),
                   let image = UIImage(data: data) {
                    previewImage = image
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func prepareDownload(_ file: HostFileReadResponse) async {
        isDownloading = true
        errorMessage = nil
        defer { isDownloading = false }
        do {
            let data = try await inbox.downloadHostFile(at: file.path)
            let safeName = URL(fileURLWithPath: file.name).lastPathComponent
            let exportDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
            let destination = exportDir.appendingPathComponent(safeName.isEmpty ? "download" : safeName)
            try data.write(to: destination, options: .atomic)
            shareURL = destination
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func uploadSuccessBanner(path: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(PocketPalette.success)
            VStack(alignment: .leading, spacing: 2) {
                Text("上传成功")
                    .font(.subheadline.weight(.semibold))
                Text(path)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(PocketPalette.muted)
            }
            Spacer(minLength: 4)
            if let onInsertPath {
                Button("引用") {
                    PocketHaptics.notify(.success)
                    onInsertPath(path)
                    dismiss()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(PocketPalette.accent)
            } else {
                Button("复制路径") {
                    UIPasteboard.general.string = path
                    inbox.showToast("已复制文件路径", style: .success)
                }
                .font(.caption.weight(.semibold))
            }
            Button {
                withAnimation { uploadedPath = nil }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
            }
            .accessibilityLabel("关闭上传提示")
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }

    @MainActor
    private func uploadImportedFile(_ url: URL) async {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url, options: [.mappedIfSafe])
            let name = url.lastPathComponent.isEmpty ? "upload-\(UUID().uuidString)" : url.lastPathComponent
            await upload(data: data, name: name)
        } catch {
            uploadError = "读取文件失败：\(error.localizedDescription)"
        }
    }

    @MainActor
    private func uploadPhoto(_ item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                uploadError = "无法读取所选照片"
                return
            }
            let ext = Self.detectImageExtension(for: data)
            await upload(data: data, name: "photo-\(Self.timestamp()).\(ext)")
        } catch {
            uploadError = "读取照片失败：\(error.localizedDescription)"
        }
    }

    static func detectImageExtension(for data: Data) -> String {
        let bytes = [UInt8](data.prefix(12))
        if bytes.count >= 4, bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47 {
            return "png"
        }
        if bytes.count >= 3, bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46 {
            return "gif"
        }
        if bytes.count >= 12,
           bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46,
           bytes[8] == 0x57, bytes[9] == 0x45, bytes[10] == 0x42, bytes[11] == 0x50 {
            return "webp"
        }
        if bytes.count >= 12,
           bytes[4] == 0x66, bytes[5] == 0x74, bytes[6] == 0x79, bytes[7] == 0x70 {
            let brand = String(bytes: bytes[8..<12], encoding: .ascii)?.lowercased() ?? ""
            if brand.hasPrefix("hei") || brand == "mif1" || brand == "msf1" {
                return "heic"
            }
        }
        return "jpg"
    }

    private func isImageFile(name: String, mimeType: String?) -> Bool {
        if let mime = mimeType?.lowercased(), mime.hasPrefix("image/") {
            return true
        }
        let ext = URL(fileURLWithPath: name).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif"].contains(ext)
    }

    private func symbolForFile(_ file: HostFileEntry) -> String {
        if isImageFile(name: file.name, mimeType: nil) { return "photo" }
        return file.isBinary ? "doc.zipper" : "doc.text"
    }

    private func colorForFile(_ file: HostFileEntry) -> Color {
        if isImageFile(name: file.name, mimeType: nil) { return PocketPalette.violet }
        return file.isBinary ? PocketPalette.muted : PocketPalette.accent
    }

    private static func timestamp() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withDashSeparatorInDate, .withColonSeparatorInTime]
        return formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")
    }

    @MainActor
    private func upload(data: Data, name: String) async {
        let directory = listing?.path ?? initialPath ?? "/"
        await upload(PendingUpload(data: data, directory: directory, name: name), overwrite: false)
    }

    @MainActor
    private func upload(_ pending: PendingUpload, overwrite: Bool) async {
        guard pending.data.count <= Self.maximumUploadBytes else {
            uploadError = "文件超过 25 MB，无法上传"
            return
        }
        isUploading = true
        uploadError = nil
        defer { isUploading = false }
        do {
            let response = try await inbox.uploadHostFile(
                data: pending.data,
                directory: pending.directory,
                name: pending.name,
                overwrite: overwrite
            )
            PocketHaptics.notify(.success)
            withAnimation { uploadedPath = response.path }
            await loadDirectory(at: pending.directory)
        } catch let companionError as HostCompanionError {
            if case .fileExists = companionError {
                pendingUpload = pending
            } else {
                uploadError = companionError.localizedDescription
            }
        } catch {
            let message = error.localizedDescription
            if message.localizedCaseInsensitiveContains("409") ||
                message.localizedCaseInsensitiveContains("FILE_EXISTS") ||
                message.localizedCaseInsensitiveContains("已存在") {
                pendingUpload = pending
            } else {
                uploadError = message
            }
        }
    }

    private func breadcrumbSegments(for path: String, rootPath: String?) -> [BreadcrumbSegment] {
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

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
