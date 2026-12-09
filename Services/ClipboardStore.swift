import Foundation
import AppKit
import Combine

/// Manages persistent storage of clipboard history
class ClipboardStore: ObservableObject {
    @Published var items: [ClipboardItem] = []

    // Klasörler: kaydı olmayan öğe ana klasördedir (`itemFolders` içinde yoktur).
    @Published var folders: [ClipFolder] = []
    @Published var itemFolders: [UUID: UUID] = [:]
    /// Açık klasör; nil = ana klasör.
    @Published var currentFolderID: UUID? = nil
    /// Link kayıtlarının sayfa başlıkları (adres → başlık). Plan'daki gibi başlık sayfadan alınır.
    @Published var linkTitles: [String: String] = LinkTitleStore.load()
    fileprivate var titleRequests: Set<String> = []
    
    private func runOnMain(_ action: @escaping () -> Void) {
        if Thread.isMainThread {
            action()
        } else {
            DispatchQueue.main.async(execute: action)
        }
    }
    
    private var maxItems: Int? { SettingsManager.shared.historyLimit.maxCount }
    private let fileManager = FileManager.default
    private let saveQueue = DispatchQueue(label: "com.buffer.save", qos: .utility)
    private var ocrInProgress: Set<UUID> = []
    
    private var storageDirectory: URL { StorageLocation.currentDirectory }
    
    private var historyFileURL: URL {
        storageDirectory.appendingPathComponent("history.json")
    }

    private var databaseFileURL: URL {
        storageDirectory.appendingPathComponent("buffer.sqlite")
    }
    
    private var imagesDirectory: URL {
        storageDirectory.appendingPathComponent("images", isDirectory: true)
    }
    
    private var textsDirectory: URL {
        storageDirectory.appendingPathComponent("texts", isDirectory: true)
    }
    
