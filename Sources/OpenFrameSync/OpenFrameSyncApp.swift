import Accessibility
import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let url = Bundle.main.url(forResource: "CableLoop", withExtension: "png"),
              let icon = NSImage(contentsOf: url) else { return }
        NSApp.applicationIconImage = icon
    }
}

@main
struct OpenFrameSyncApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("OpenFrameSync", id: "transfer") {
            TransferView()
                .frame(minWidth: 480, maxWidth: 700, minHeight: 450)
        }
        .defaultSize(width: 560, height: 560)
    }
}

struct TransferView: View {
    @StateObject private var model = TransferModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("OpenFrameSync", systemImage: "photo.artframe")
                .font(.largeTitle.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            HStack {
                Text("On your Pexar, turn on Settings → Manage photos → Transfer from computer.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Browse Frame…") { model.showsFrameBrowser = true }
                    .disabled(model.isBusy || model.location == nil)
            }

            photoDropArea

            if !model.queue.isEmpty {
                queueList
            }

            if let message = model.selectionMessage {
                Text(message)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .top, spacing: 10) {
                if model.isWorking {
                    ProgressView().controlSize(.small)
                        .accessibilityHidden(true)
                }
                Text(model.status)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("Check Connection") {
                    Task { await model.checkConnection() }
                }
                .disabled(model.isBusy)

                Button("Send Test Photo") {
                    Task { await model.sendTestPhoto() }
                }
                .disabled(model.isBusy || model.location == nil)

                Spacer()

                if model.isSendingQueue {
                    Button(model.stopRequested ? "Stopping…" : "Stop After Current") {
                        model.stopAfterCurrent()
                    }
                    .disabled(model.stopRequested)
                } else {
                    Button("Send Queue") {
                        Task { await model.sendQueue() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isBusy || model.location == nil || model.pendingCount == 0)
                }
            }
        }
        .padding(28)
        .fileImporter(isPresented: $model.showsPicker, allowedContentTypes: [.jpeg],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                Task { await model.addPhotos(from: urls) }
            case .failure:
                model.reportSelectionFailure()
            }
        }
        .sheet(isPresented: $model.showsFrameBrowser) {
            if let location = model.location {
                FrameBrowser(location: location)
            }
        }
        .task { await model.checkConnection() }
        .onChange(of: model.status) { _, status in
            AccessibilityNotification.Announcement(status).post()
        }
        .onChange(of: model.selectionMessage) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
    }

    private var photoDropArea: some View {
        HStack(spacing: 16) {
            Image(systemName: "photo.badge.plus")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
                .frame(width: 56, height: 48)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 7) {
                Text("Drop JPEGs here to add them to the queue")
                    .font(.headline)

                Text("Up to 32 MiB per JPEG")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button("Choose Photos…") {
                    model.showsPicker = true
                }
                .disabled(model.isWorking)
            }

            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(model.isDropTarget ? Color.accentColor : .secondary.opacity(0.45),
                              style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .allowsHitTesting(false)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !model.isWorking else { return false }
            Task { await model.addPhotos(from: urls) }
            return true
        } isTargeted: { model.isDropTarget = $0 && !model.isWorking }
    }
    private var queueList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Transfer Queue · \(model.pendingCount) ready")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.queue) { entry in
                        HStack(spacing: 12) {
                            Image(decorative: entry.photo.thumbnail, scale: 1)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 54, height: 40)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.photo.url.lastPathComponent)
                                    .lineLimit(1)
                                Text(entry.state.label)
                                    .foregroundStyle(.secondary)
                                    .font(.caption)
                                    .lineLimit(2)
                            }

                            Spacer()

                            Button {
                                model.removePhoto(entry.id)
                            } label: {
                                Image(systemName: "xmark.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove from queue")
                            .accessibilityLabel("Remove \(entry.photo.url.lastPathComponent) from queue")
                            .disabled(model.isBusy)
                        }
                        .padding(.vertical, 7)
                        .padding(.horizontal, 9)
                        Divider()
                    }
                }
            }
            .frame(minHeight: 82, idealHeight: 170, maxHeight: 250)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}
