import Foundation

/// Kullanıcının oluşturduğu klasör. `parentID == nil` ise klasör ana düzeydedir.
/// Hangi öğenin hangi klasörde olduğu `item_folders` tablosunda tutulur; kaydı olmayan öğe ana klasördedir.
struct ClipFolder: Identifiable, Hashable {
    let id: UUID
    var name: String
    var parentID: UUID?

    init(id: UUID = UUID(), name: String, parentID: UUID? = nil) {
        self.id = id
        self.name = name
        self.parentID = parentID
    }
}
