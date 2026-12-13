import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MTPDevice: Identifiable, Equatable {
    let name: String, bus: UInt32, address: UInt8, speed: Int32
    var id: String { "\(bus):\(address)" }
}
struct Storage: Identifiable, Equatable { let id: UInt32, name: String, capacity: UInt64, free: UInt64 }
struct RemoteFile: Identifiable, Equatable { let id: UInt32, name: String, size: UInt64, folder: Bool }
final class CollectionBox<T> { var items: [T] = [] }

final class TransferProgress {
    private let lock = NSLock()
    private var cancelled = false
    private var last = Date.distantPast
    private let began = Date()
    let update: (Double, String) -> Void
    init(update: @escaping (Double, String) -> Void) { self.update = update }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func report(_ sent: UInt64, _ total: UInt64) -> Int32 {
        lock.lock(); defer { lock.unlock() }
        if cancelled { return 1 }
        let now = Date()
        if now.timeIntervalSince(last) >= 0.1 || sent == total {
            last = now
            let rate = Double(sent) / max(now.timeIntervalSince(began), 0.001) / 1_000_000
            let percent = total == 0 ? 0 : min(Double(sent) / Double(total), 1)
            let text = String(format: "%.1f MB/s · %@ / %@", rate,
                ByteCountFormatter.string(fromByteCount: Int64(clamping: sent), countStyle: .file),
                ByteCountFormatter.string(fromByteCount: Int64(clamping: total), countStyle: .file))
            DispatchQueue.main.async { self.update(percent, text) }
        }
        return 0
    }
}

/// Thread-safe cancellation token spanning an entire multi-file or recursive transfer.
final class OperationCancellation {
    private let lock = NSLock()
    private var cancelled = false
    private weak var activeTransfer: TransferProgress?

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    func attach(_ transfer: TransferProgress) {
        lock.lock()
        activeTransfer = transfer
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel { transfer.cancel() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let transfer = activeTransfer
        lock.unlock()
        transfer?.cancel()
    }
}

private let progressCallback: AFTProgress = { sent, total, context in
    guard let context else { return 0 }
    return Unmanaged<TransferProgress>.fromOpaque(context).takeUnretainedValue().report(sent, total)
}

final class MTPModel: ObservableObject {
    @Published var devices: [MTPDevice] = []
    @Published var selectedDevice = ""
    @Published var storages: [Storage] = []
    @Published var selectedStorage: UInt32 = 0
    @Published var files: [RemoteFile] = []
    @Published var path: [(UInt32, String)] = []
    @Published var busy = false
    @Published var transferring = false
    @Published var status = L("Connect and unlock your phone, then select USB file transfer (MTP).")
    @Published var error = ""
    @Published var progress: Double = 0
    @Published var throughput = ""
    @Published var compatibility = false
    private let queue = DispatchQueue(label: "io.aft.mtp", qos: .userInitiated)
    private var session: UnsafeMutableRawPointer?
    private var operation: OperationCancellation?
    private var suppressSelectionHandlers = false
    var folder: UInt32 { path.last?.0 ?? 0 }
    var connected: Bool { !storages.isEmpty }
    var selectedDeviceInfo: MTPDevice? { devices.first(where: { $0.id == selectedDevice }) }
    var currentStorage: Storage? { storages.first(where: { $0.id == selectedStorage }) }
    var link: String { selectedDeviceInfo.map { ArgumentParser.usbLabel($0.speed) } ?? L("Not Connected") }
    var isSuperSpeed: Bool { (selectedDeviceInfo?.speed ?? 0) >= 4 }

    init() { queue.async { aft_init() } }
    deinit {
        let handle = session
        session = nil
        if let handle { queue.async { aft_close(handle) } }
    }

