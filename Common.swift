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

    // MARK: - Нормализация имён (любые языки, иероглифы, эмодзи, похожие буквы)

    private static let fold: [Unicode.Scalar: Unicode.Scalar] = {
        // кириллица -> похожая латиница, плюс частые путаницы шрифта игры
        let pairs = ["аa", "вb", "еe", "ёe", "кk", "мm", "нh", "оo", "рp", "сc", "тt", "уy", "хx", "іl", "il", "0o", "1l", "5s"]
        var m: [Unicode.Scalar: Unicode.Scalar] = [:]
        for t in pairs { let u = Array(t.unicodeScalars); m[u[0]] = u[1] }
        return m
    }()

    /// Остаются только буквы и цифры любых алфавитов. Эмодзи и знаки отбрасываются.
    static func skeleton(_ s: String) -> String {
        let f = s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        var out = String.UnicodeScalarView()
        for u in f.unicodeScalars where CharacterSet.letters.contains(u) || CharacterSet.decimalDigits.contains(u) {
            out.append(fold[u] ?? u)
        }
        return String(out)
    }
    static func dist(_ a: String, _ b: String) -> Double {
        if a.isEmpty || b.isEmpty { return 0.5 }
        return Double(lev(a, b)) / Double(max(a.count, b.count))
    }

    struct Match { var tag: String; var name: String; var clan: String; var verified: Bool? }

    private static func clansFor(_ q: String, key: String) async -> ([[String]], Int) {
        do {
            let r = try await get("/clans?name=\(enc(q))&limit=25", key: key) as? [String: Any]
            let items = (r?["items"] as? [[String: Any]]) ?? []
            return (items.compactMap { c in
                guard let t = c["tag"] as? String, let n = c["name"] as? String else { return nil }
                return [t, n] }, 0)
        } catch { return ([], (error as NSError).code) }
    }
    private static func membersOf(_ tag: String, key: String) async -> [[String]] {
        guard let r = (try? await get("/clans/\(enc(tag))/members", key: key)) as? [String: Any],
              let its = r["items"] as? [[String: Any]] else { return [] }
        return its.compactMap { m in
            guard let t = m["tag"] as? String, let n = m["name"] as? String else { return nil }
            return [t, n, String(m["trophies"] as? Int ?? -1)]
        }
    }

    /// Ищем клан (с запасом на ошибки распознавания), потом игрока по имени И по кубкам с экрана.
    static func identify(name: String, clan: String, trophies: Int?, key: String) async throws -> Match? {
        var queries = [clan.trimmingCharacters(in: .whitespaces)]
        if let w = clan.split(separator: " ").map(String.init).filter({ $0.count >= 3 }).max(by: { $0.count < $1.count }) { queries.append(w) }
        if clan.count >= 5 { queries.append(String(clan.prefix(4))) }
        queries = Array(Set(queries.filter { $0.count >= 3 }))

        var found: [[String]] = []
        var errCode = 0
        await withTaskGroup(of: ([[String]], Int).self) { g in
            for q in queries { g.addTask { await CR.clansFor(q, key: key) } }
            for await (part, code) in g { found += part; if code != 0 { errCode = code } }
        }
        if found.isEmpty && errCode != 0 { throw NSError(domain: "CR", code: errCode) }

        let cs = skeleton(clan), ns0 = skeleton(name)
        var seen = Set<String>()
        let ranked = found.filter { seen.insert($0[0]).inserted }
            .map { ($0, dist(skeleton($0[1]), cs)) }
            .filter { $0.1 <= 0.5 }.sorted { $0.1 < $1.1 }.prefix(6)

        var lists: [(clan: [String], cd: Double, members: [[String]])] = []
        await withTaskGroup(of: (Int, [[String]]).self) { g in
            for (i, c) in ranked.enumerated() { g.addTask { (i, await CR.membersOf(c.0[0], key: key)) } }
            for await (i, m) in g { lists.append((ranked[ranked.startIndex + i].0, ranked[ranked.startIndex + i].1, m)) }
        }

        var best: (m: Match, score: Double)? = nil
        for l in lists {
            for m in l.members {
                let sk = skeleton(m[1])
                let ns = dist(sk, ns0)
                let mt = Int(m[2]) ?? -1
                let td: Int? = (trophies != nil && mt >= 0) ? abs(mt - trophies!) : nil
                let nameEmpty = ns0.isEmpty || sk.isEmpty   // имя из одних эмодзи: опираемся на кубки
                let ok = (!nameEmpty && ns <= 0.4) || (nameEmpty && (td ?? 99999) <= 150)
                guard ok else { continue }
                var total = ns + l.cd * 0.3
                if let td { total += min(Double(td) / 400, 1) * 0.5 }
                if best == nil || total < best!.score {
                    best = (Match(tag: m[0], name: m[1], clan: l.clan[1], verified: td.map { $0 <= 100 }), total)
                }
            }
        }
        return best?.m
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
