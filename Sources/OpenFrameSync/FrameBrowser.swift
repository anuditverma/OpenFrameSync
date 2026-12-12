import AppKit
import SwiftUI

struct FrameFileListing: Decodable, Sendable {
    struct Entry: Decodable, Identifiable, Sendable {
        let id: UInt32
        let name: String
        let isFolder: Bool
        let bytes: Int64?
        let fingerprint: String
        let isProtected: Bool
    }

    let entries: [Entry]
    let totalCount: Int
    let connectionID: String?
    let canDelete: Bool

    static func parse(_ output: String) throws -> Self {
        guard let line = output.split(separator: "\n").first(where: { $0.hasPrefix("FILES ") }),
              let listing = try? JSONDecoder().decode(Self.self, from: Data(line.dropFirst(6).utf8)),
              listing.totalCount >= listing.entries.count,
              Set(listing.entries.map(\.id)).count == listing.entries.count
        else { throw NativePexarError.listingUnavailable }
        return listing
    }
}

protocol FrameFileAccess: Sendable {
    func listFrameFiles(location: String) async throws -> FrameFileListing
    func copyFrameFile(location: String, connectionID: String, entry: FrameFileListing.Entry,
                       to folder: URL) async throws -> URL
    func deleteFrameFile(location: String, connectionID: String, entry: FrameFileListing.Entry) async throws
}

extension NativePexar: FrameFileAccess {}

@MainActor
final class FrameBrowserModel: ObservableObject {
    private let backend: any FrameFileAccess
    @Published private(set) var listing: FrameFileListing?
    @Published private(set) var status: String?
    @Published private(set) var activity: String?
    @Published var selectedIDs: Set<UInt32> = []
    @Published var isConfirmingDeletion = false

    init(backend: any FrameFileAccess = NativePexar()) {
        self.backend = backend
    }

    var selected: [FrameFileListing.Entry] {
        listing?.entries.filter { selectedIDs.contains($0.id) } ?? []
    }

    var isBusy: Bool { activity != nil }
    var canCopy: Bool {
        !isBusy && listing?.connectionID != nil && !selected.isEmpty && selected.allSatisfy { !$0.isFolder }
    }
    var canDelete: Bool {
        canCopy && listing?.canDelete == true && selected.allSatisfy { !$0.isProtected }
    }

    func selectAllFiles() {
        guard !isBusy, let listing else { return }
        selectedIDs = Set(listing.entries.filter { !$0.isFolder }.map(\.id))
    }

    func refresh(location: String) async {
        guard !isBusy else { return }
        activity = "Reading frame files…"
        status = nil
        defer { activity = nil }
        await readList(location: location)
    }

    func copy(location: String, entries: [FrameFileListing.Entry], to folder: URL) async {
        guard canCopy, matchesSelection(entries), let connectionID = listing?.connectionID else { return }
        status = nil
        defer { activity = nil }

        var saved: [URL] = []
        for entry in entries {
            activity = "Copying \(saved.count + 1) of \(entries.count) to Mac…"
            do {
                let copy = try await backend.copyFrameFile(location: location, connectionID: connectionID,
                                                           entry: entry, to: folder)
                saved.append(copy)
            } catch {
                let reason = error is LocalCommandError ? "Copying took too long." : error.localizedDescription
                status = "Copied \(saved.count) of \(entries.count) files. Stopped at \(entry.name). \(reason)"
                return
            }
        }
        status = saved.count == 1 ? "Saved \(saved[0].lastPathComponent)." : "Copied \(saved.count) files to Mac."
    }

    func delete(location: String, entries: [FrameFileListing.Entry]) async {
        guard canDelete, matchesSelection(entries), let connectionID = listing?.connectionID else { return }
        status = nil
        defer { activity = nil }

        var deleted = 0
        for entry in entries {
            activity = "Deleting \(deleted + 1) of \(entries.count) from frame…"
            do {
                try await backend.deleteFrameFile(location: location, connectionID: connectionID, entry: entry)
                deleted += 1
            } catch {
                status = "Deleted \(deleted) of \(entries.count) files. Stopped at \(entry.name). \(error.localizedDescription)"
                break
            }
        }
        if deleted == entries.count {
            status = deleted == 1 ? "Deleted \(entries[0].name) from DCIM." : "Deleted \(deleted) files from DCIM."
        }
        activity = "Refreshing frame files…"
        await readList(location: location)
    }

