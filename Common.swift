import Foundation


enum Shared {
    static let group = "group.com.crtracker.shared"
    static let modes = ["Кубки", "Рейтинговые бои", "Испытания"]

    struct Card: Codable { var name: String; var elixir: Int?; var evo: Bool?; var icon: String? }
    struct State: Codable { var status: String; var name = ""; var clan = ""; var cards: [Card] = []; var verified: Bool? = nil }
    struct Settings: Codable { var apiKey = ""; var mode = 0 }

    // SideStore/AltStore могут переименовать группу, поэтому перебираем варианты
    static var dir: URL? {
        var ids = [group]
        if let a = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] { ids = a + ids }
        // AltStore дописывает ID команды в конец: group.…shared.TEAMID
        if let team = Bundle.main.bundleIdentifier?.split(separator: ".").last { ids.append("\(group).\(team)") }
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

    // MARK: Сопоставление игрока: любые языки, эмодзи, ошибки распознавания

    /// Оставляет только буквы и цифры любых алфавитов (эмодзи и символы отбрасываются)
    static func fold(_ s: String) -> String {
        let f = s.decomposedStringWithCompatibilityMapping
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        var out = ""
        out.unicodeScalars.append(contentsOf: f.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
        return out
    }

    /// 0 = одинаково, 1 = ничего общего, -1 = сравнивать нечего (одни эмодзи/символы)
    static func nameDist(_ a: String, _ b: String) -> Double {
        let x = fold(a), y = fold(b)
        if x.isEmpty || y.isEmpty { return -1 }
        return Double(lev(x, y)) / Double(max(x.count, y.count))
    }

    /// Ищет игрока в клане по нику (с запасом на ошибки) и по кубкам. Возвращает тег или nil.
    static func findPlayer(names: [String], clan: String, trophies: Int?, key: String) async throws -> String? {
        let cf = fold(clan)
        var found: [[String: Any]] = []
        for q in [clan, cf, String(cf.prefix(5))] where q.count >= 3 {
            do {
                let r = try await get("/clans?name=\(enc(q))&limit=15", key: key) as? [String: Any]
                found = (r?["items"] as? [[String: Any]]) ?? []
            } catch {
                let c = (error as NSError).code
                if c == 403 || c == 429 { throw error }
            }
            if !found.isEmpty { break }
        }
        let ranked = found.compactMap { c -> (tag: String, d: Double)? in
            guard let tag = c["tag"] as? String, let nm = c["name"] as? String else { return nil }
            let d = nameDist(nm, clan)
            return (tag: tag, d: d < 0 ? 0.3 : d)
        }.filter { $0.d <= 0.45 }.sorted { $0.d < $1.d }.prefix(6)

        let tags = ranked.map { $0.tag }
        let all: [[String]] = await withTaskGroup(of: [[String]].self) { g -> [[String]] in
            for t in tags {
                g.addTask { () -> [[String]] in
                    guard let r = (try? await CR.get("/clans/\(CR.enc(t))/members", key: key)) as? [String: Any],
                          let its = r["items"] as? [[String: Any]] else { return [] }
                    return its.compactMap { m -> [String]? in
                        guard let tag = m["tag"] as? String, let nm = m["name"] as? String else { return nil }
                        return [tag, nm, String(m["trophies"] as? Int ?? -1)]
                    }
                }
            }
            var out: [[String]] = []
            for await x in g { out += x }
            return out
        }

        let nameless = names.allSatisfy { fold($0).isEmpty }   // ник не прочитан (эмодзи и т.п.)
        var unknownHits: [String] = []
        var best: (tag: String, s: Double)? = nil
        for m in all {
            let mt = Int(m[2]) ?? -1
            let tOK: Bool? = trophies.map { abs(mt - $0) <= 40 }
            if nameless {
                if tOK == true { unknownHits.append(m[0]) }
                continue
            }
            var d = -1.0
            for n in names { let x = nameDist(m[1], n); if x >= 0 { d = d < 0 ? x : min(d, x) } }
            if d < 0 { continue }
            var sc = d
            if tOK == false { sc += 0.3 } else if tOK == true { sc -= 0.1 }
            if best == nil || sc < best!.s { best = (m[0], sc) }
        }
        if nameless { return unknownHits.count == 1 ? unknownHits[0] : nil }
        if let b = best, b.s <= 0.35 { return b.tag }
        return nil
    }
}
