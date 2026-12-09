import SwiftUI
import Security

struct Server: Codable { var name = ""; var address = ""; var user = "" }
struct Item: Identifiable { let url: URL; let isDir: Bool; var id: URL { url }
    var name: String { url.lastPathComponent } }

enum Keychain {
    static func query(_ i: Int) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "WebDAVOynatici", kSecAttrAccount as String: "server\(i)"]
    }
    static func save(_ i: Int, _ value: String) {
        SecItemDelete(query(i) as CFDictionary)
        var q = query(i); q[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(q as CFDictionary, nil)
    }
    static func load(_ i: Int) -> String {
        var q = query(i); q[kSecReturnData as String] = true
        var out: AnyObject?
        SecItemCopyMatching(q as CFDictionary, &out)
        return (out as? Data).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}

final class Auth: NSObject, URLSessionTaskDelegate {
    let user: String, pass: String
    init(_ u: String, _ p: String) { user = u; pass = p }
    func urlSession(_ s: URLSession, task: URLSessionTask, didReceive c: URLAuthenticationChallenge,
                    completionHandler done: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let m = c.protectionSpace.authenticationMethod
        if (m == NSURLAuthenticationMethodHTTPBasic || m == NSURLAuthenticationMethodHTTPDigest),
           c.previousFailureCount == 0 {
            done(.useCredential, URLCredential(user: user, password: pass, persistence: .forSession))
        } else { done(.performDefaultHandling, nil) }
    }
}

final class DAVParser: NSObject, XMLParserDelegate {
    var entries: [(href: String, isDir: Bool)] = []
    var href = "", text = "", isDir = false
    func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        if e == "response" { href = ""; isDir = false }
        if e == "collection" { isDir = true }
    }
    func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
    func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        if e == "href" && href.isEmpty { href = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        if e == "response" { entries.append((href, isDir)) }
    }
}

enum Player: String {
    case omni, iina
    var title: String { self == .omni ? "OmniPlayer" : "IINA" }
    var scheme: String { self == .omni ? "omniplayer" : "iina" }
}

enum Wrap {
    case weblinkEnc, weblinkRaw, weblinkTwice, openEnc, openRaw, direct, m3u
    var desc: String {
        switch self {
        case .weblinkEnc: return "weblink?url= (1 kez kodlu)"
        case .weblinkRaw: return "weblink?url= (kodsuz)"
        case .weblinkTwice: return "weblink?url= (2 kez kodlu)"
        case .openEnc: return "open?url= (1 kez kodlu)"
        case .openRaw: return "open?url= (kodsuz)"
        case .direct: return "doğrudan http ile aç"
        case .m3u: return ".m3u dosyasıyla aç"
        }
    }
}
enum LinkForm {
    case a, plain, mixed, none
    var desc: String {
        switch self {
        case .a: return "kullanıcı/şifre %-kodlu + orijinal yol"
        case .plain: return "her şey çözülmüş (düz)"
        case .mixed: return "kullanıcı/şifre %-kodlu + çözülmüş yol"
        case .none: return "kullanıcı/şifresiz"
        }
    }
}
struct Variant: Identifiable {
    let id: Int; let wrap: Wrap; let form: LinkForm
    var desc: String { "\(wrap.desc) · \(form.desc)" }
}
let allVariants: [Variant] = {
    var out: [Variant] = []; var n = 0
    for w in [Wrap.weblinkEnc, .weblinkRaw, .weblinkTwice, .openEnc, .openRaw, .direct, .m3u] {
        for f in [LinkForm.a, .plain, .mixed] { n += 1; out.append(Variant(id: n, wrap: w, form: f)) }
    }
    n += 1; out.append(Variant(id: n, wrap: .weblinkEnc, form: .none))
    n += 1; out.append(Variant(id: n, wrap: .direct, form: .none))
    return out
}()

struct Links { let a: String, plain: String, mixed: String, none: String, pass: String, auth: Bool
    func get(_ f: LinkForm) -> String {
        switch f { case .a: return a; case .plain: return plain; case .mixed: return mixed; case .none: return none }
    }
    func mask(_ x: String) -> String {
        guard auth, !pass.isEmpty else { return x }
        return x.replacingOccurrences(of: Model.enc(pass), with: "***").replacingOccurrences(of: pass, with: "***")
    }
}

let videoTypes: Set = ["mp4","mkv","avi","mov","m4v","ts","m2ts","wmv","flv","webm","mpg","mpeg","iso"]

@MainActor final class Model: ObservableObject {
    @Published var servers: [Server]
    @Published var selected = 0
    @Published var path: [URL] = []
    @Published var items: [Item] = []
    @Published var message = ""
    @Published var player: Player = Player(rawValue: UserDefaults.standard.string(forKey: "player") ?? "") ?? .omni
    private var request = 0

