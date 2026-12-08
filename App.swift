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

let videoTypes: Set = ["mp4","mkv","avi","mov","m4v","ts","m2ts","wmv","flv","webm","mpg","mpeg","iso"]

@MainActor final class Model: ObservableObject {
    @Published var servers: [Server]
    @Published var selected = 0
    @Published var path: [URL] = []
    @Published var items: [Item] = []
    @Published var message = ""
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

    func play(_ item: Item) {
        let s = servers[selected]
        guard var c = URLComponents(url: item.url, resolvingAgainstBaseURL: true) else { return }
        // Çift kodlamayı (%2520 -> %20) önle: yolu tamamen çöz, sonra tek sefer kodla.
        var raw = c.percentEncodedPath
        for _ in 0..<5 { guard let d = raw.removingPercentEncoding, d != raw else { break }; raw = d }
        c.percentEncodedPath = raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? raw
        if !s.user.isEmpty { c.user = s.user; c.password = Keychain.load(selected) }
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let video = c.string?.addingPercentEncoding(withAllowedCharacters: safe),
              let link = URL(string: "omniplayer://weblink?url=" + video) else { return }
        message = "Gönderilen: " + (item.url.absoluteString)
        if !NSWorkspace.shared.open(link) { message = "OmniPlayer açılamadı. Yüklü mü?" }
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
                Picker("", selection: $m.selected) {
                    ForEach(0..<2, id: \.self) { Text(m.servers[$0].name).tag($0) }
                }.pickerStyle(.segmented)
                Button("Yenile") { if m.path.isEmpty { m.connect() } else { Task { await m.load() } } }
                Button("Ayarlar") { settings = true }
            }.padding([.horizontal, .top])
            if !m.message.isEmpty { Text(m.message).foregroundStyle(.secondary) }
            List(m.items) { item in
                HStack {
                    Image(systemName: item.isDir ? "folder" : "film")
                    Text(item.name)
                    Spacer()
                }
                .contentShape(Rectangle())
                .onTapGesture { item.isDir ? m.open(item) : m.play(item) }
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
