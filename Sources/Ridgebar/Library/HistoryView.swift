import SwiftUI
import UniformTypeIdentifiers

struct HistoryView: View {
    let store: HistoryStore
    let search: Bool
    let close: () -> Void
    @State private var query = ""
    @State private var filter = HistoryFilter.all
    @State private var sources = false
    @FocusState private var focused: Bool

    private var results: [HistoryItem] {
        store.items.filter { $0.matches(filter, query: query) }
    }

    private var issue: Bool {
        store.storageError || store.clipboardBlocked || store.screenshotsBlocked || store.recordingsBlocked
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if sources {
                HistorySources(store: store)
            } else {
                searchField
                filters
                let matches = results
                if matches.isEmpty {
                    empty
                } else {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        groups(matches, at: context.date)
                    }
                }
                footer
            }
        }
        .frame(width: 416, height: 538)
        .font(.system(size: 13))
        .foregroundStyle(text)
        .buttonStyle(.plain)
        .onAppear {
            sources = !search && store.items.isEmpty
            focused = search
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                if sources { sources = false } else { close() }
            } label: {
                Image(systemName: "chevron.left").font(.system(size: 14, weight: .semibold))
                    .frame(width: 30, height: 30).background(.white.opacity(0.08), in: Circle())
            }.accessibilityLabel(L("Back"))
            Text(sources ? L("Sources & privacy") : L("Recents")).font(.system(size: 17, weight: .semibold))
            Spacer()
            if sources {
                Button(L("Done")) { sources = false }.foregroundStyle(.tint)
            } else {
                Button { store.refresh() } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 26, height: 30)
                }.help(L("Refresh")).accessibilityLabel(L("Refresh"))
                Button { sources = true } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 26, height: 30)
                }.help(L("Sources & privacy")).accessibilityLabel(L("Sources & privacy"))
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 60)
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(soft)
            TextField(L("Search recents"), text: $query)
                .textFieldStyle(.plain).focused($focused)
                .onSubmit {
                    guard let first = results.first else { return }
                    if first.category == .recordings { store.reveal(first) } else { store.copy(first) }
                }
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(soft) }
                    .accessibilityLabel(L("Clear search"))
            }
        }
        .padding(.horizontal, 12).frame(height: 34)
        .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 18)
    }

    private var filters: some View {
        HStack(spacing: 2) {
            ForEach(HistoryFilter.allCases, id: \.self) { value in
                Button { filter = value } label: {
                    Text(value.label).lineLimit(1).minimumScaleFactor(0.85)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(filter == value ? text : soft)
                        .frame(maxWidth: .infinity).frame(height: 25)
                        .background(.white.opacity(filter == value ? 0.16 : 0), in: Capsule())
                        .contentShape(Capsule())
                }
                .accessibilityAddTraits(filter == value ? .isSelected : [])
            }
        }
        .padding(3).background(.white.opacity(0.055), in: Capsule())
        .padding(.horizontal, 18).padding(.vertical, 11)
    }

    private func groups(_ results: [HistoryItem], at now: Date) -> some View {
        let grouped = Dictionary(grouping: results, by: { $0.group(at: now) })
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(HistoryItem.Group.allCases, id: \.self) { group in
                    if let items = grouped[group] {
                        Text(group.label).font(.system(size: 12, weight: .semibold)).foregroundStyle(soft)
                            .frame(height: 30).padding(.horizontal, 20)
                        ForEach(items) { item in
                            HistoryRow(store: store, item: item, now: now)
                        }
                    }
                }
            }
            .padding(.bottom, 10)
        }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: query.isEmpty ? "clock" : "magnifyingglass")
                .font(.system(size: 25)).foregroundStyle(soft)
            Text(query.isEmpty ? L("No recent items") : L("No matches")).fontWeight(.semibold)
            if query.isEmpty {
                Button(L("Manage sources")) { sources = true }.foregroundStyle(.tint)
            } else {
                Button(L("Reset search and filters")) { query = ""; filter = .all }.foregroundStyle(.tint)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var footer: some View {
        Button { sources = true } label: {
            HStack(spacing: 7) {
                Image(systemName: issue ? "exclamationmark.triangle" : "lock")
                if issue {
                    Text(L("Check access and storage"))
                } else {
                    Text(store.clipboardEnabled ? L("Clipboard on") : L("Clipboard off"))
                    Text("·")
                    Text(store.screenshotsEnabled ? L("Screenshots on") : L("Screenshots off"))
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
            }
            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(issue ? .orange : soft)
            .padding(.horizontal, 20).frame(height: 48)
            .contentShape(Rectangle())
            .overlay(alignment: .top) { Color.white.opacity(0.1).frame(height: 0.5).padding(.horizontal, 18) }
        }
    }
}

private struct HistorySources: View {
    let store: HistoryStore
    @State private var chooseFolder = false
    @State private var confirmClear = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                clipboard
                Divider()
                screenshots
                Divider()
                recordings
                if store.storageError {
                    Text(L("Couldn’t update clipboard history on disk. Check free space and folder permissions."))
                        .foregroundStyle(.orange)
                }
                if store.clipboardBlocked || store.screenshotsBlocked || store.recordingsBlocked || store.storageError {
                    HStack(spacing: 20) {
                        Button(L("System Settings")) {
                            guard !store.demo, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") else { return }
                            NSWorkspace.shared.open(url)
                        }
                        Button(L("Retry")) { store.refresh() }
                    }.foregroundStyle(.tint)
                }
            }
            .font(.system(size: 12)).lineLimit(nil)
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
        .fileImporter(isPresented: $chooseFolder, allowedContentTypes: [.folder]) { result in
            if let folder = try? result.get() { store.setScreenshots(true, folder: folder) }
        }
    }

    private var clipboard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(L("Clipboard history"), isOn: Binding(get: { store.clipboardEnabled }, set: { store.setClipboard($0) }))
                .toggleStyle(.switch).font(.system(size: 14, weight: .semibold))
            Text(L("Save up to 100 copies on this Mac for 7 days. Passwords without a privacy marker can be saved. Switch off to pause."))
                .foregroundStyle(soft).fixedSize(horizontal: false, vertical: true)
            if store.clipboardBlocked {
                Text(L("In System Settings, allow Ridgebar to paste from other apps."))
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if confirmClear {
                HStack {
                    Text(L("Delete saved copies?")).fontWeight(.medium)
                    Spacer()
                    Button(L("Cancel")) { confirmClear = false }
                    Button(L("Delete")) { store.clearClipboard(); confirmClear = false }.foregroundStyle(.red)
                }
            } else {
                Button(L("Clear clipboard history…")) { confirmClear = true }
                    .foregroundStyle(.tint)
                    .disabled(!store.storageError && !store.items.contains(where: { $0.category == .clipboard }))
            }
        }
    }

    private var screenshots: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(L("Screenshots"), isOn: Binding(get: { store.screenshotsEnabled }, set: { store.setScreenshots($0) }))
                .toggleStyle(.switch).font(.system(size: 14, weight: .semibold))
            HStack {
                Text(store.screenshotFolder?.path(percentEncoded: false) ?? L("Demo folder"))
                    .foregroundStyle(soft).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button(L("Choose folder…")) { chooseFolder = true }.foregroundStyle(.tint).disabled(store.demo)
            }
            if store.screenshotsBlocked {
                Text(L("Choose a readable folder or allow access in Files & Folders."))
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L("Shows the latest 60 screenshots in this folder. Originals stay in place."))
                    .foregroundStyle(soft).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var recordings: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(L("Recordings")).font(.system(size: 14, weight: .semibold))
            Text(store.recordingsBlocked ? L("Check access to the recording folders.") : L("Up to 60 files each from ~/Movies/Ridgebar and ~/Music/Ridgebar."))
                .foregroundStyle(store.recordingsBlocked ? .orange : soft).fixedSize(horizontal: false, vertical: true)
        }
    }
}