    private func work(_ label: String, isTransfer: Bool = false, action: @escaping (OperationCancellation) throws -> Void, done: (() -> Void)? = nil) {
        guard !busy else { return }
        let token = OperationCancellation()
        operation = token
        busy = true; transferring = isTransfer; status = label; progress = 0; throughput = ""
        queue.async {
            do {
                try action(token)
                DispatchQueue.main.async {
                    self.busy = false; self.transferring = false; self.operation = nil
                    self.progress = 0; self.throughput = ""
                    self.status = L("Done")
                    done?()
                }
            } catch {
                let text = error.localizedDescription
                DispatchQueue.main.async {
                    self.busy = false; self.transferring = false; self.operation = nil
                    self.progress = 0; self.throughput = ""
                    self.error = text; self.status = L("Operation Incomplete")
                }
            }
        }
    }

    private func failure() -> CoreError { .message(L(String(cString: aft_error(session)))) }

    func handleDeviceSelectionChange() {
        guard !suppressSelectionHandlers, !busy else { return }
        if selectedDevice.isEmpty { disconnect() } else { connect() }
    }

    func handleStorageSelectionChange() {
        guard !suppressSelectionHandlers else { return }
        path = []
        if selectedStorage == 0 {
            files = []
            return
        }
        if !busy { refresh() }
    }

    func disconnect() {
        guard !busy else { return }
        suppressSelectionHandlers = true
        storages = []; files = []; path = []; selectedStorage = 0
        suppressSelectionHandlers = false
        status = L("Connect and unlock your phone, then select USB file transfer (MTP).")
        queue.async {
            aft_close(self.session)
            self.session = nil
        }
    }

    func scan() {
        work(L("Looking for MTP devices…"), action: { _ in
            aft_close(self.session); self.session = nil
            let box = CollectionBox<MTPDevice>()
            let ptr = Unmanaged.passUnretained(box).toOpaque()
            let result = aft_devices({ _, name, bus, address, speed, ctx in
                let box = Unmanaged<CollectionBox<MTPDevice>>.fromOpaque(ctx!).takeUnretainedValue()
                box.items.append(MTPDevice(name: String(cString: name!), bus: bus, address: address, speed: speed))
            }, ptr)
            guard result >= 0 else { throw CoreError.message(L("USB detection failed. Quit other MTP apps and reconnect.")) }
            let devices = box.items
            DispatchQueue.main.async {
                self.suppressSelectionHandlers = true
                self.devices = devices; self.storages = []; self.files = []; self.path = []
                self.selectedStorage = 0
                self.selectedDevice = devices.first?.id ?? ""
                self.suppressSelectionHandlers = false
            }
        }, done: {
            if !self.devices.isEmpty { self.connect() }
            else { self.status = L("No device found. Unlock your phone, select file transfer, then refresh devices.") }
        })
    }

    func connect() {
        guard let device = devices.first(where: { $0.id == selectedDevice }) else { disconnect(); return }
        // Set environment variable on the main thread before opening, avoiding concurrent getenv races.
        setenv("AFT_USB_COMPAT", compatibility ? "1" : "0", 1)
        suppressSelectionHandlers = true
        storages = []; files = []; path = []; selectedStorage = 0
        suppressSelectionHandlers = false
        work(L("Opening %@…", device.name), action: { _ in
            aft_close(self.session); self.session = nil
            self.session = aft_open(device.bus, device.address)
            guard self.session != nil else { throw self.failure() }
            let storage = try self.fetchStorages()
            guard !storage.isEmpty else { throw CoreError.message(L("No accessible storage. Unlock your phone and enable file transfer.")) }
            DispatchQueue.main.async {
                self.suppressSelectionHandlers = true
                self.storages = storage; self.selectedStorage = storage[0].id; self.path = []; self.files = []
                self.suppressSelectionHandlers = false
            }
        }, done: { self.refresh() })
    }

    private func fetchStorages() throws -> [Storage] {
        let box = CollectionBox<Storage>()
        let ret = aft_storages(session, { id, name, capacity, free, ctx in
            Unmanaged<CollectionBox<Storage>>.fromOpaque(ctx!).takeUnretainedValue().items.append(
                Storage(id: id, name: String(cString: name!), capacity: capacity, free: free))
        }, Unmanaged.passUnretained(box).toOpaque())
        guard ret == 0 else { throw failure() }
        return box.items
    }