    init() {
        StorageLocation.applyPendingMove()
        ensureDirectoriesExist()
        DatabaseManager.shared.initialize(databaseURL: databaseFileURL)
        DatabaseManager.shared.migrateFromJSONIfNeeded(jsonURL: historyFileURL)
        loadHistory()
        loadFolders()
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLimitChanged),
            name: .bufferHistoryLimitChanged,
            object: nil
        )
    }
    
    @objc private func handleLimitChanged() {
        guard let maxItems = maxItems, items.count > maxItems else { return }
        var trimmed = items
        var removedItems: [ClipboardItem] = []
        while trimmed.count > maxItems {
            if let idx = trimmed.lastIndex(where: { !$0.isPinned && !$0.isBookmarked && $0.tags.isEmpty && itemFolders[$0.id] == nil }) {
                let removed = trimmed.remove(at: idx)
                deleteAssociatedFiles(for: removed)
                removedItems.append(removed)
            } else {
                break
            }
        }
        items = trimmed
        if !removedItems.isEmpty {
            DatabaseManager.shared.deleteMultiple(ids: removedItems.map(\.id))
        }
    }
    
    // MARK: - Public API
    
    func add(_ item: ClipboardItem) {
        // Must be called on main thread for SwiftUI updates
        if Thread.isMainThread {
            addInCurrentFolder(item)
        } else {
            DispatchQueue.main.sync {
                addInCurrentFolder(item)
            }
        }
    }

    /// Kopyalanan öğe de arama satırından eklenen gibi açık klasöre konur.
    private func addInCurrentFolder(_ item: ClipboardItem) {
        var targetID = item.id
        if SettingsManager.shared.deduplicateHistory,
           let dup = Self.duplicateInlineTextIndex(for: item, in: items) {
            targetID = items[dup].id
        }
        performAdd(item)
        if let folder = currentFolderID, itemFolders[targetID] == nil {
            move(itemIDs: [targetID], to: folder)
        }
    }
    
    static func duplicateInlineTextIndex(for item: ClipboardItem, in items: [ClipboardItem]) -> Int? {
        guard item.type == .text,
              !item.isFileBacked,
              item.imageFilenames.isEmpty,          // a combined item is never a duplicate of plain text
              let text = item.textContent else { return nil }

        return items.firstIndex {
            $0.type == .text && !$0.isFileBacked && $0.imageFilenames.isEmpty && $0.textContent == text
        }
    }

    private func performAdd(_ item: ClipboardItem) {
        print("[Buffer] Store: Adding item, current count: \(items.count)")

        // Promote an existing identical inline text item instead of storing a duplicate.
        if SettingsManager.shared.deduplicateHistory,
           let duplicateIndex = Self.duplicateInlineTextIndex(for: item, in: items) {
            deleteAssociatedFiles(for: item)   // no-op for anything the predicate can match today
            moveToTop(items[duplicateIndex])
            return
        }
        
        // Insert at beginning (newest first)
        items.insert(item, at: 0)
        DatabaseManager.shared.insert(item)
        
        // Evict oldest unprotected item if over limit
        if let maxItems = maxItems, items.count > maxItems {
            // Klasördeki öğeler hiçbir koşulda silinmez; korumasız öğe yoksa sınır aşılabilir.
            if let indexToRemove = items.lastIndex(where: { !$0.isPinned && !$0.isBookmarked && $0.tags.isEmpty && itemFolders[$0.id] == nil })
                ?? items.lastIndex(where: { itemFolders[$0.id] == nil }) {
                let removed = items.remove(at: indexToRemove)
                deleteAssociatedFiles(for: removed)
                ThumbnailCache.shared.removeImage(for: removed.id)
                DatabaseManager.shared.delete(id: removed.id)
            }
        }
        
        print("[Buffer] Store: New count: \(items.count)")

        if item.type == .text, !item.isTruncated {
            NotificationCenter.default.post(name: .bufferTextItemAdded, object: nil,
                                            userInfo: ["id": item.id, "sourceApp": item.sourceApp ?? ""])
        }

        triggerAutoOCRIfNeeded(for: item)
    }

    /// Automatically run OCR on a freshly added item's image(s), if auto-OCR is enabled and the
    /// item hasn't been OCR'd yet. Covers pure image items (both capture paths) AND combined
    /// text+image items, which carry their pictures in `imageFilenames`. For a combined item the
    /// OCR text is stored separately in `ocrText` for search/retrieval - it is never merged into
    /// the item's own text and never affects what gets pasted.
    private func triggerAutoOCRIfNeeded(for item: ClipboardItem) {
        guard SettingsManager.shared.autoOCR,
              item.ocrText == nil,
              !ocrInProgress.contains(item.id) else { return }

        // Collect every image this item owns (pure image's single file, or a combined item's
        // attachment list). Nothing to OCR if there are no images.
        let filenames = item.allImageFilenames
        guard !filenames.isEmpty else { return }

        ocrInProgress.insert(item.id)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let images = filenames.compactMap { self.attachedImage(filename: $0) }
            guard !images.isEmpty else {
                self.runOnMain { self.ocrInProgress.remove(item.id) }
                return
            }

            Task {
                // OCR each image; join non-empty results with blank lines so multiple pictures
                // remain individually searchable.
                var pieces: [String] = []
                for image in images {
                    if let recognized = await OCRService.shared.recognizeText(from: image),
                       !recognized.isEmpty {
                        pieces.append(recognized)
                    }
                }
                // Empty string is the auto-OCR no-text sentinel, deliberately distinct from
                // the manual button's human-facing "No text found in this image." string,
                // because that string is itself text that could spuriously match a search.
                let text = pieces.joined(separator: "\n\n")
                self.runOnMain {
                    self.setOCRText(text, for: item)
                    self.ocrInProgress.remove(item.id)
                }
            }
        }
    }
    
    /// Bir klasöre taşınmış (ya da klasör açıkken eklenmiş) öğe asla silinmez.
    func isLockedInFolder(_ id: UUID) -> Bool { itemFolders[id] != nil }

    func delete(_ item: ClipboardItem) {
        runOnMain { [weak self] in
            guard let self = self else { return }
            guard !self.isLockedInFolder(item.id) else { return }
            self.items.removeAll { $0.id == item.id }
            self.deleteAssociatedFiles(for: item)
            ThumbnailCache.shared.removeImage(for: item.id)
            DatabaseManager.shared.delete(id: item.id)
        }
    }
    
    /// Delete multiple items in a single batch operation
    func delete(_ allRequested: [ClipboardItem]) {
        runOnMain { [weak self] in
            guard let self = self else { return }
            let itemsToDelete = allRequested.filter { !self.isLockedInFolder($0.id) }
            guard !itemsToDelete.isEmpty else { return }
            let ids = Set(itemsToDelete.map { $0.id })
            self.items.removeAll { ids.contains($0.id) }
            for item in itemsToDelete {
                self.deleteAssociatedFiles(for: item)
                ThumbnailCache.shared.removeImage(for: item.id)
            }
            DatabaseManager.shared.deleteMultiple(ids: itemsToDelete.map(\.id))
        }
    }
    
    /// Toggle pin state for an item
    func togglePin(for item: ClipboardItem) {
        runOnMain { [weak self] in
            guard let self = self else { return }
            guard let index = self.items.firstIndex(where: { $0.id == item.id }) else { return }
            self.items[index].isPinned.toggle()
            DatabaseManager.shared.updatePin(id: item.id, isPinned: self.items[index].isPinned)
        }
    }

    /// Update text content for an editable text item
    func updateText(_ text: String, for item: ClipboardItem) {
        runOnMain { [weak self] in
            guard let self = self else { return }
            guard let index = self.items.firstIndex(where: { $0.id == item.id }) else { return }
            self.items[index].textContent = text
            self.items[index].rtfData = nil
            self.items[index].htmlData = nil
            self.items[index].storedHasRichText = false
            DatabaseManager.shared.updateText(id: item.id, textContent: text, previewText: self.items[index].previewText)
        }
    }
    
    var allTags: [String] {
        Array(Set(items.flatMap { $0.tags })).sorted()
    }

    func topTags(limit: Int = 5) -> [String] {
        let tagCounts = Dictionary(grouping: items.flatMap { $0.tags }, by: { $0 }).mapValues { $0.count }
        return tagCounts.sorted {
            if $0.value != $1.value {
                return $0.value > $1.value
            }
            return $0.key < $1.key
        }
        .prefix(limit)
        .map(\.key)
    }

    func addTag(_ tag: String, to item: ClipboardItem) {
        runOnMain { [weak self] in
            guard let self = self else { return }
            guard let index = self.items.firstIndex(where: { $0.id == item.id }) else { return }
            guard !self.items[index].tags.contains(tag) else { return }
            self.items[index].tags.append(tag)
            DatabaseManager.shared.updateTags(id: item.id, tags: self.items[index].tags)
        }
    }

    func removeTag(_ tag: String, from item: ClipboardItem) {
        runOnMain { [weak self] in
            guard let self = self else { return }
            guard let index = self.items.firstIndex(where: { $0.id == item.id }) else { return }
            self.items[index].tags.removeAll { $0 == tag }
            DatabaseManager.shared.updateTags(id: item.id, tags: self.items[index].tags)
        }
    }

    /// Save extracted OCR text for an image item
    func setOCRText(_ text: String, for item: ClipboardItem) {
        runOnMain { [weak self] in
            guard let self = self else { return }
            guard let index = self.items.firstIndex(where: { $0.id == item.id }) else { return }
            self.items[index].ocrText = text
            DatabaseManager.shared.updateOCRText(id: item.id, ocrText: text)
        }
    }

    /// Set the manual syntax-highlighting language override for a text item.
    /// Pass nil for auto-detect, "" to force Plain Text, or a highlight.js language name.
    func setLanguage(_ language: String?, for item: ClipboardItem) {
        runOnMain { [weak self] in
            guard let self = self else { return }
            guard let index = self.items.firstIndex(where: { $0.id == item.id }) else { return }
            self.items[index].language = language
            DatabaseManager.shared.updateLanguage(id: item.id, language: language)
        }
    }

    /// Move an item to the top of the list (most recent position)
    func moveToTop(_ item: ClipboardItem) {
        runOnMain { [weak self] in
            guard let self = self else { return }
            guard let index = self.items.firstIndex(where: { $0.id == item.id }) else { return }
            
            // Already at top, no need to move
            if index == 0 { return }
            
            // Remove from current position and insert at top
            var moved = self.items.remove(at: index)
            moved.timestamp = Date()
            self.items.insert(moved, at: 0)
            DatabaseManager.shared.moveToTop(id: item.id, newTimestamp: moved.timestamp)
        }
    }
    
    func clear(keepProtected: Bool = false) {
        runOnMain { [weak self] in
            guard let self = self else { return }
            let itemsToDelete: [ClipboardItem]
            if keepProtected {
                itemsToDelete = self.items.filter { !$0.isPinned && !$0.isBookmarked && $0.tags.isEmpty && !self.isLockedInFolder($0.id) }
                let ids = Set(itemsToDelete.map { $0.id })
                self.items.removeAll { ids.contains($0.id) }
            } else {
                itemsToDelete = self.items.filter { !self.isLockedInFolder($0.id) }
                let ids = Set(itemsToDelete.map { $0.id })
                self.items.removeAll { ids.contains($0.id) }
            }
            for item in itemsToDelete {
                self.deleteAssociatedFiles(for: item)
                ThumbnailCache.shared.removeImage(for: item.id)
            }
            DatabaseManager.shared.deleteMultiple(ids: itemsToDelete.map(\.id))
        }
    }
    
    func image(for item: ClipboardItem) -> NSImage? {
        guard item.type == .image, let filename = item.imageFilename else { return nil }
        let url = imagesDirectory.appendingPathComponent(filename)
        return NSImage(contentsOf: url)
    }

    func attachedImage(filename: String) -> NSImage? {
        NSImage(contentsOf: imagesDirectory.appendingPathComponent(filename))
    }

    /// File URLs for an item's attachment images, in order. Used to render remote-image HTML
    /// inline by pointing <img> tags at these local files instead of fetching over the network.
    func attachedImageURLs(for item: ClipboardItem) -> [URL] {
        item.imageFilenames.map { imagesDirectory.appendingPathComponent($0) }
    }

    /// Resolve an item's remote-URL -> local-filename map into remote-URL -> local file URL, so
    /// the preview can rewrite each remote <img> to the exact local file it was downloaded into.
    func remoteImageLocalURLs(for item: ClipboardItem) -> [String: URL] {
        var result: [String: URL] = [:]
        for (remoteURL, filename) in item.remoteImageMap {
            result[remoteURL] = imagesDirectory.appendingPathComponent(filename)
        }
        return result
    }

    /// Images embedded in a combined item, in document order
    func attachedImages(for item: ClipboardItem) -> [NSImage] {
        item.imageFilenames.compactMap { attachedImage(filename: $0) }
    }

    /// Every image an item owns - pure image first, then attachments. For paste and export.
    func allImages(for item: ClipboardItem) -> [NSImage] {
        item.allImageFilenames.compactMap { attachedImage(filename: $0) }
    }

    /// Representative image for thumbnails and the detail preview
    func primaryImage(for item: ClipboardItem) -> NSImage? {
        guard let first = item.allImageFilenames.first else { return nil }
        return attachedImage(filename: first)
    }

    /// Remove image files written during a capture that did not complete. Not for live items -
    /// those go through deleteAssociatedFiles(for:).
    func removeImageFiles(_ filenames: [String]) {
        for name in filenames {
            try? fileManager.removeItem(at: imagesDirectory.appendingPathComponent(name))
        }
    }
    
    func saveImage(_ data: Data) -> String? {
        let filename = UUID().uuidString + ".png"
        let url = imagesDirectory.appendingPathComponent(filename)
        
        do {
            try data.write(to: url)
            return filename
        } catch {
            print("[Buffer] Failed to save image: \(error)")
            return nil
        }
    }
    
    /// Save large text to a file and return the filename
    func saveText(_ text: String) -> String? {
        let filename = UUID().uuidString + ".txt"
        let url = textsDirectory.appendingPathComponent(filename)
        
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return filename
        } catch {
            print("[Buffer] Failed to save text file: \(error)")
            return nil
        }
    }
    
    /// Load full text content from file (lazy loading for large text)
    func fullText(for item: ClipboardItem) -> String? {
        guard let filename = item.textFilename else { return item.textContent }
        let url = textsDirectory.appendingPathComponent(filename)
        
        do {
            return try String(contentsOf: url, encoding: .utf8)
        } catch {
            print("[Buffer] Failed to load text file: \(error)")
            return item.textContent // Fallback to inline preview
        }
    }
    
    /// Load a chunk of text content, reading only what's necessary
    func textChunk(for item: ClipboardItem, charCount: Int) -> (text: String, totalBytes: Int, reachedEOF: Bool)? {
        if let filename = item.textFilename {
            // File-backed large text
            let url = textsDirectory.appendingPathComponent(filename)
            
            do {
                // Get total size from attributes without reading file
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                let totalBytes = attributes[.size] as? Int ?? 0
                
                // Read a chunk that should contain enough characters
                // UTF-8 can be up to 4 bytes per character, so we read charCount * 4
                // to guarantee we have enough bytes for the requested characters
                let maximumBytesToRead = min(charCount * 4, totalBytes)
                
                let fileHandle = try FileHandle(forReadingFrom: url)
                defer { try? fileHandle.close() }
                
                let data = try fileHandle.read(upToCount: maximumBytesToRead) ?? Data()
                
                // Decode to string and take exact requested characters
                let fullChunkStr = String(decoding: data, as: UTF8.self)
                let exactChunkStr = String(fullChunkStr.prefix(charCount))
                
                // If the decoded string length is less than requested, we hit EOF
                let reachedEOF = fullChunkStr.count < charCount
                
                return (exactChunkStr, totalBytes, reachedEOF)
                
            } catch {
                print("[Buffer] Failed to read text chunk: \(error)")
                return nil
            }
        } else {
            // Inline text
            let content = item.textContent ?? ""
            let totalBytes = item.originalSizeBytes ?? content.utf8.count
            
            let prefix = String(content.prefix(charCount))
            let reachedEOF = content.count <= charCount
            
            return (prefix, totalBytes, reachedEOF)
        }
    }
    
    /// Get the total size of an item (in bytes) for UI display
    func itemSize(for item: ClipboardItem) -> Int? {
        if let original = item.originalSizeBytes {
            return original
        }
        
        switch item.type {
        case .text:
            let textBytes: Int
            if let filename = item.textFilename {
                let url = textsDirectory.appendingPathComponent(filename)
                textBytes = (try? fileManager.attributesOfItem(atPath: url.path))?[.size] as? Int ?? 0
            } else {
                textBytes = item.textContent?.utf8.count ?? 0
            }
            let richBytes = (item.rtfData?.count ?? 0) + (item.htmlData?.count ?? 0) + (item.rtfdData?.count ?? 0)
            let total = textBytes + richBytes + imageFileBytes(for: item)
            return total > 0 ? total : nil
        case .image:
            let bytes = imageFileBytes(for: item)
            return bytes > 0 ? bytes : nil
        }
    }

    /// Sum of the on-disk size of every image file an item owns
    private func imageFileBytes(for item: ClipboardItem) -> Int {
        item.allImageFilenames.reduce(0) { total, filename in
            let url = imagesDirectory.appendingPathComponent(filename)
            let size = (try? fileManager.attributesOfItem(atPath: url.path))?[.size] as? Int ?? 0
            return total + size
        }
    }
    
    // MARK: - Private
    
    private func ensureDirectoriesExist() {
        try? fileManager.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: textsDirectory, withIntermediateDirectories: true)
    }
    
    /// Load lightweight items from SQLite into memory for the UI.
    private func loadHistory() {
        let loadedItems = DatabaseManager.shared.fetchAllItems(includeBlobs: false)
        self.items = loadedItems
        print("[Buffer] Loaded \(loadedItems.count) items from SQLite")
    }

    /// Load full rich text blobs on demand for a single item (used when previewing or pasting).
    func loadFullItem(for item: ClipboardItem) -> ClipboardItem {
        // If rich text is already present in memory, return it directly
        if item.rtfData != nil || item.htmlData != nil || item.rtfdData != nil {
            return item
        }
        
        // If item has no rich text flag and has ocr text (or text item), return directly
        if !item.hasRichText && (item.ocrText != nil || item.type == .text) {
            return item
        }
        
        guard let payload = DatabaseManager.shared.fetchPayload(for: item.id) else {
            return item
        }
        
        var populated = item
        if let rtf = payload.rtfData { populated.rtfData = rtf }
        if let html = payload.htmlData { populated.htmlData = html }
        if let rtfd = payload.rtfdData { populated.rtfdData = rtfd }
        if let ocr = payload.ocrText, populated.ocrText == nil { populated.ocrText = ocr }
        if let text = payload.textContent, populated.textContent == nil { populated.textContent = text }
        return populated
    }

    private func saveHistoryToDisk(_ itemsToSave: [ClipboardItem]) {
        // Deprecated: All persistence is now handled transactionally via SQLite DatabaseManager.
    }
    
    private func deleteImageFiles(for item: ClipboardItem) {
        for filename in item.allImageFilenames {
            try? fileManager.removeItem(at: imagesDirectory.appendingPathComponent(filename))
        }
    }
    
    private func deleteTextFile(for item: ClipboardItem) {
        guard let filename = item.textFilename else { return }
        let url = textsDirectory.appendingPathComponent(filename)
        try? fileManager.removeItem(at: url)
    }
    
    /// Delete all associated files (images and text files) for an item
    private func deleteAssociatedFiles(for item: ClipboardItem) {
        deleteImageFiles(for: item)
        deleteTextFile(for: item)
    }
}

