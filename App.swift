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

let variantHelp = [
    "1: weblink?url= — tam adres bir kez kodlanmış (kullanıcı/şifre %-kodlu, yol orijinal)",
    "2: weblink?url= — düz adres (kullanıcı/şifre ve yol çözülmüş), bir kez kodlanmış",
    "3: weblink?url= — adres kodlanmadan, olduğu gibi eklenmiş",
    "4: open?url= — tam adres bir kez kodlanmış",
    "5: Uygulamayı doğrudan http adresiyle aç (şema yok)",
    "6: weblink?url= — kullanıcı/şifre kodlu, yol çözülmüş, bir kez kodlanmış",
    "7: .m3u oynatma listesi dosyası oluştur ve oynatıcıyla aç",
    "8: weblink?url= — düz adres (çözülmüş), kodlanmadan eklenmiş",
]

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

    func togglePlayer() {
        player = player == .omni ? .iina : .omni
        UserDefaults.standard.set(player.rawValue, forKey: "player")
    }

    func play(_ item: Item, variant: Int) {
        let s = servers[selected], pass = Keychain.load(selected)
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func enc(_ x: String) -> String { x.addingPercentEncoding(withAllowedCharacters: unreserved) ?? x }
        guard let c = URLComponents(url: item.url, resolvingAgainstBaseURL: true),
              let host = c.host, let scheme = c.scheme else { return }
        let port = c.port.map { ":\($0)" } ?? ""
        let auth = !s.user.isEmpty
        let encUser = auth ? enc(s.user) + ":" + enc(pass) + "@" : ""
        let rawUser = auth ? s.user + ":" + pass + "@" : ""
        let urlA = scheme + "://" + encUser + host + port + c.percentEncodedPath   // orijinal kodlu yol
        let urlPlain = scheme + "://" + rawUser + host + port + c.path              // her şey çözülmüş
        let urlMixed = scheme + "://" + encUser + host + port + c.path              // kullanıcı kodlu, yol çözülmüş
        let p = player.scheme

        func mask(_ x: String) -> String {
            guard auth, !pass.isEmpty else { return x }
            return x.replacingOccurrences(of: enc(pass), with: "***").replacingOccurrences(of: pass, with: "***")
        }
        func launch(_ str: String) {
            guard let u = URL(string: str) else { message = "Varyant \(variant): adres oluşturulamadı"; return }
            message = "Varyant \(variant) → \(player.title)\n" + mask(str)
            if !NSWorkspace.shared.open(u) { message += "\n(\(player.title) açılamadı, yüklü mü?)" }
        }
        func appURL() -> URL? { NSWorkspace.shared.urlForApplication(toOpen: URL(string: p + "://")!) }

        switch variant {
        case 1: launch("\(p)://weblink?url=" + enc(urlA))
        case 2: launch("\(p)://weblink?url=" + enc(urlPlain))
        case 3: launch("\(p)://weblink?url=" + urlA)
        case 4: launch("\(p)://open?url=" + enc(urlA))
        case 5:
            guard let app = appURL(), let u = URL(string: urlA) else { message = "Varyant 5: uygulama bulunamadı"; return }
            message = "Varyant 5 → \(player.title)\n" + mask(urlA)
            NSWorkspace.shared.open([u], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        case 6: launch("\(p)://weblink?url=" + enc(urlMixed))
        case 7:
            guard let app = appURL() else { message = "Varyant 7: uygulama bulunamadı"; return }
            let f = FileManager.default.temporaryDirectory.appendingPathComponent("webdav-oynatici.m3u")
            let body = "#EXTM3U\n#EXTINF:-1,\(item.name)\n\(urlA)\n"
            do { try body.write(to: f, atomically: true, encoding: .utf8) } catch { message = "Varyant 7: dosya yazılamadı"; return }
            message = "Varyant 7 → \(player.title)\n" + mask(urlA)
            NSWorkspace.shared.open([f], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        case 8: launch("\(p)://weblink?url=" + urlPlain)
        default: break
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
            if !m.message.isEmpty { Text(m.message).foregroundStyle(.secondary) }
            List(m.items) { item in
                HStack {
                    HStack {
                        Image(systemName: item.isDir ? "folder" : "film")
                        Text(item.name)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { if item.isDir { m.open(item) } }
                    if !item.isDir {
                        ForEach(1...variantHelp.count, id: \.self) { n in
                            Button("\(n)") { m.play(item, variant: n) }
                                .buttonStyle(.bordered).controlSize(.small)
                                .help(variantHelp[n - 1])
                        }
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
