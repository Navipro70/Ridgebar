import SwiftUI

struct RecentRows: View {
    let store: HistoryStore

    var body: some View {
        VStack(spacing: 0) {
            if store.items.isEmpty {
                empty
            } else {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    VStack(spacing: 0) {
                        ForEach(store.items.prefix(3)) { item in
                            HistoryRow(store: store, item: item, now: context.date)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: 138, alignment: .top)
    }

    private var empty: some View {
        Button { store.openHistory?() } label: {
            HStack(spacing: 12) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 40, height: 40)
                    .background(.white.opacity(0.06), in: Circle())
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("No recent items")).font(.system(size: 13, weight: .semibold))
                    Text(store.clipboardEnabled || store.screenshotsEnabled
                         ? L("Check which sources are active.")
                         : L("Choose a screenshot folder or turn on clipboard history."))
                        .lineLimit(3).font(.system(size: 12)).foregroundStyle(soft)
                    Text(L("Manage sources")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.tint)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(soft)
            }
            .padding(12)
            .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 13))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .frame(maxHeight: .infinity)
    }
}

struct HistoryRow: View {
    let store: HistoryStore
    let item: HistoryItem
    let now: Date
    @State private var hovered = false
    @State private var preview: HistoryPreview?
    @State private var appIcon: NSImage?

    private var movie: Bool { item.category == .recordings }
    private var feedback: Bool? { store.feedback?.id == item.id ? store.feedback?.success : nil }
    private var shortcut: String { movie ? L("Show in Finder") : L("Copy") }
    private var detail: String {
        if feedback == false { return L("Couldn’t access item") }
        if store.demo {
            if movie { return "MP4 · 0:42" }
            if item.category == .screenshots { return "1440 × 900" }
        }
        if item.category != .clipboard, let preview { return preview.detail }
        return item.subtitle
    }

    var body: some View {
        Button {
            if movie { store.reveal(item) } else { store.copy(item) }
        } label: {
            row
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(Text(verbatim: "\(shortcut) · \(item.files.first?.lastPathComponent ?? item.title)"))
        .accessibilityLabel(Text(verbatim: "\(shortcut) · \(item.title)"))
        .accessibilityValue(Text(verbatim: detail))
        .contextMenu { actions }
        .task(id: item.revision) { await loadPreview() }
    }

    private var row: some View {
        HStack(spacing: 11) {
            thumbnail
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 11.5)).foregroundStyle(feedback == false ? .orange : soft)
            }
            Spacer(minLength: 0)
            Text(item.relativeTime(to: now)).font(.system(size: 11.5)).foregroundStyle(soft)
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 21, height: 30)
                .foregroundStyle(feedback == true ? .mint : text.opacity(0.88))
        }
        .lineLimit(1)
        .padding(.horizontal, 20)
        .frame(height: 46)
        .contentShape(Rectangle())
        .background {
            RoundedRectangle(cornerRadius: 10).fill(.white.opacity(hovered ? 0.065 : 0)).padding(.horizontal, 8)
        }
    }

    @ViewBuilder private var actions: some View {
        Button(L("Copy"), systemImage: "doc.on.doc") { store.copy(item) }
        if !item.files.isEmpty {
            Button(L("Show in Finder"), systemImage: "folder") { store.reveal(item) }
        }
        if movie {
            Button(L("Open recording"), systemImage: "play") { store.openRecording(item) }
        }
        if case .clip(let clip) = item.content {
            Divider()
            Button(L("Remove from history"), systemImage: "trash", role: .destructive) { store.delete(clip) }
        }
    }

    private func loadPreview() async {
        guard !store.demo, !Task.isCancelled else { return }
        preview = nil
        if case .clip(let clip) = item.content {
            if let identifier = clip.bundleID,
               let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) {
                appIcon = NSWorkspace.shared.icon(forFile: app.path)
            }
            guard case .image = clip.payload else { return }
        }
        let result = await store.preview(for: item)
        if !Task.isCancelled { preview = result }
    }

    private var symbol: String {
        if let feedback { return feedback ? "checkmark" : "exclamationmark.triangle" }
        return movie ? "folder" : "doc.on.doc"
    }

    @ViewBuilder private var thumbnail: some View {
        let example = store.demo ? HistoryPreview.example(item) : nil
        if item.category == .clipboard && preview?.image == nil {
            Group {
                if let icon = example ?? appIcon {
                    Image(nsImage: icon).resizable().frame(width: 32, height: 32)
                } else {
                    Image(systemName: item.files.isEmpty ? "doc.on.clipboard" : "doc")
                        .font(.system(size: 18)).foregroundStyle(soft)
                }
            }
            .frame(width: 48)
        } else {
            ZStack {
                if let example {
                    Image(nsImage: example).resizable().scaledToFill()
                } else if let image = preview?.image {
                    Image(decorative: image, scale: 2).resizable().scaledToFill()
                } else {
                    Color.white.opacity(0.055)
                    if !movie { Image(systemName: "photo").foregroundStyle(soft) }
                }
            }
            .frame(width: 48, height: 31)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.14), lineWidth: 0.6))
            .overlay {
                if item.isAudio {
                    Image(systemName: "waveform").foregroundStyle(ink(0xFFCA91))
                } else if movie {
                    Image(systemName: "play.fill").font(.system(size: 9, weight: .medium))
                        .frame(width: 19, height: 19).background(.black.opacity(0.5), in: Circle())
                }
            }
        }
    }
}