    private func matchesSelection(_ entries: [FrameFileListing.Entry]) -> Bool {
        entries.count == selectedIDs.count && Set(entries.map(\.id)) == selectedIDs
    }

    private func readList(location: String) async {
        listing = nil
        selectedIDs = []
        do {
            listing = try await backend.listFrameFiles(location: location)
            if listing?.connectionID == nil, status == nil {
                status = "Refresh or reconnect the frame to enable copy and delete."
            }
        } catch LocalCommandError.timedOut {
            if status == nil { status = "Reading the frame took too long. Try Refresh." }
        } catch {
            if status == nil { status = error.localizedDescription }
        }
    }
}

struct FrameBrowser: View {
    let location: String
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = FrameBrowserModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("On the Frame")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            HStack {
                Text("DCIM · Files visible over USB")
                    .foregroundStyle(.secondary)
                Spacer()
                if !model.selectedIDs.isEmpty {
                    Text("\(model.selectedIDs.count) selected")
                        .foregroundStyle(.secondary)
                }
                Button("Select All Files") { model.selectAllFiles() }
                    .disabled(model.isBusy || model.listing?.entries.contains { !$0.isFolder } != true)
            }

            if let listing = model.listing {
                if listing.entries.isEmpty {
                    ContentUnavailableView("DCIM is empty", systemImage: "folder")
                        .frame(maxHeight: .infinity)
                } else {
                    fileList(listing)
                    if listing.entries.count < listing.totalCount {
                        Text("Showing \(listing.entries.count) of \(listing.totalCount) items.")
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Spacer(minLength: 0)
            }

            if let activity = model.activity {
                ProgressView(activity)
            } else if let status = model.status {
                Text(status)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("Refresh") { Task { await model.refresh(location: location) } }
                    .disabled(model.isBusy)
                Button("Copy to Mac…") { chooseDestination() }
                    .disabled(!model.canCopy)
                Button("Delete from Frame…", role: .destructive) { model.isConfirmingDeletion = true }
                    .disabled(!model.canDelete)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.isBusy)
            }
        }
        .padding(24)
        .frame(width: 590, height: 450)
        .interactiveDismissDisabled(model.isBusy)
        .task { await model.refresh(location: location) }
        .alert(model.selected.count == 1 ? "Delete 1 file from frame?" : "Delete \(model.selected.count) files from frame?",
               isPresented: $model.isConfirmingDeletion, presenting: model.selected) { entries in
            Button(entries.count == 1 ? "Delete File" : "Delete \(entries.count) Files", role: .destructive) {
                Task { await model.delete(location: location, entries: entries) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { entries in
            let names = entries.prefix(5).map(\.name).joined(separator: "\n")
            let remaining = entries.count > 5 ? "\n… and \(entries.count - 5) more" : ""
            Text("These files will be permanently deleted from the frame’s USB folder.\n\n\(names)\(remaining)")
        }
    }

    private func fileList(_ listing: FrameFileListing) -> some View {
        List(selection: $model.selectedIDs) {
            ForEach(listing.entries) { entry in
                HStack {
                    Label(entry.name, systemImage: entry.isFolder ? "folder" : "doc")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(entry.name)
                    Spacer()
                    if let bytes = entry.bytes {
                        Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                .tag(entry.id)
            }
        }
        .disabled(model.isBusy)
    }

    private func chooseDestination() {
        let entries = model.selected
        guard model.canCopy else { return }
        let panel = NSOpenPanel()
        panel.title = "Copy to Mac"
        panel.prompt = "Copy Here"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let folder = panel.url {
            Task { await model.copy(location: location, entries: entries, to: folder) }
        }
    }
}
