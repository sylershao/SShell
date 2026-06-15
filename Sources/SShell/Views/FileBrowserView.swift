import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct FileBrowserView: View {
    @EnvironmentObject private var store: AppStore
    @State private var isDropTarget = false
    @State private var pathText = ""
    @State private var selectedFileIDs: Set<RemoteFileItem.ID> = []
    @State private var selectionAnchorID: RemoteFileItem.ID?
    @State private var showsTransferPopover = false
    @State private var sortColumn: FileSortColumn = .name
    @State private var sortAscending = true
    @State private var isPathFocused = false
    @State private var renameDraft: RemoteFileRenameDraft?
    let server: ServerProfile
    var tabID: WorkspaceTab.ID?

    private var currentPath: String {
        guard let tabID else { return "/home/\(server.username)" }
        return store.fileBrowserPath(for: tabID, server: server.id)
    }

    private var files: [RemoteFileItem] {
        guard let tabID else { return [] }
        return store.remoteFiles(for: tabID, server: server)
    }

    private var sortedFiles: [RemoteFileItem] {
        files.sorted { lhs, rhs in
            let result: ComparisonResult
            switch sortColumn {
            case .name:
                result = lhs.name.localizedStandardCompare(rhs.name)
            case .permissions:
                result = lhs.permissions.localizedStandardCompare(rhs.permissions)
            case .size:
                if lhs.size == rhs.size {
                    result = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    result = lhs.size < rhs.size ? .orderedAscending : .orderedDescending
                }
            case .modified:
                if lhs.modifiedAt == rhs.modifiedAt {
                    result = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    result = lhs.modifiedAt < rhs.modifiedAt ? .orderedAscending : .orderedDescending
                }
            }
            return sortAscending ? result != .orderedDescending : result == .orderedDescending
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                FileToolbarIconButton(title: "Back", systemImage: "chevron.left") {
                    if let tabID {
                        store.navigateFileBrowserBack(tabID: tabID)
                    }
                }
                .disabled(!store.canNavigateFileBrowserBack(tabID: tabID))

                FileToolbarIconButton(title: "Forward", systemImage: "chevron.right") {
                    if let tabID {
                        store.navigateFileBrowserForward(tabID: tabID)
                    }
                }
                .disabled(!store.canNavigateFileBrowserForward(tabID: tabID))

                FileToolbarIconButton(title: "Up One Level", systemImage: "arrow.up") {
                    if let tabID {
                        store.navigateFileBrowserUp(tabID: tabID)
                    }
                }

                ShortcutPathField(
                    text: $pathText,
                    placeholder: "Remote path",
                    font: .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize + 1, weight: .regular),
                    textColor: .secondaryLabelColor,
                    onSubmit: enterPath,
                    onEditingChanged: { isEditing in
                        isPathFocused = isEditing
                    }
                )
                    .onSubmit(enterPath)
                    .frame(minWidth: 180, maxWidth: .infinity)
                    .frame(height: ToolbarControlMetrics.height)
                    .layoutPriority(1)

                FileToolbarIconButton(title: "Refresh Directory", systemImage: "arrow.clockwise") {
                    if let tabID {
                        store.refreshFileBrowser(tabID: tabID)
                    }
                }

                FileToolbarIconButton(title: "New Folder", systemImage: "folder.badge.plus") {
                    if let tabID {
                        store.createRemoteFolder(tabID: tabID)
                    }
                }
                FileToolbarIconButton(title: "New TXT File", systemImage: "doc.badge.plus") {
                    if let tabID {
                        store.createRemoteTextFile(tabID: tabID)
                    }
                }

                FileToolbarIconButton(title: "Upload", systemImage: "square.and.arrow.up") {
                    chooseUploadFiles()
                }
                FileToolbarIconButton(title: "Download", systemImage: "square.and.arrow.down") {
                    chooseDownloadDestination()
                }

                TransferProgressIndicator(transfers: store.activeFileTransfers)
                    .onTapGesture {
                        showsTransferPopover.toggle()
                    }
                    .popover(isPresented: $showsTransferPopover, arrowEdge: .bottom) {
                        TransferPopover(
                            transfers: store.fileTransfers,
                            onCancel: { id in
                                store.cancelFileTransfer(id)
                            },
                            onReveal: revealLocalPathInFinder
                        )
                        .frame(width: 320)
                    }
            }
            .frame(height: ToolbarControlMetrics.height)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(store.reducedGlass ? AnyShapeStyle(Color(nsColor: .controlBackgroundColor)) : AnyShapeStyle(.regularMaterial))

            if let tabID, let error = store.fileBrowserError(for: tabID) {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color(nsColor: .textBackgroundColor).opacity(0.55))
            }

            FileBrowserTable(
                files: sortedFiles,
                currentPath: currentPath,
                selectedFileIDs: $selectedFileIDs,
                sortColumn: sortColumn,
                sortAscending: sortAscending,
                onSort: sortByColumn,
                onSelect: selectFile,
                onOpenDirectory: { item in
                    guard item.isDirectory, let tabID else { return }
                    store.openRemoteDirectory(item.path, in: tabID)
                },
                onPaste: { item in
                    store.pasteClipboard(intoRemoteDirectory: item.isDirectory ? item.path : currentPath, tabID: tabID)
                },
                onDownload: { item in
                    chooseDownloadDestination(for: [item])
                },
                onDownloadArchive: { item in
                    chooseArchiveDownloadDestination(for: item)
                },
                onRename: { item in
                    beginRename(item)
                },
                onDelete: { item in
                    confirmDelete(item)
                },
                draggedPaths: { item in
                    draggedPaths(for: item)
                },
                onDropRemoteItems: { providers, target in
                    handleRemoteItemDrop(providers, into: target)
                }
            )
            .overlay {
                if isDropTarget {
                    Rectangle()
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .padding(8)
                }
            }
            .onDrop(of: [UTType.fileURL], isTargeted: $isDropTarget) { providers in
                handleDrop(providers)
            }
        }
        .onAppear {
            pathText = currentPath
            if let tabID {
                store.loadFileBrowser(tabID: tabID)
            }
        }
        .onReceive(store.$fileBrowserPaths) { paths in
            guard let tabID else { return }
            if !isPathFocused {
                pathText = paths[tabID] ?? currentPath
            }
        }
        .onReceive(store.$fileBrowserSelectionRequests) { _ in
            applyPendingSelectionIfAvailable()
        }
        .onReceive(store.$remoteFileItems) { _ in
            applyPendingSelectionIfAvailable()
        }
        .sheet(item: $renameDraft) { draft in
            RemoteFileRenameView(
                draft: draft,
                onCancel: {
                    renameDraft = nil
                },
                onRename: { name in
                    commitRename(draft.item, to: name)
                }
            )
        }
    }

    private func enterPath() {
        guard let tabID else { return }
        isPathFocused = false
        store.setFileBrowserPath(pathText, for: tabID)
    }

    private func sortByColumn(_ column: FileSortColumn) {
        if sortColumn == column {
            sortAscending.toggle()
        } else {
            sortColumn = column
            sortAscending = true
        }
    }

    private func applyPendingSelectionIfAvailable() {
        guard let tabID,
              let requestedID = store.fileBrowserSelectionRequests[tabID],
              files.contains(where: { $0.id == requestedID })
        else { return }

        sortColumn = .modified
        sortAscending = false
        selectedFileIDs = [requestedID]
        selectionAnchorID = requestedID
        store.clearFileBrowserSelectionRequest(tabID: tabID)
    }

    private func selectFile(_ item: RemoteFileItem, modifiers: FileClickModifiers) {
        let visibleIDs = sortedFiles.map(\.id)
        if modifiers.isShiftPressed,
           let anchorID = selectionAnchorID ?? selectedFileIDs.first,
           let anchorIndex = visibleIDs.firstIndex(of: anchorID),
           let targetIndex = visibleIDs.firstIndex(of: item.id) {
            let bounds = min(anchorIndex, targetIndex)...max(anchorIndex, targetIndex)
            let rangeSelection = Set(visibleIDs[bounds])
            if modifiers.isDiscontiguousSelection {
                selectedFileIDs.formUnion(rangeSelection)
            } else {
                selectedFileIDs = rangeSelection
            }
            return
        }

        if modifiers.isDiscontiguousSelection {
            if selectedFileIDs.contains(item.id) {
                selectedFileIDs.remove(item.id)
            } else {
                selectedFileIDs.insert(item.id)
            }
            selectionAnchorID = item.id
            return
        }

        selectedFileIDs = [item.id]
        selectionAnchorID = item.id
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let targetPath = currentPath
        let targetTabID = tabID
        let lock = NSLock()
        var paths: [String] = []
        let group = DispatchGroup()

        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                let url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    url = item as? URL
                }
                guard let url else { return }
                lock.lock()
                paths.append(url.path)
                lock.unlock()
            }
        }

        group.notify(queue: .main) {
            store.noteFinderUpload(localPaths: paths, to: targetPath, tabID: targetTabID)
        }

        return true
    }

    private func chooseUploadFiles() {
        guard tabID != nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Upload"
        guard panel.runModal() == .OK else { return }
        store.noteFinderUpload(localPaths: panel.urls.map(\.path), to: currentPath, tabID: tabID)
        showsTransferPopover = true
    }

    private func chooseDownloadDestination() {
        let selectedItems = files.filter { selectedFileIDs.contains($0.id) }
        guard !selectedItems.isEmpty else { return }
        chooseDownloadDestination(for: selectedItems)
    }

    private func chooseDownloadDestination(for selectedItems: [RemoteFileItem]) {
        guard !selectedItems.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Download"
        guard panel.runModal() == .OK,
              let directory = panel.url
        else { return }
        for item in selectedItems {
            store.noteFinderDownload(item: item, to: directory.appendingPathComponent(item.name).path, tabID: tabID)
        }
        showsTransferPopover = true
    }

    private func chooseArchiveDownloadDestination(for item: RemoteFileItem) {
        guard item.isDirectory else {
            chooseDownloadDestination(for: [item])
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = item.name + ".tar.gz"
        panel.allowedContentTypes = [.gzip]
        panel.canCreateDirectories = true
        panel.prompt = "Download"
        guard panel.runModal() == .OK,
              let url = panel.url
        else { return }
        store.noteFinderDownloadArchive(item: item, to: url.path, tabID: tabID)
        showsTransferPopover = true
    }

    private func confirmDelete(_ item: RemoteFileItem) {
        guard let tabID else { return }
        let alert = NSAlert()
        alert.messageText = item.isDirectory ? "Delete Folder?" : "Delete File?"
        alert.informativeText = "This will permanently delete \(item.name) from \(server.name)."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        selectedFileIDs.remove(item.id)
        if selectionAnchorID == item.id {
            selectionAnchorID = selectedFileIDs.first
        }
        store.deleteRemoteItem(item, tabID: tabID)
    }

    private func beginRename(_ item: RemoteFileItem) {
        selectedFileIDs = [item.id]
        selectionAnchorID = item.id
        renameDraft = RemoteFileRenameDraft(item: item, name: item.name)
    }

    private func commitRename(_ item: RemoteFileItem, to name: String) {
        guard let tabID else { return }
        renameDraft = nil
        store.renameRemoteItem(item, to: name, tabID: tabID)
    }

    private func draggedPaths(for item: RemoteFileItem) -> [RemoteFileItem.ID] {
        if selectedFileIDs.contains(item.id), selectedFileIDs.count > 1 {
            return files
                .map(\.id)
                .filter { selectedFileIDs.contains($0) }
        }
        selectedFileIDs = [item.id]
        return [item.id]
    }

    private func handleRemoteItemDrop(_ providers: [NSItemProvider], into target: RemoteFileItem) -> Bool {
        guard let tabID, target.isDirectory else { return false }
        return RemoteFileDrag.loadPaths(from: providers) { paths in
            let movablePaths = paths.filter { path in
                path != target.path
            }
            guard !movablePaths.isEmpty else { return }
            selectedFileIDs.subtract(movablePaths)
            if let anchorID = selectionAnchorID, movablePaths.contains(anchorID) {
                selectionAnchorID = selectedFileIDs.first
            }
            store.moveRemoteItems(movablePaths, into: target.path, tabID: tabID)
        }
    }

    private func revealLocalPathInFinder(_ path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }
}