extension Notification.Name {
    /// Yeni bir metin öğesi eklendiğinde gönderilir (Hızlı Paylaş bunu dinler).
    static let bufferTextItemAdded = Notification.Name("bufferTextItemAdded")
}

// MARK: - Folders & adding text

extension ClipboardStore {
    /// Arama satırından eklenen verinin sonucu.
    enum AddResult { case link, note, textFile, failed }

    /// Gönderilen metnin sınırı: bunu aşan (tek parça link olmayan) metin dosya olarak saklanır (Plan ile aynı kural).
    static let addMax = 116

    fileprivate func loadFolders() {
        let data = DatabaseManager.shared.fetchFolderData()
        folders = data.folders
        itemFolders = data.itemFolders
        if let cur = currentFolderID, !folders.contains(where: { $0.id == cur }) { currentFolderID = nil }
    }

    /// Veritabanından yeniden okur (Yenile düğmesi).
    func refresh() {
        let work = { [weak self] in
            guard let self = self else { return }
            self.loadHistory()
            self.loadFolders()
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    var currentFolder: ClipFolder? {
        guard let id = currentFolderID else { return nil }
        return folders.first { $0.id == id }
    }

    /// Verilen klasörün doğrudan alt klasörleri (ada göre sıralı).
    func subfolders(of parent: UUID?) -> [ClipFolder] {
        folders.filter { $0.parentID == parent }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Klasörün ana klasörden itibaren yolu ("A / B").
    func path(of id: UUID?) -> String {
        var names: [String] = []
        var cur = id
        var guardCount = 0
        while let c = cur, let f = folders.first(where: { $0.id == c }), guardCount < 64 {
            names.insert(f.name, at: 0)
            cur = f.parentID
            guardCount += 1
        }
        return names.joined(separator: " / ")
    }

    func folderID(of item: ClipboardItem) -> UUID? { itemFolders[item.id] }

    func open(folder id: UUID?) { currentFolderID = id }

    /// Bir önceki (üst) klasöre döner.
    func goUp() { currentFolderID = currentFolder?.parentID }

    @discardableResult
    func createFolder(named raw: String, in parent: UUID?) -> ClipFolder? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let folder = ClipFolder(name: name, parentID: parent)
        folders.append(folder)
        DatabaseManager.shared.insertFolder(folder)
        return folder
    }

    /// Öğeleri bir klasöre taşır (nil = ana klasör).
    func move(itemIDs: [UUID], to folderID: UUID?) {
        guard !itemIDs.isEmpty else { return }
        for id in itemIDs {
            if let folderID = folderID { itemFolders[id] = folderID } else { itemFolders.removeValue(forKey: id) }
        }
        DatabaseManager.shared.setItemFolder(itemIDs: itemIDs, folderID: folderID)
    }

    /// Plan'daki ortak "gönder" kuralı: tek parça link → link, kısa metin → not, sınırı aşan metin → metin dosyası.
    /// Öğe açık klasöre eklenir.
    @discardableResult
    func addUserText(_ raw: String) -> AddResult {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return .failed }
        let singleURL = !t.contains(where: { $0.isWhitespace }) && !ClipboardItem.detectURLs(in: t).isEmpty

        var item: ClipboardItem
        let result: AddResult
        if t.count > Self.addMax && !singleURL {
            guard let filename = saveText(t) else { return .failed }
            item = ClipboardItem.largeText(preview: String(t.prefix(500)), filename: filename, sourceApp: "Buffer")
            result = .textFile
        } else {
            item = ClipboardItem.text(t, sourceApp: "Buffer")
            result = singleURL ? .link : .note
        }

        // Aynı metin zaten varsa performAdd yenisini eklemez, eskisini öne alır; klasör atamasını ona yap.
        var targetID = item.id
        if SettingsManager.shared.deduplicateHistory,
           let dup = Self.duplicateInlineTextIndex(for: item, in: items) {
            targetID = items[dup].id
        }
        add(item)
        move(itemIDs: [targetID], to: currentFolderID)
        if result == .link, let url = item.singleLinkURL {
            Task { _ = await self.linkTitle(for: url) }   // başlık arka planda alınır, satır sonra güncellenir
        }
        return result
    }
}

// MARK: - Link kaydı (başlık) ve metin dosyası (.txt) kaydı

extension ClipboardStore {
    /// Linkin sayfa başlığı: önbellekte varsa hemen, yoksa sayfadan (en fazla 7 sn) alıp saklar.
    /// Alınamazsa nil döner ve bu oturumda yeniden denenmez.
    @MainActor
    func linkTitle(for url: URL) async -> String? {
        let k = url.absoluteString
        if let t = linkTitles[k] { return t }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        guard !titleRequests.contains(k) else { return nil }
        titleRequests.insert(k)
        let t = await PageTitle.fetch(k)
        if let t = t {
            linkTitles[k] = t
            LinkTitleStore.save(linkTitles)
        }
        return t
    }

