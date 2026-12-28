import SwiftUI
import Combine

// Supabase > Project Settings > API. Use the anon/publishable key, NEVER the service_role key.
private let base = "https://mycwgybbnskxtgfdjkpa.supabase.co"
private let key = "sb_publishable_t9fpe41kgAt0G80cpzlMKQ_-9sTy2PO"

struct Item: Identifiable {
    let id = UUID()
    let data: [String: Any]
    subscript(_ k: String) -> String { data[k].map { "\($0)" } ?? "" }
    func object(_ k: String) -> Item { Item(data: data[k] as? [String: Any] ?? [:]) }
    func list(_ k: String) -> [Item] { (data[k] as? [[String: Any]] ?? []).map { Item(data: $0) } }
}

struct APIError: LocalizedError {
    let errorDescription: String?
}

@MainActor
final class API: ObservableObject {
    @Published var userID: String?
    @Published var profile: Item?
    private var token: String?

    @discardableResult
    func call(_ path: String, body: [String: Any]? = nil, uhs: Bool = false) async throws -> Any {
        var r = URLRequest(url: URL(string: base + path)!)
        r.setValue(key, forHTTPHeaderField: "apikey")
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if uhs {
            r.setValue("uhs", forHTTPHeaderField: "Accept-Profile")
            r.setValue("uhs", forHTTPHeaderField: "Content-Profile")
        }
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: r)
        let json = (try? JSONSerialization.jsonObject(with: data)) ?? [String: Any]()
        let status = (response as! HTTPURLResponse).statusCode
        if status == 401, token != nil { signOut() }
        if status >= 300 {
            let e = json as? [String: Any]
            throw APIError(errorDescription: (e?["msg"] ?? e?["message"] ?? e?["error_description"]) as? String ?? "Error \(status)")
        }
        return json
    }

    func rows(_ path: String, body: [String: Any]? = nil, uhs: Bool = false) async throws -> [Item] {
        (try await call(path, body: body, uhs: uhs) as? [[String: Any]] ?? []).map { Item(data: $0) }
    }

    func signIn(email: String, password: String, isNew: Bool) async throws {
        let path = isNew ? "/auth/v1/signup" : "/auth/v1/token?grant_type=password"
        let json = try await call(path, body: ["email": email, "password": password]) as? [String: Any]
        guard let t = json?["access_token"] as? String, let user = json?["user"] as? [String: Any],
              let id = user["id"] as? String else {
            throw APIError(errorDescription: "Check your email to confirm, then sign in.")
        }
        token = t
        try await loadProfile(id)
        userID = id
    }

    func loadProfile(_ id: String) async throws {
        profile = try await rows("/rest/v1/profile?id=eq.\(id)").first
    }

    func signOut() {
        token = nil
        userID = nil
        profile = nil
    }
}