    init() {
        let data = UserDefaults.standard.data(forKey: "servers")
        servers = data.flatMap { try? JSONDecoder().decode([Server].self, from: $0) }
            ?? [Server(name: "Sunucu 1"), Server(name: "Sunucu 2")]
    }
    func persist() { UserDefaults.standard.set(try? JSONEncoder().encode(servers), forKey: "servers") }

    func connect() {
        var a = servers[selected].address.trimmingCharacters(in: .whitespaces)
        path = []; items = []
        if a.isEmpty { request += 1; message = "Ayarlar’dan sunucu adresini gir."; return }
        if !a.hasSuffix("/") { a += "/" }
        guard let u = URL(string: a), u.host != nil else {
            request += 1; message = "Adres http:// veya https:// ile başlamalı."; return }
        path = [u]; Task { await load() }
    }
    func open(_ item: Item) { path.append(item.url); Task { await load() } }
    func back() { path.removeLast(); Task { await load() } }

    func load() async {
        guard let dir = path.last else { return }
        request += 1; let mine = request
        let s = servers[selected], pass = Keychain.load(selected)
        items = []; message = "Yükleniyor…"
        var r = URLRequest(url: dir, timeoutInterval: 20)
        r.httpMethod = "PROPFIND"
        r.setValue("1", forHTTPHeaderField: "Depth")
        if !s.user.isEmpty {
            r.setValue("Basic " + Data("\(s.user):\(pass)".utf8).base64EncodedString(),
                       forHTTPHeaderField: "Authorization")
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: r, delegate: Auth(s.user, pass))
            guard mine == request else { return }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 207 else { message = "Sunucu hatası: HTTP \(code)"; return }
            let d = DAVParser(), x = XMLParser(data: data)
            x.shouldProcessNamespaces = true; x.delegate = d; x.parse()
            let trim = CharacterSet(charactersIn: "/")
            items = d.entries.compactMap { e -> Item? in
                let decodedHref = e.href.removingPercentEncoding ?? e.href
                let encoded = decodedHref.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
                guard let u = (URL(string: e.href, relativeTo: dir)
                        ?? URL(string: encoded, relativeTo: dir))?.absoluteURL,
                      u.path.trimmingCharacters(in: trim) != dir.path.trimmingCharacters(in: trim),
                      !u.lastPathComponent.hasPrefix("."),
                      e.isDir || videoTypes.contains(u.pathExtension.lowercased()) else { return nil }
                return Item(url: u, isDir: e.isDir)
            }.sorted { $0.isDir != $1.isDir ? $0.isDir
                : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            message = items.isEmpty ? "Bu klasörde video yok." : ""
        } catch {
            if mine == request { message = error.localizedDescription }
        }
    }

    nonisolated static func enc(_ x: String) -> String {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return x.addingPercentEncoding(withAllowedCharacters: unreserved) ?? x
    }

    func links(_ item: Item) -> Links? {
        let s = servers[selected], pass = Keychain.load(selected)
        guard let c = URLComponents(url: item.url, resolvingAgainstBaseURL: true),
              let host = c.host, let rawScheme = c.scheme else { return nil }
        // 443 portu https demektir; varsayılan portlar adresten çıkarılır.
        let scheme = (c.port == 443) ? "https" : rawScheme
        let port: String = {
            guard let p = c.port else { return "" }
            if (scheme == "https" && p == 443) || (scheme == "http" && p == 80) { return "" }
            return ":\(p)"
        }()
        let auth = !s.user.isEmpty
        let encUser = auth ? Model.enc(s.user) + ":" + Model.enc(pass) + "@" : ""
        let rawUser = auth ? s.user + ":" + pass + "@" : ""
        return Links(a: scheme + "://" + encUser + host + port + c.percentEncodedPath,
                     plain: scheme + "://" + rawUser + host + port + c.path,
                     mixed: scheme + "://" + encUser + host + port + c.path,
                     none: scheme + "://" + host + port + c.percentEncodedPath,
                     pass: pass, auth: auth)
    }

    func togglePlayer() {
        player = player == .omni ? .iina : .omni
        UserDefaults.standard.set(player.rawValue, forKey: "player")
    }

    func copy(_ item: Item, _ form: LinkForm = .a) {
        guard let l = links(item) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(l.get(form), forType: .string)
        message = "Link kopyalandı (\(form.desc)):\n" + l.mask(l.get(form))
    }