    private func list(_ storage: UInt32, _ parent: UInt32) throws -> [RemoteFile] {
        let box = CollectionBox<RemoteFile>()
        let ret = aft_list(session, storage, parent, { id, name, size, folder, ctx in
            Unmanaged<CollectionBox<RemoteFile>>.fromOpaque(ctx!).takeUnretainedValue().items.append(
                RemoteFile(id: id, name: String(cString: name!), size: size, folder: folder != 0))
        }, Unmanaged.passUnretained(box).toOpaque())
        guard ret == 0 else { throw failure() }
        return box.items.sorted { $0.folder != $1.folder ? $0.folder : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func refresh() {
        guard connected, selectedStorage != 0 else { return }
        let storage = selectedStorage, parent = folder
        work(L("Reading folder…"), action: { _ in
            let files = try self.list(storage, parent)
            let updatedStorages = try? self.fetchStorages()
            DispatchQueue.main.async {
                self.files = files
                if let updatedStorages, !updatedStorages.isEmpty {
                    self.storages = updatedStorages
                }
            }
        })
    }

    func enter(_ file: RemoteFile) { guard file.folder && !busy else { return }; path.append((file.id, file.name)); refresh() }
    func up() { guard !path.isEmpty && !busy else { return }; path.removeLast(); refresh() }
    func navigate(toDepth depth: Int) {
        guard !busy, depth >= 0, depth < path.count else { return }
        path = Array(path.prefix(depth))
        refresh()
    }
    func cancel() { operation?.cancel() }

    func mkdir(_ name: String) {
        guard connected, selectedStorage != 0 else { return }
        let storage = selectedStorage, parent = folder
        work(L("Creating folder…"), action: { _ in
            let name = try ArgumentParser.safeName(name)
            guard !((try self.list(storage, parent)).contains { $0.name == name }) else { throw CoreError.message(L("A file or folder with this name already exists.")) }
            guard aft_mkdir(self.session, storage, parent, name) != 0 else { throw self.failure() }
        }, done: { self.refresh() })
    }

    func remove(_ file: RemoteFile) {
        guard connected, selectedStorage != 0 else { return }
        work(L("Deleting %@…", file.name), action: { _ in
            guard aft_delete(self.session, file.id) == 0 else { throw self.failure() }
        }, done: { self.refresh() })
    }

    private func makeProgress(for token: OperationCancellation) -> TransferProgress {
        let box = TransferProgress { [weak self] pct, text in
            guard let self, self.operation === token else { return }
            self.progress = pct
            self.throughput = text
        }
        token.attach(box)
        return box
    }

    func upload(_ urls: [URL]) {
        guard connected, selectedStorage != 0, !urls.isEmpty else { return }
        let storage = selectedStorage, parent = folder
        work(L("Uploading %@ item(s)…", String(urls.count)), isTransfer: true, action: { token in
            var existing = Set((try self.list(storage, parent)).map(\.name))
            for url in urls {
                try self.uploadTree(url, storage: storage, parent: parent, existing: &existing, token: token)
            }
        }, done: { self.refresh() })
    }

    private func uploadTree(_ url: URL, storage: UInt32, parent: UInt32, existing: inout Set<String>, token: OperationCancellation) throws {
        if token.isCancelled {
            throw CoreError.message(L("Upload cancelled. A partial file may remain on the device; refresh to check."))
        }
        let name = try ArgumentParser.safeName(url.lastPathComponent)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let type = attributes[.type] as? FileAttributeType
        guard type == .typeRegular || type == .typeDirectory else { throw CoreError.message(L("Symbolic links and special files cannot be uploaded: %@", name)) }
        guard !existing.contains(name) else { throw CoreError.message(L("%@ already exists on the device. Upload stopped to avoid overwriting. Rename it and try again.", name)) }
        if type == .typeDirectory {
            let id = aft_mkdir(session, storage, parent, name)
            guard id != 0 else { throw failure() }
            existing.insert(name)
            var childExisting = Set<String>()
            for child in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
                try uploadTree(child, storage: storage, parent: id, existing: &childExisting, token: token)
            }
        } else {
            let box = makeProgress(for: token)
            let ret = aft_upload(session, storage, parent, url.path, name, progressCallback, Unmanaged.passUnretained(box).toOpaque())
            guard ret == 0 else { throw CoreError.message((box.isCancelled || token.isCancelled) ? L("Upload cancelled. A partial file may remain on the device; refresh to check.") : L(String(cString: aft_error(session)))) }
            existing.insert(name)
        }
    }

    func download(_ file: RemoteFile, to directory: URL) {
        guard connected, selectedStorage != 0 else { return }
        let storage = selectedStorage
        work(L("Downloading %@…", file.name), isTransfer: true, action: { token in
            try self.downloadTree(file, storage: storage, directory: directory, token: token)
        })
    }

    private func downloadTree(_ file: RemoteFile, storage: UInt32, directory: URL, token: OperationCancellation) throws {
        if token.isCancelled { throw CoreError.message(L("Download cancelled.")) }
        let name = try ArgumentParser.safeName(file.name)
        let destination = directory.appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw CoreError.message(L("%@ already exists locally. Choose a different download folder or rename the item.", name)) }
        if file.folder {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
            for child in try list(storage, file.id) { try downloadTree(child, storage: storage, directory: destination, token: token) }
        } else {
            // Use an exclusive, private temporary directory; final files appear only on success.
            let tempDir = directory.appendingPathComponent(".aft-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: tempDir) }
            let partial = tempDir.appendingPathComponent("download.partial")
            let box = makeProgress(for: token)
            guard aft_download(session, file.id, partial.path, progressCallback, Unmanaged.passUnretained(box).toOpaque()) == 0 else {
                throw CoreError.message((box.isCancelled || token.isCancelled) ? L("Download cancelled.") : L(String(cString: aft_error(session))))
            }
            let size = (try FileManager.default.attributesOfItem(atPath: partial.path)[.size] as? NSNumber)?.uint64Value
            guard size == file.size else { throw CoreError.message(L("Downloaded size does not match. The final file was not saved.")) }
            // moveItem fails if another process created destination during transfer.
            try FileManager.default.moveItem(at: partial, to: destination)
        }
    }
}

struct FilesView: View {
    @StateObject private var model = MTPModel()
    @ViewState private var selection: UInt32?
    @ViewState private var filterText = ""
    @ViewState private var newFolder = ""
    @ViewState private var showFolder = false
    @ViewState private var deleting: RemoteFile?
    @ViewState private var confirmDelete = false
    @ViewState private var isDropTargeted = false

