import SwiftUI

/// Alt çubukta Paste düğmesinin soluna eklenen klasör simgeleri:
/// geri (bir önceki klasör), yenile, yeni klasör, taşı.
struct FolderIconBar: View {
    @ObservedObject var store: ClipboardStore
    /// Taşınacak öğeler (seçili öğeler).
    let selectedItemIDs: () -> [UUID]

    @State private var showNewFolder = false
    @State private var newFolderName = ""

    var body: some View {
        HStack(spacing: 4) {
            iconButton("chevron.backward", help: "Geri — bir önceki klasör", enabled: store.currentFolderID != nil) {
                store.goUp()
            }
            iconButton("arrow.clockwise", help: "Yenile") {
                store.refresh()
            }
            iconButton("folder.badge.plus", help: "Yeni klasör") {
                newFolderName = ""
                showNewFolder = true
            }
            .popover(isPresented: $showNewFolder, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(store.currentFolder.map { "\"\($0.name)\" içinde yeni klasör" } ?? "Yeni klasör")
                        .font(.system(size: 12, weight: .medium))
                    TextField("Klasör adı", text: $newFolderName, onCommit: createFolder)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)
                    HStack {
                        Spacer()
                        Button("İptal") { showNewFolder = false }
                        Button("Oluştur", action: createFolder)
                            .keyboardShortcut(.defaultAction)
                            .disabled(newFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(12)
            }

            moveMenu
        }
    }

    private func createFolder() {
        if store.createFolder(named: newFolderName, in: store.currentFolderID) != nil {
            showNewFolder = false
        }
    }

    /// Seçili öğeleri bir klasöre taşır.
    private var moveMenu: some View {
        Menu {
            if store.currentFolderID != nil {
                Button("Ana klasör") { store.move(itemIDs: selectedItemIDs(), to: nil) }
                Divider()
            }
            let all = store.folders.sorted {
                store.path(of: $0.id).localizedCaseInsensitiveCompare(store.path(of: $1.id)) == .orderedAscending
            }
            if all.isEmpty {
                Text("Henüz klasör yok")
            }
            ForEach(all) { folder in
                Button(store.path(of: folder.id)) { store.move(itemIDs: selectedItemIDs(), to: folder.id) }
                    .disabled(folder.id == store.currentFolderID)
            }
        } label: {
            glyph("folder")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Taşı — seçili öğeleri bir klasöre taşı")
    }

    private func iconButton(_ name: String, help: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) { glyph(name) }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.35)
            .help(help)
    }

    private func glyph(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(.secondary)
            .frame(width: 26, height: 26)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(NSColor.controlBackgroundColor))
                    .shadow(color: Color.black.opacity(0.04), radius: 1, x: 0, y: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
    }
}

/// Listenin üstünde: açık klasörün yolu ve alt klasörler.
struct FolderStrip: View {
    @ObservedObject var store: ClipboardStore

    var body: some View {
        let subs = store.subfolders(of: store.currentFolderID)
        if store.currentFolderID != nil || !subs.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                if store.currentFolderID != nil {
                    HStack(spacing: 6) {
                        Button(action: { store.open(folder: nil) }) {
                            Image(systemName: "house").font(.system(size: 11))
                        }
                        .buttonStyle(.plain)
                        .help("Ana klasör")
                        Text(store.path(of: store.currentFolderID))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                        Spacer()
                    }
                }
                ForEach(subs) { folder in
                    Button(action: { store.open(folder: folder.id) }) {
                        HStack(spacing: 8) {
                            Image(systemName: "folder.fill")
                                .foregroundColor(.accentColor.opacity(0.8))
                            Text(folder.name).lineLimit(1)
                            Spacer()
                        }
                        .font(.system(size: 13))
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
        }
    }
}
