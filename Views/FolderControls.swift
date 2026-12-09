import SwiftUI
import AppKit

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

// MARK: - Metin dosyası (.txt) kaydı: tam metin penceresi

/// Plan'daki .txt görünümünün Buffer uyarlaması: tam metin okunur, aranır (Türkçe harfler sadeleştirilerek),
/// düzenlenir ve kaydedilir. Kaydedilmemiş değişiklik varken kapatılırsa sorulur.
struct TxtRecordSheet: View {
    let store: ClipboardStore
    let item: ClipboardItem
    let onClose: () -> Void

    @State private var saved = ""
    @State private var draft = ""
    @State private var editing = false
    @State private var query = ""
    @State private var matchIndex = 0
    @State private var matchCount = 0
    @State private var askDiscard = false
    @State private var saveFailed = false

    private var dirty: Bool { editing && draft != saved }

    private var titleText: String {
        let line = saved.split(whereSeparator: { $0.isNewline }).first.map(String.init) ?? "Metin"
        return line.count > 60 ? String(line.prefix(60)) + "…" : line
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: requestClose) {
                    Image(systemName: "chevron.backward")
                }
                .keyboardShortcut(.cancelAction)
                .help("Geri")

                Text(titleText)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)

                Spacer(minLength: 8)

                if !editing {
                    TextField("Metinde ara", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 170)
                        .onChange(of: query) { _ in matchIndex = 0 }
                        .onSubmit { step(1) }
                    if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text(matchCount == 0 ? "0" : "\(min(matchIndex, matchCount - 1) + 1)/\(matchCount)")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundColor(.secondary)
                        Button { step(-1) } label: { Image(systemName: "chevron.up") }
                            .disabled(matchCount == 0)
                        Button { step(1) } label: { Image(systemName: "chevron.down") }
                            .disabled(matchCount == 0)
                    }
                    Button("Düzenle") { startEdit() }
                        .keyboardShortcut("e")
                } else {
                    Button("Vazgeç") { discard() }
                    Button("Kaydet") { save() }
                        .keyboardShortcut("s")
                        .disabled(!dirty)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            TxtTextView(text: editing ? $draft : .constant(saved),
                        editable: editing,
                        query: query,
                        matchIndex: matchIndex,
                        matchCount: $matchCount)
        }
        .frame(minWidth: 560, minHeight: 420)
        .onAppear {
            let t = store.fullText(for: item) ?? ""
            saved = t
            draft = t
        }
        .confirmationDialog("Kaydedilmemiş değişiklikler var", isPresented: $askDiscard) {
            Button("Kaydet") { save(thenClose: true) }
            Button("Kaydetme", role: .destructive) { discard(); onClose() }
            Button("Devam et", role: .cancel) {}
        }
        .alert("Kaydedilemedi", isPresented: $saveFailed) {
            Button("Tamam", role: .cancel) {}
        }
    }

    private func step(_ d: Int) {
        guard matchCount > 0 else { return }
        matchIndex = (min(matchIndex, matchCount - 1) + d + matchCount) % matchCount
    }

    private func startEdit() {
        query = ""
        draft = saved
        editing = true
    }

    private func discard() {
        draft = saved
        editing = false
    }

    private func save(thenClose: Bool = false) {
        let t = draft
        if store.saveTxtRecord(item, text: t) {
            saved = t
            editing = false
            if thenClose { onClose() }
        } else {
            saveFailed = true
        }
    }

    private func requestClose() {
        if dirty { askDiscard = true }
        else if editing { editing = false }
        else { onClose() }
    }
}

/// Metin görünümü (NSTextView): okuma ya da düzenleme, eşleşmeleri vurgular ve geçerli eşleşmeye kaydırır.
struct TxtTextView: NSViewRepresentable {
    @Binding var text: String
    let editable: Bool
    let query: String
    let matchIndex: Int
    @Binding var matchCount: Int

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TxtTextView
        var ranges: [NSRange] = []
        var lastQuery = "\u{0}"
        var lastLength = -1
        var lastEditable = false
        var lastScrollKey = ""
        init(_ parent: TxtTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView, parent.editable else { return }
            parent.text = tv.string
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        if let tv = scroll.documentView as? NSTextView {
            tv.delegate = context.coordinator
            tv.font = NSFont.systemFont(ofSize: 13)
            tv.isRichText = false
            tv.allowsUndo = true
            tv.textContainerInset = NSSize(width: 8, height: 8)
            tv.string = text
            tv.isEditable = editable
            tv.isSelectable = true
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NSTextView else { return }
        let c = context.coordinator
        c.parent = self
        if tv.string != text { tv.string = text }
        if tv.isEditable != editable {
            tv.isEditable = editable
            if editable { tv.window?.makeFirstResponder(tv) }
        }
        guard let lm = tv.layoutManager else { return }
        let length = (tv.string as NSString).length
        let full = NSRange(location: 0, length: length)
        lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: full)

        if c.lastQuery != query || c.lastLength != length || c.lastEditable != editable {
            c.ranges = editable ? [] : Self.findAll(query, in: tv.string)
            c.lastQuery = query
            c.lastLength = length
            c.lastEditable = editable
            let n = c.ranges.count
            if matchCount != n { DispatchQueue.main.async { matchCount = n } }
        }
        let cur = c.ranges.isEmpty ? 0 : min(matchIndex, c.ranges.count - 1)
        for (i, r) in c.ranges.enumerated() {
            let color = i == cur ? NSColor.systemOrange : NSColor.systemYellow.withAlphaComponent(0.5)
            lm.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: r)
        }
        let key = "\(query)|\(cur)|\(c.ranges.count)"
        if !c.ranges.isEmpty, c.lastScrollKey != key {
            tv.scrollRangeToVisible(c.ranges[cur])
        }
        c.lastScrollKey = key
    }

    // MARK: Arama (Türkçe harfleri sadeleştirir; UTF-16 uzunluğunu korur, konumlar metinle aynı kalır)

    static func fold(_ t: String) -> String {
        var out = String.UnicodeScalarView()
        for u in t.unicodeScalars {
            switch u {
            case "ı", "İ", "I": out.append("i")
            case "ö", "Ö": out.append("o")
            case "ü", "Ü": out.append("u")
            case "ş", "Ş": out.append("s")
            case "ç", "Ç": out.append("c")
            case "ğ", "Ğ": out.append("g")
            default:
                if u.value < 0x80 {
                    out.append(u.value >= 65 && u.value <= 90 ? Unicode.Scalar(UInt8(u.value + 32)) : u)
                    continue
                }
                let l = String(u).lowercased().unicodeScalars
                if l.count == 1, let f = l.first, f.utf16.count == u.utf16.count { out.append(f) } else { out.append(u) }
            }
        }
        return String(out)
    }

    static func findAll(_ query: String, in text: String) -> [NSRange] {
        let needle = fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !needle.isEmpty else { return [] }
        let hay = fold(text) as NSString
        var out = [NSRange]()
        var from = 0
        while out.count < 5000 && from < hay.length {
            let r = hay.range(of: needle, options: [], range: NSRange(location: from, length: hay.length - from))
            if r.location == NSNotFound { break }
            out.append(r)
            from = r.location + max(r.length, 1)
        }
        return out
    }
}