    private var filteredFiles: [RemoteFile] {
        let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return model.files }
        return model.files.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private var selected: RemoteFile? { model.files.first { $0.id == selection } }

    private var linkColor: Color {
        guard let dev = model.selectedDeviceInfo else { return .secondary }
        if dev.speed >= 4 { return BrandPalette.emerald }
        if dev.speed == 3 { return .blue }
        return BrandPalette.amber
    }

    private func pickAndUpload() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { model.upload(panel.urls) }
    }

    private func downloadItem(_ item: RemoteFile) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { model.download(item, to: url) }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard model.connected, !model.busy else { return false }
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for provider in fileProviders {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.lock(); urls.append(url); lock.unlock()
                } else if let url = item as? URL {
                    lock.lock(); urls.append(url); lock.unlock()
                }
            }
        }
        group.notify(queue: .main) {
            guard !urls.isEmpty, model.connected, !model.busy else { return }
            model.upload(urls)
        }
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                L("USB File Transfer"),
                subtitle: model.status,
                systemImage: "arrow.left.arrow.right",
                tint: BrandPalette.emerald
            ) {
                HStack(spacing: 10) {
                    StatusPill(
                        text: model.link,
                        color: linkColor,
                        systemImage: model.isSuperSpeed ? "bolt.fill" : nil
                    )
                    Toggle(L("Compatibility Mode (16 KiB)"), isOn: $model.compatibility)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                        .onChange(of: model.compatibility) { _ in if model.connected { model.connect() } }
                    Button {
                        selection = nil
                        filterText = ""
                        model.scan()
                    } label: {
                        Label(L("Refresh Devices"), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                }
                .disabled(model.busy)
            }

            SurfaceCard {
                HStack(spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(L("Phone"), systemImage: "iphone")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Picker(L("Phone"), selection: $model.selectedDevice) {
                                Text(L("Select Device")).tag("")
                                ForEach(model.devices) { Text("\($0.name) · \($0.id)").tag($0.id) }
                            }
                            .labelsHidden()
                            .frame(maxWidth: 280)
                            .onChange(of: model.selectedDevice) { _ in
                                selection = nil
                                filterText = ""
                                model.handleDeviceSelectionChange()
                            }
                            if model.connected {
                                Button(L("Disconnect")) {
                                    selection = nil
                                    filterText = ""
                                    model.disconnect()
                                }
                            } else {
                                Button(L("Connect")) { model.connect() }
                                    .disabled(model.selectedDevice.isEmpty)
                            }
                        }
                    }

                    Divider().frame(height: 44)

                    VStack(alignment: .leading, spacing: 6) {
                        Label(L("Storage"), systemImage: "internaldrive")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 14) {
                            Picker(L("Storage"), selection: $model.selectedStorage) {
                                Text(L("Select Storage")).tag(UInt32(0))
                                ForEach(model.storages) { Text($0.name).tag($0.id) }
                            }
                            .labelsHidden()
                            .frame(width: 210)
                            .onChange(of: model.selectedStorage) { _ in
                                selection = nil
                                filterText = ""
                                model.handleStorageSelectionChange()
                            }

                            if let storage = model.currentStorage {
                                StorageBarView(capacity: storage.capacity, free: storage.free)
                                    .frame(minWidth: 180, maxWidth: 280)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .disabled(model.busy)
            }

            // Main File Browser Surface
            VStack(spacing: 0) {
                // Navigation & Filter Bar
                HStack(spacing: 8) {
                    Button {
                        selection = nil
                        filterText = ""
                        model.up()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.callout.weight(.semibold))
                    }
                    .help(L("Parent Folder"))
                    .disabled(model.path.isEmpty)

                    BreadcrumbBar(segments: model.path, disabled: model.busy || !model.connected) { depth in
                        selection = nil
                        filterText = ""
                        model.navigate(toDepth: depth)
                    }

                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField(L("Filter files…"), text: $filterText)
                            .textFieldStyle(.plain)
                            .font(.callout)
                        if !filterText.isEmpty {
                            Button { filterText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .frame(width: 180)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color(nsColor: .textBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
                    )

                    Button {
                        if let selected { selection = nil; filterText = ""; model.enter(selected) }
                    } label: {
                        Label(L("Open Folder"), systemImage: "folder")
                    }
                    .disabled(selected?.folder != true)

                    Button {
                        model.refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help(L("Refresh"))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color(nsColor: .controlBackgroundColor))
                .disabled(model.busy || !model.connected)

                Divider()

                // File Table or Empty State
                ZStack {
                    if !model.connected {
                        EmptyStateCard(
                            systemImage: "cable.connector",
                            title: L("No Device Connected"),
                            subtitle: L("Connect and unlock your phone, then select USB file transfer (MTP)."),
                            tint: BrandPalette.emerald,
                            actionTitle: L("Refresh Devices"),
                            action: { selection = nil; model.scan() }
                        )
                    } else if model.files.isEmpty && !model.busy {
                        EmptyStateCard(
                            systemImage: "folder.badge.plus",
                            title: L("This folder is empty"),
                            subtitle: L("Drop files or folders here, or click Upload to transfer to your device."),
                            tint: .accentColor,
                            actionTitle: L("Upload Files / Folders…"),
                            action: pickAndUpload
                        )
                    } else {
                        Table(filteredFiles, selection: $selection) {
                            TableColumn(L("Name")) { file in
                                HStack(spacing: 9) {
                                    FileIconView(name: file.name, isFolder: file.folder)
                                    Text(file.name)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 0)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) {
                                    guard file.folder else { return }
                                    selection = nil
                                    filterText = ""
                                    model.enter(file)
                                }
                                .contextMenu {
                                    if file.folder {
                                        Button {
                                            selection = nil
                                            filterText = ""
                                            model.enter(file)
                                        } label: {
                                            Label(L("Open Folder"), systemImage: "folder")
                                        }
                                    }
                                    Button {
                                        downloadItem(file)
                                    } label: {
                                        Label(L("Download Selection…"), systemImage: "arrow.down.circle")
                                    }
                                    Divider()
                                    Button(role: .destructive) {
                                        deleting = file
                                        confirmDelete = true
                                    } label: {
                                        Label(L("Delete…"), systemImage: "trash")
                                    }
                                }
                            }
                            TableColumn(L("Size")) { file in
                                Text(file.folder ? "—" : ByteCountFormatter.string(fromByteCount: Int64(clamping: file.size), countStyle: .file))
                                    .foregroundStyle(file.folder ? .tertiary : .secondary)
                                    .monospacedDigit()
                            }
                            .width(min: 90, ideal: 130, max: 170)
                            TableColumn(L("Type")) { file in
                                Text(file.folder ? L("Folder") : L("File"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .width(min: 70, ideal: 90, max: 120)
                        }
                        .disabled(model.busy)
                    }

                    if isDropTargeted && model.connected && !model.busy {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                            .background(Color.accentColor.opacity(0.08))
                            .overlay(
                                VStack(spacing: 8) {
                                    Image(systemName: "arrow.up.doc.fill")
                                        .font(.system(size: 32, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                    Text(L("Drag & drop files here to upload"))
                                        .font(.headline)
                                        .foregroundStyle(Color.accentColor)
                                }
                            )
                            .padding(8)
                            .allowsHitTesting(false)
                    }
                }
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleDrop)

                Divider()

                // Bottom Action Bar
                HStack(spacing: 10) {
                    Button { pickAndUpload() } label: {
                        Label(L("Upload Files / Folders…"), systemImage: "arrow.up.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        if let selected { downloadItem(selected) }
                    } label: {
                        Label(L("Download Selection…"), systemImage: "arrow.down.circle")
                    }
                    .disabled(selected == nil)

                    Button {
                        newFolder = ""
                        showFolder = true
                    } label: {
                        Label(L("New Folder…"), systemImage: "folder.badge.plus")
                    }

                    Button(role: .destructive) {
                        deleting = selected
                        confirmDelete = true
                    } label: {
                        Label(L("Delete…"), systemImage: "trash")
                    }
                    .disabled(selected == nil)

                    Spacer()

                    if model.connected {
                        Text(L("%@ item(s)", String(filteredFiles.count)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color(nsColor: .controlBackgroundColor))
                .disabled(model.busy || !model.connected)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.04), radius: 4, y: 1)

            // Transfer Progress & Status Strip
            if model.busy || !model.throughput.isEmpty {
                SurfaceCard {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(model.status)
                                .font(.callout.weight(.medium))
                            Spacer()
                            if !model.throughput.isEmpty {
                                Text(model.throughput)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            if model.transferring {
                                Button(L("Cancel Transfer"), role: .destructive) { model.cancel() }
                                    .controlSize(.small)
                            }
                        }
                        if !model.throughput.isEmpty {
                            ProgressView(value: model.progress)
                                .tint(BrandPalette.emerald)
                        }
                    }
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(L("USB 3 requires a SuperSpeed-capable phone, cable and port. Link speed is not file transfer speed. MTP does not require USB debugging."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .alert(L("MTP Operation Incomplete"), isPresented: Binding(get: { !model.error.isEmpty }, set: { if !$0 { model.error = "" } })) {
            Button(L("OK")) { model.error = "" }
        } message: { Text(model.error) }
        .alert(L("New Folder"), isPresented: $showFolder) {
            TextField(L("Folder Name"), text: $newFolder)
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Create")) { model.mkdir(newFolder) }
        }
        .alert(L("Delete Item from Device?"), isPresented: $confirmDelete) {
            Button(L("Cancel"), role: .cancel) { deleting = nil }
            Button(L("Delete Permanently"), role: .destructive) { if let deleting { model.remove(deleting) }; deleting = nil; selection = nil }
        } message: { Text(L("%@\nThis may delete all contents of the folder. Items cannot be restored from Trash.", deleting?.name ?? "")) }
    }
}