private struct RemoteFileDragPayload: Codable {
    var paths: [RemoteFileItem.ID]
}

private struct RemoteFileRenameDraft: Identifiable {
    let id = UUID()
    var item: RemoteFileItem
    var name: String
}

private struct RemoteFileRenameView: View {
    @FocusState private var isNameFocused: Bool
    @State private var name: String
    let draft: RemoteFileRenameDraft
    let onCancel: () -> Void
    let onRename: (String) -> Void

    init(
        draft: RemoteFileRenameDraft,
        onCancel: @escaping () -> Void,
        onRename: @escaping (String) -> Void
    ) {
        self.draft = draft
        self.onCancel = onCancel
        self.onRename = onRename
        _name = State(initialValue: draft.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(draft.item.isDirectory ? "Rename Folder" : "Rename File")
                .font(.headline)

            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($isNameFocused)
                .onSubmit(rename)

            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                Button("Rename") {
                    rename()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isValidName)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear {
            isNameFocused = true
        }
    }

    private var isValidName: Bool {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmedName.isEmpty &&
            !trimmedName.contains("/") &&
            !trimmedName.contains("\u{0}")
    }

    private func rename() {
        guard isValidName else { return }
        onRename(name)
    }
}

private enum RemoteFileDrag {
    static let type = UTType(exportedAs: "com.sshell.remote-file-items")
    static let pasteboardType = NSPasteboard.PasteboardType(type.identifier)