    /// Metin dosyası kaydının tam metnini kaydeder (Plan'daki .txt düzenleme): dosyayı yazar, önizlemeyi günceller.
    @discardableResult
    func saveTxtRecord(_ item: ClipboardItem, text: String) -> Bool {
        guard let filename = item.textFilename else { return false }
        let url = textsDirectory.appendingPathComponent(filename)
        do { try text.write(to: url, atomically: true, encoding: .utf8) } catch {
            print("[Buffer] Failed to save text record: \(error)")
            return false
        }
        let preview = String(text.prefix(500))
        runOnMain { [weak self] in
            guard let self = self, let i = self.items.firstIndex(where: { $0.id == item.id }) else { return }
            self.items[i].textContent = preview
            self.items[i].rtfData = nil
            self.items[i].htmlData = nil
            self.items[i].storedHasRichText = false
            DatabaseManager.shared.updateText(id: item.id, textContent: preview, previewText: self.items[i].previewText)
        }
        return true
    }
}

/// Link başlıklarının kalıcı önbelleği (UserDefaults).
enum LinkTitleStore {
    private static let key = "linkTitles"
    private static let maxCount = 3000

    static func load() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    static func save(_ titles: [String: String]) {
        var d = titles
        if d.count > maxCount { for k in d.keys.prefix(d.count - maxCount) { d.removeValue(forKey: k) } }
        UserDefaults.standard.set(d, forKey: key)
    }
}

/// Bir web sayfasının <title> değerini indirir ve çözümler (Plan'daki PageTitle'ın Buffer uyarlaması).
enum PageTitle {
    private static let badTitles = ["just a moment", "access denied", "attention required", "403 forbidden",
                                    "robot check", "are you a robot", "verifying you are human", "bir dakika", "erişim engellendi"]
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 3
        c.waitsForConnectivity = false
        c.httpCookieStorage = nil
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    /// Sayfanın <title> değerini getirir (en fazla 7 sn); olmazsa nil.
    static func fetch(_ url: String) async -> String? {
        await withTaskGroup(of: String?.self) { group in
            group.addTask { await fetchInner(url) }
            group.addTask { try? await Task.sleep(nanoseconds: 7_000_000_000); return nil }
            var result: String? = nil
            if let r = await group.next() { result = r }
            group.cancelAll()
            return result
        }
    }

