import Foundation


enum Shared {
    static let group = "group.com.crtracker.shared"
    static let modes = ["Кубки", "Рейтинговые бои", "Испытания"]

    struct Card: Codable { var name: String; var elixir: Int?; var evo: Bool?; var icon: String? }
    struct State: Codable { var status: String; var name = ""; var clan = ""; var cards: [Card] = [] }
    struct Settings: Codable { var apiKey = ""; var mode = 0 }

    // SideStore/AltStore могут переименовать группу, поэтому перебираем варианты
    static var dir: URL? {
        var ids = [group]
        if let a = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] { ids = a + ids }
        for id in ids {
            if let u = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) { return u }
        }
        return nil
    }
    private static func read<T: Decodable>(_ f: String, _ t: T.Type) -> T? {
        guard let u = dir?.appendingPathComponent(f), let d = try? Data(contentsOf: u) else { return nil }
        return try? JSONDecoder().decode(t, from: d)
    }
    private static func write<T: Encodable>(_ f: String, _ v: T) {
        guard let u = dir?.appendingPathComponent(f), let d = try? JSONEncoder().encode(v) else { return }
        try? d.write(to: u, options: .atomic)
    }
    static func save(_ s: State) { write("state.json", s) }
    static func load() -> State {
        read("state.json", State.self) ?? State(status: dir == nil ? "Нет доступа к App Group" : "Жду начала записи…")
    }
    static func saveSettings(_ s: Settings) { write("settings.json", s) }
    static func loadSettings() -> Settings { read("settings.json", Settings.self) ?? Settings() }
}


// Клиент Clash Royale API через прокси RoyaleAPI (в ключе должен быть разрешён IP 45.79.218.79)
enum CR {
    static let base = "https://proxy.royaleapi.dev/v1"
    static func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s }

    static func get(_ path: String, key: String) async throws -> Any {
        var r = URLRequest(url: URL(string: base + path)!)
        r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        let (d, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw NSError(domain: "CR", code: code) }
        return try JSONSerialization.jsonObject(with: d)
    }

    static func norm(_ s: String) -> String { s.lowercased().split(separator: " ").joined(separator: " ") }
    static func lev(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count { cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)) }
            prev = cur
        }
        return prev[b.count]
    }

    /// Клан -> участники -> ближайший по нику (допускаем ошибки распознавания)
    static func findTag(name: String, clan: String, key: String) async throws -> String? {
        let found = try await get("/clans?name=\(enc(clan))&limit=10", key: key) as? [String: Any]
        let items = (found?["items"] as? [[String: Any]]) ?? []
        let exact = items.filter { norm($0["name"] as? String ?? "") == norm(clan) }
        let tags = (exact.isEmpty ? items : exact).prefix(8).compactMap { $0["tag"] as? String }
        let n = norm(name)
        var best: (tag: String, d: Int)? = nil
        await withTaskGroup(of: [[String]].self) { g in
            for tag in tags {
                g.addTask {
                    guard let r = (try? await CR.get("/clans/\(CR.enc(tag))/members", key: key)) as? [String: Any],
                          let its = r["items"] as? [[String: Any]] else { return [] }
                    return its.compactMap { m in
                        guard let t = m["tag"] as? String, let nm = m["name"] as? String else { return nil }
                        return [t, nm]
                    }
                }
            }
            for await members in g {
                for m in members {
                    let d = CR.lev(CR.norm(m[1]), n)
                    if best == nil || d < best!.d { best = (m[0], d) }
                }
            }
        }
        guard let b = best, b.d <= (n.count >= 5 ? 2 : 0) else { return nil }
        return b.tag
    }

    static func deck(tag: String, mode: Int, key: String) async throws -> [Shared.Card] {
        let log = (try await get("/players/\(enc(tag))/battlelog", key: key) as? [[String: Any]]) ?? []
        let types: [[String]] = [["PvP"], ["pathOfLegend"], ["challenge", "tournament"]]
        func cards(_ b: [String: Any]) -> [[String: Any]]? {
            ((b["team"] as? [[String: Any]])?.first?["cards"]) as? [[String: Any]]
        }
        let pick = log.first(where: { types[mode].contains($0["type"] as? String ?? "") && cards($0)?.count == 8 })
            ?? log.first(where: { cards($0)?.count == 8 })
        if let p = pick, let c = cards(p) { return c.map(card) }
        let pl = try await get("/players/\(enc(tag))", key: key) as? [String: Any]
        return ((pl?["currentDeck"] as? [[String: Any]]) ?? []).map(card)
    }

    static func card(_ c: [String: Any]) -> Shared.Card {
        let evo = (c["evolutionLevel"] as? Int ?? 0) > 0
        let icons = c["iconUrls"] as? [String: String]
        return .init(name: c["name"] as? String ?? "?", elixir: c["elixirCost"] as? Int, evo: evo,
                     icon: evo ? (icons?["evolutionMedium"] ?? icons?["medium"]) : icons?["medium"])
    }
}