    static func provider(paths: [RemoteFileItem.ID]) -> NSItemProvider {
        let provider = NSItemProvider()
        let data = payloadData(paths: paths)
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }

    static func pasteboardItem(paths: [RemoteFileItem.ID]) -> NSPasteboardItem? {
        guard !paths.isEmpty else { return nil }
        let item = NSPasteboardItem()
        item.setData(payloadData(paths: paths), forType: pasteboardType)
        return item
    }

    static func loadPaths(from providers: [NSItemProvider], completion: @escaping ([RemoteFileItem.ID]) -> Void) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(type.identifier) }) else {
            return false
        }

        provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
            guard let data,
                  let payload = try? JSONDecoder().decode(RemoteFileDragPayload.self, from: data)
            else { return }
            DispatchQueue.main.async {
                completion(payload.paths)
            }
        }
        return true
    }

    private static func payloadData(paths: [RemoteFileItem.ID]) -> Data {
        let payload = RemoteFileDragPayload(paths: paths)
        return (try? JSONEncoder().encode(payload)) ?? Data()
    }
}

private struct FileToolbarIconButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.callout)
                .foregroundStyle(.primary)
                .frame(width: 28, height: ToolbarControlMetrics.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
    }
}

private enum FileSortColumn: CaseIterable {
    case name
    case permissions
    case size
    case modified