    func play(_ item: Item, _ v: Variant) {
        guard let l = links(item) else { return }
        let u = l.get(v.form), p = player.scheme
        func launch(_ str: String) {
            guard let url = URL(string: str) else { message = "Varyant \(v.id): adres oluşturulamadı"; return }
            message = "Varyant \(v.id) → \(player.title)\n" + l.mask(str)
            if !NSWorkspace.shared.open(url) { message += "\n(\(player.title) açılamadı, yüklü mü?)" }
        }
        switch v.wrap {
        case .weblinkEnc: launch("\(p)://weblink?url=" + Model.enc(u))
        case .weblinkRaw: launch("\(p)://weblink?url=" + u)
        case .weblinkTwice: launch("\(p)://weblink?url=" + Model.enc(Model.enc(u)))
        case .openEnc: launch("\(p)://open?url=" + Model.enc(u))
        case .openRaw: launch("\(p)://open?url=" + u)
        case .direct, .m3u:
            guard let app = NSWorkspace.shared.urlForApplication(toOpen: URL(string: p + "://")!) else {
                message = "Varyant \(v.id): \(player.title) bulunamadı"; return }
            var target: URL?
            if v.wrap == .direct {
                target = URL(string: u)
            } else {
                let f = FileManager.default.temporaryDirectory.appendingPathComponent("webdav-oynatici.m3u")
                let body = "#EXTM3U\n#EXTINF:-1,\(item.name)\n\(u)\n"
                if (try? body.write(to: f, atomically: true, encoding: .utf8)) != nil { target = f }
            }
            guard let t = target else { message = "Varyant \(v.id): adres/dosya oluşturulamadı"; return }
            message = "Varyant \(v.id) → \(player.title)\n" + l.mask(u)
            NSWorkspace.shared.open([t], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}

struct SettingsView: View {
    @ObservedObject var m: Model
    @Environment(\.dismiss) var dismiss
    @State var passwords = [Keychain.load(0), Keychain.load(1)]
    var body: some View {
        VStack {
            Form {
                ForEach(0..<2, id: \.self) { i in
                    Section("\(i + 1). sunucu") {
                        TextField("Ad", text: $m.servers[i].name)
                        TextField("WebDAV adresi", text: $m.servers[i].address)
                        TextField("Kullanıcı adı", text: $m.servers[i].user)
                        SecureField("Şifre", text: $passwords[i])
                    }
                }
            }.formStyle(.grouped)
            Button("Kaydet ve bağlan") {
                for i in 0..<2 { Keychain.save(i, passwords[i]) }
                m.persist(); m.connect(); dismiss()
            }.keyboardShortcut(.defaultAction)
        }.padding().frame(width: 460, height: 440)
    }
}

struct ContentView: View {
    @StateObject var m = Model()
    @State var settings = false
    var body: some View {
        VStack {
            HStack {
                Button("Geri") { m.back() }.disabled(m.path.count < 2)
                Button { m.togglePlayer() } label: {
                    Label(m.player.title, systemImage: "arrow.triangle.2.circlepath.circle")
                }.help("Oynatıcıyı değiştir (OmniPlayer ↔ IINA)")
                Picker("", selection: $m.selected) {
                    ForEach(0..<2, id: \.self) { Text(m.servers[$0].name).tag($0) }
                }.pickerStyle(.segmented)
                Button("Yenile") { if m.path.isEmpty { m.connect() } else { Task { await m.load() } } }
                Button("Ayarlar") { settings = true }
            }.padding([.horizontal, .top])
            if !m.message.isEmpty { Text(m.message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).padding(.horizontal) }
            List(m.items) { item in
                HStack {
                    HStack {
                        Image(systemName: item.isDir ? "folder" : "film")
                        Text(item.name)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { if item.isDir { m.open(item) } else { m.copy(item) } }
                    if !item.isDir {
                        Menu("Oynat") {
                            ForEach(allVariants) { v in
                                if v.id > 1 && (v.id - 1) % 3 == 0 { Divider() }
                                Button("\(v.id) · \(v.desc)") { m.play(item, v) }
                            }
                            Divider()
                            ForEach([LinkForm.a, .plain, .mixed, .none], id: \.desc) { f in
                                Button("Linki kopyala · \(f.desc)") { m.copy(item, f) }
                            }
                        }.fixedSize()
                    }
                }
            }
        }
        .frame(minWidth: 600, minHeight: 400)
        .onAppear { m.connect() }
        .onChange(of: m.selected) { _ in m.connect() }
        .sheet(isPresented: $settings) { SettingsView(m: m) }
    }
}

@main struct WebDAVApp: App {
    var body: some Scene { WindowGroup("WebDAV Oynatıcı") { ContentView() } }
}
