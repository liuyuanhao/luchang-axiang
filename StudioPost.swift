import Foundation
import Security

struct StudioAccount: Codable, Identifiable {
    let id: String
    let platform: String
    let username: String?
    let displayName: String?
    let isLoggedIn: Bool?
    var platformName: String?
    var label: String { (platformName ?? platform) + " · " + (displayName ?? username ?? id) }
}
struct StudioTarget: Decodable { let status: String; let error: String?; let postUrl: String? }
struct StudioGroup: Decodable { let status: String?; let targets: [StudioTarget] }
enum StudioPost {
    static let service = "studio.shengjian.multipost"
    static var port: Int {
        let p = UserDefaults.standard.integer(forKey: "studio.port")
        return (1...65535).contains(p) ? p : 19528
    }
    static var key: [String: Any] { [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:service, kSecAttrAccount as String:"local"] }
    static func token() -> String {
        var q = key; q[kSecReturnData as String] = true
        var obj: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&obj) == errSecSuccess, let d = obj as? Data else { return "" }
        return String(decoding:d,as: UTF8.self)
    }
    static func configure(token: String, port: Int) throws {
        guard !token.isEmpty && (1...65535).contains(port) else { throw AppFailure(message:"请填写 MultiPost 的本机端口和访问令牌。") }
        let data = Data(token.utf8)
        var status = SecItemUpdate(key as CFDictionary, [kSecValueData as String:data] as CFDictionary)
        if status == errSecItemNotFound { var q=key; q[kSecValueData as String]=data; q[kSecAttrAccessible as String]=kSecAttrAccessibleWhenUnlockedThisDeviceOnly; status=SecItemAdd(q as CFDictionary,nil) }
        guard status == errSecSuccess else { throw AppFailure(message:"访问令牌未能保存到钥匙串。") }
        UserDefaults.standard.set(port,forKey:"studio.port")
    }
    private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }
    private static let session = URLSession(configuration: .ephemeral,delegate: NoRedirect(),delegateQueue: nil)
    private static func call(_ path:String, body:[String:Any]? = nil) async throws -> Data {
        let secret = token()
        guard !secret.isEmpty else { throw AppFailure(message:"先点「发布设置」，粘贴 MultiPost 本机访问令牌。") }
        guard let url = URL(string:"http://127.0.0.1:\(port)/v1/\(path)") else { throw AppFailure(message:"本机接口地址无效。") }
        var r=URLRequest(url:url); r.timeoutInterval=15; r.setValue("Bearer "+secret,forHTTPHeaderField:"Authorization")
        if let body { r.httpMethod="POST";r.setValue("application/json",forHTTPHeaderField:"Content-Type");r.httpBody=try JSONSerialization.data(withJSONObject:body) }
        let (data,response) = try await session.data(for:r)
        guard let h=response as? HTTPURLResponse,(200..<300).contains(h.statusCode) else {
            let status=(response as? HTTPURLResponse)?.statusCode ?? 0
            throw AppFailure(message:status==401 ? "MultiPost 令牌已失效，请更新发布设置。" : "MultiPost 返回 \(status)。请在客户端查看账号和发布记录。")
        }
        return data
    }
    static func accounts(allPlatforms: Bool) async throws -> [StudioAccount] {
        struct Platform: Decodable { let id, name:String; let supportedContentTypes:[String] }
        struct Platforms: Decodable { let platforms:[Platform] }
        let list = try JSONDecoder().decode(Platforms.self,from:try await call("platforms")).platforms
        let supported = list.filter { $0.supportedContentTypes.contains("VIDEO") && (allPlatforms || $0.id.lowercased()=="douyin") }
        struct Response: Decodable { let accounts:[StudioAccount] }
        let data=try await call(allPlatforms ? "accounts" : "accounts?platform=douyin")
        let accounts=try JSONDecoder().decode(Response.self,from:data).accounts
        return accounts.compactMap { a -> StudioAccount? in
            guard a.isLoggedIn == true, let p = supported.first(where: { $0.id.lowercased()==a.platform.lowercased() }) else {return nil}
            var b=a; b.platformName=p.name; return b
        }.sorted { a,b in
            if (a.platform=="douyin") != (b.platform=="douyin") { return a.platform=="douyin" }
            return a.label.localizedCaseInsensitiveCompare(b.label) == .orderedAscending
        }
    }
    static func publish(_ url:URL, title:String, account:String) async throws -> String {
        struct Created:Decodable{let groupId:String}
        guard FileManager.default.fileExists(atPath:url.path),!title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw AppFailure(message:"请先生成视频并填写作品标题。") }
        let data=try await call("publish",body:["contentType":"VIDEO","accountIds":[account],"autoSubmit":true,"data":["title":title,"content":title,"video":url.path,"tags":[]]])
        return try JSONDecoder().decode(Created.self,from:data).groupId
    }
    static func status(_ id:String) async throws -> StudioGroup {
        guard id.range(of:"^[A-Za-z0-9_-]+$",options:.regularExpression) != nil else { throw AppFailure(message:"发布编号无效。") }
        return try JSONDecoder().decode(StudioGroup.self,from:try await call("publish/"+id))
    }
}