    private static func fetchInner(_ url: String) async -> String? {
        var target = url
        if target.lowercased().hasPrefix("http://") { target = "https://" + String(target.dropFirst(7)) }
        guard let u = URL(string: target) else { return nil }
        var req = URLRequest(url: u)
        req.timeoutInterval = 3
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("tr,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        do {
            let (bytes, resp) = try await session.bytes(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            var buf = Data()
            for try await b in bytes {
                buf.append(b)
                if buf.count >= 160_000 { break }
                if b == 0x3E, buf.count >= 8,
                   String(data: Data(buf.suffix(8)), encoding: .isoLatin1)?.lowercased() == "</title>" { break }
            }
            return parseTitle(buf, contentType: http.value(forHTTPHeaderField: "Content-Type"))
        } catch {
            return nil
        }
    }

    private static func firstGroup(_ pattern: String, in s: String, options: NSRegularExpression.Options = [.caseInsensitive]) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1,
              m.range(at: 1).location != NSNotFound else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private static func encoding(_ name: String?) -> String.Encoding {
        guard let n = name else { return .utf8 }
        let cf = CFStringConvertIANACharSetNameToEncoding(n as CFString)
        if cf == kCFStringEncodingInvalidId { return .utf8 }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }

    private static func parseTitle(_ buf: Data, contentType: String?) -> String? {
        let head = String(data: buf, encoding: .isoLatin1) ?? ""
        let cs = firstGroup("charset=([\\w-]+)", in: contentType ?? "")
            ?? firstGroup("<meta[^>]+charset=[\"']?([\\w-]+)", in: head)
        let html = String(data: buf, encoding: encoding(cs)) ?? String(decoding: buf, as: UTF8.self)
        let raw = firstGroup("<title[^>]*>(.*?)</title>", in: html, options: [.caseInsensitive, .dotMatchesLineSeparators])
            ?? firstGroup("<meta[^>]+(?:property|name)=[\"'](?:og|twitter):title[\"'][^>]+content=[\"']([^\"']+)", in: html)
            ?? firstGroup("<meta[^>]+content=[\"']([^\"']+)[\"'][^>]+(?:property|name)=[\"'](?:og|twitter):title", in: html)
        guard let raw = raw else { return nil }
        let t = decodeEntities(raw).replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || badTitles.contains(where: { t.lowercased().hasPrefix($0) }) { return nil }
        return t
    }

    private static func decodeEntities(_ s: String) -> String {
        var result = s
        if let re = try? NSRegularExpression(pattern: "&#([xX]?)([0-9a-fA-F]+);") {
            let ns = s as NSString
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
                let hex = ns.substring(with: m.range(at: 1)).isEmpty == false
                let digits = ns.substring(with: m.range(at: 2))
                if let code = UInt32(digits, radix: hex ? 16 : 10), let sc = Unicode.Scalar(code),
                   let r = Range(m.range, in: result) {
                    result.replaceSubrange(r, with: String(Character(sc)))
                }
            }
        }
        let named: [(String, String)] = [
            ("&nbsp;", " "), ("&quot;", "\""), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"),
            ("&ccedil;", "ç"), ("&Ccedil;", "Ç"), ("&ouml;", "ö"), ("&Ouml;", "Ö"), ("&uuml;", "ü"), ("&Uuml;", "Ü"),
            ("&ndash;", "–"), ("&mdash;", "—"), ("&hellip;", "…"), ("&rsquo;", "’"), ("&lsquo;", "‘"),
            ("&ldquo;", "“"), ("&rdquo;", "”"), ("&amp;", "&")
        ]
        for (k, v) in named { result = result.replacingOccurrences(of: k, with: v) }
        return result
    }
}