    var title: String {
        switch self {
        case .name: return "Name"
        case .permissions: return "Permissions"
        case .size: return "Size"
        case .modified: return "Modified"
        }
    }

    var alignment: Alignment {
        switch self {
        case .size:
            return .trailing
        default:
            return .leading
        }
    }
}

private struct FileClickModifiers {
    var isShiftPressed: Bool
    var isDiscontiguousSelection: Bool

    static let plain = FileClickModifiers(isShiftPressed: false, isDiscontiguousSelection: false)

    init(isShiftPressed: Bool, isDiscontiguousSelection: Bool) {
        self.isShiftPressed = isShiftPressed
        self.isDiscontiguousSelection = isDiscontiguousSelection
    }

    init(event: NSEvent) {
        let flags = event.modifierFlags
        isShiftPressed = flags.contains(.shift)
        isDiscontiguousSelection = flags.contains(.control) || flags.contains(.command)
    }
}

private struct FileBrowserTable: View {
    let files: [RemoteFileItem]
    let currentPath: String
    @Binding var selectedFileIDs: Set<RemoteFileItem.ID>
    let sortColumn: FileSortColumn
    let sortAscending: Bool
    let onSort: (FileSortColumn) -> Void
    let onSelect: (RemoteFileItem, FileClickModifiers) -> Void
    let onOpenDirectory: (RemoteFileItem) -> Void
    let onPaste: (RemoteFileItem) -> Void
    let onDownload: (RemoteFileItem) -> Void
    let onDownloadArchive: (RemoteFileItem) -> Void
    let onRename: (RemoteFileItem) -> Void
    let onDelete: (RemoteFileItem) -> Void
    let draggedPaths: (RemoteFileItem) -> [RemoteFileItem.ID]
    let onDropRemoteItems: ([NSItemProvider], RemoteFileItem) -> Bool

    var body: some View {
        VStack(spacing: 0) {
            FileBrowserHeader(sortColumn: sortColumn, sortAscending: sortAscending, onSort: onSort)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(files) { item in
                        FileBrowserRow(
                            item: item,
                            currentPath: currentPath,
                            isSelected: selectedFileIDs.contains(item.id),
                            onSelect: { modifiers in
                                onSelect(item, modifiers)
                            },
                            onOpenDirectory: {
                                onOpenDirectory(item)
                            },
                            onPaste: {
                                onPaste(item)
                            },
                            onDownload: {
                                onDownload(item)
                            },
                            onDownloadArchive: {
                                onDownloadArchive(item)
                            },
                            onRename: {
                                onRename(item)
                            },
                            onDelete: {
                                onDelete(item)
                            },
                            draggedPaths: {
                                draggedPaths(item)
                            },
                            onDropRemoteItems: { providers in
                                onDropRemoteItems(providers, item)
                            }
                        )
                    }
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct FileBrowserHeader: View {
    let sortColumn: FileSortColumn
    let sortAscending: Bool
    let onSort: (FileSortColumn) -> Void

    var body: some View {
        HStack(spacing: 0) {
            headerButton(.name)
                .frame(maxWidth: .infinity, alignment: .leading)
            columnSeparator
            headerButton(.permissions)
                .frame(width: 112, alignment: .leading)
            columnSeparator
            headerButton(.size)
                .frame(width: 100, alignment: .trailing)
            columnSeparator
            headerButton(.modified)
                .frame(width: 164, alignment: .leading)
        }
        .frame(height: 28)
        .padding(.horizontal, 10)
        .background(.bar)
    }

    private func headerButton(_ column: FileSortColumn) -> some View {
        Button {
            onSort(column)
        } label: {
            HStack(spacing: 4) {
                Text(column.title)
                if sortColumn == column {
                    Image(systemName: sortAscending ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: column.alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Sort by \(column.title)")
    }

    private var columnSeparator: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor).opacity(0.45))
            .frame(width: 0.5, height: 16)
            .padding(.horizontal, 8)
    }
}

private struct FileBrowserRow: View {
    let item: RemoteFileItem
    let currentPath: String
    let isSelected: Bool
    let onSelect: (FileClickModifiers) -> Void
    let onOpenDirectory: () -> Void
    let onPaste: () -> Void
    let onDownload: () -> Void
    let onDownloadArchive: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void
    let draggedPaths: () -> [RemoteFileItem.ID]
    let onDropRemoteItems: ([NSItemProvider]) -> Bool
    @State private var isRemoteDropTarget = false

    var body: some View {
        HStack(spacing: 0) {
            Label(item.name, systemImage: item.isDirectory ? "folder" : "doc")
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            rowSeparator
            Text(item.permissions)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .frame(width: 112, alignment: .leading)
            rowSeparator
            Text(item.isDirectory ? "--" : ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                .foregroundStyle(.secondary)
                .frame(width: 100, alignment: .trailing)
            rowSeparator
            Text(item.modifiedAt, format: .dateTime.year().month().day().hour().minute())
                .foregroundStyle(.secondary)
                .frame(width: 164, alignment: .leading)
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(rowBackground)
        .contentShape(Rectangle())
        .overlay {
            FileRowClickSurface(
                onSingleClick: onSelect,
                onDoubleClick: {
                    onSelect(.plain)
                    if item.isDirectory {
                        onOpenDirectory()
                    }
                },
                onDrag: {
                    RemoteFileDrag.pasteboardItem(paths: draggedPaths())
                }
            )
        }
        .onDrag {
            RemoteFileDrag.provider(paths: draggedPaths())
        }
        .onDrop(of: [RemoteFileDrag.type], isTargeted: $isRemoteDropTarget) { providers in
            guard item.isDirectory else { return false }
            return onDropRemoteItems(providers)
        }
        .contextMenu(ContextMenu {
            Button("Download") {
                onSelect(.plain)
                onDownload()
            }
            if item.isDirectory {
                Button("Download as Archive") {
                    onSelect(.plain)
                    onDownloadArchive()
                }
            }
            Divider()
            Button("Copy") {
                ClipboardService.copy(item.path)
            }
            Button("Paste") {
                onPaste()
            }
            Divider()
            Button("Copy Current Directory Path") {
                ClipboardService.copy(currentPath)
            }
            Button("Copy File Path") {
                ClipboardService.copy(item.path)
            }
            Divider()
            Group {
                Button("Rename") {
                    onSelect(.plain)
                    onRename()
                }
                Button("Delete") {
                    onSelect(.plain)
                    onDelete()
                }
            }
        })
    }

    private var rowBackground: some ShapeStyle {
        if item.isDirectory && isRemoteDropTarget {
            return AnyShapeStyle(Color.accentColor.opacity(0.28))
        }
        if isSelected {
            return AnyShapeStyle(Color.accentColor.opacity(0.18))
        }
        return AnyShapeStyle(Color.clear)
    }

    private var rowSeparator: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor).opacity(0.25))
            .frame(width: 0.5, height: 16)
            .padding(.horizontal, 8)
    }
}

private struct FileRowClickSurface: NSViewRepresentable {
    let onSingleClick: (FileClickModifiers) -> Void
    let onDoubleClick: () -> Void
    let onDrag: () -> NSPasteboardItem?

    func makeNSView(context: Context) -> FileRowClickNSView {
        let view = FileRowClickNSView()
        view.onSingleClick = onSingleClick
        view.onDoubleClick = onDoubleClick
        view.onDrag = onDrag
        return view
    }

    func updateNSView(_ nsView: FileRowClickNSView, context: Context) {
        nsView.onSingleClick = onSingleClick
        nsView.onDoubleClick = onDoubleClick
        nsView.onDrag = onDrag
    }
}

private final class FileRowClickNSView: NSView, NSDraggingSource {
    var onSingleClick: ((FileClickModifiers) -> Void)?
    var onDoubleClick: (() -> Void)?
    var onDrag: (() -> NSPasteboardItem?)?

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.clickCount >= 2 {
            onDoubleClick?()
        } else {
            onSingleClick?(FileClickModifiers(event: event))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pasteboardItem = onDrag?() else { return }
        let draggingItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
        draggingItem.setDraggingFrame(bounds, contents: dragImage())
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .move
    }

    private func dragImage() -> NSImage {
        let image = NSImage(size: bounds.size)
        image.lockFocus()
        NSColor.selectedContentBackgroundColor.withAlphaComponent(0.18).setFill()
        bounds.fill()
        image.unlockFocus()
        return image
    }
}

private struct TransferProgressIndicator: View {
    let transfers: [FileTransferProgress]

    private var progress: Double {
        guard !transfers.isEmpty else { return 0 }
        return transfers.map(\.progress).reduce(0, +) / Double(transfers.count)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Capsule()
                .fill(Color(nsColor: .separatorColor).opacity(0.35))
            Capsule()
                .fill(transfers.isEmpty ? Color.secondary.opacity(0.35) : Color.accentColor)
                .frame(height: max(3, 28 * progress))
        }
        .frame(width: 5, height: 28)
        .opacity(transfers.isEmpty ? 0.35 : 1)
        .help("Transfer Progress")
    }
}

private struct TransferPopover: View {
    let transfers: [FileTransferProgress]
    let onCancel: (FileTransferProgress.ID) -> Void
    let onReveal: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Transfers")
                .font(.headline)
            if transfers.isEmpty {
                Text("No active transfer")
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(transfers) { transfer in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Label(transfer.fileName, systemImage: transfer.direction == .upload ? "square.and.arrow.up" : "square.and.arrow.down")
                                        .lineLimit(1)
                                    Spacer()
                                    if transfer.direction == .download {
                                        Button {
                                            onReveal(transfer.destinationPath)
                                        } label: {
                                            Image(systemName: "folder")
                                        }
                                        .buttonStyle(.borderless)
                                        .help("Open Containing Folder")
                                    }
                                    if transfer.isActive {
                                        Button {
                                            onCancel(transfer.id)
                                        } label: {
                                            Image(systemName: "stop.fill")
                                        }
                                        .buttonStyle(.borderless)
                                        .help("Stop Transfer")
                                    }
                                }
                                ProgressView(value: transfer.progress)
                                HStack {
                                    Text(transfer.speedText)
                                    Spacer()
                                    Text(transfer.etaText)
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                if let errorMessage = transfer.errorMessage,
                                   !errorMessage.isEmpty {
                                    Text(errorMessage)
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                        .lineLimit(3)
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: 260)
            }
        }
        .padding(14)
    }
}
