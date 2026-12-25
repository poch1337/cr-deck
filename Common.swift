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

    // MARK: Сопоставление игрока (любые языки, эмодзи, ошибки распознавания)

    /// Буквы и цифры любых алфавитов в нижнем регистре без диакритики. Эмодзи и знаки отбрасываются.
    static func fold(_ s: String) -> String {
        let f = s.decomposedStringWithCompatibilityMapping
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        var out = ""
        for u in f.unicodeScalars where CharacterSet.alphanumerics.contains(u) {
            out.unicodeScalars.append(u)
        }
        return out
    }

    /// Похожие символы, которые распознавание путает (кириллица/латиница, O/0, I/l/1, S/5, B/8, Z/2)
    static let lookalike: [Character: Character] = [
        "а": "a", "в": "b", "е": "e", "ё": "e", "к": "k", "м": "m", "н": "h", "о": "o", "р": "p",
        "с": "c", "т": "t", "у": "y", "х": "x", "і": "i", "ѕ": "s", "ј": "j",
        "0": "o", "1": "l", "i": "l", "ı": "l", "5": "s", "8": "b", "2": "z"
    ]

    /// «Скелет» строки: похожие символы считаются одинаковыми
    static func skel(_ s: String) -> String {
        var out = ""
        for ch in fold(s) { out.append(lookalike[ch] ?? ch) }
        return out.replacingOccurrences(of: "rn", with: "m")
    }

    /// 0 = одинаково, 1 = ничего общего, -1 = сравнивать нечего (одни эмодзи/символы)
    static func nameDist(_ a: String, _ b: String) -> Double {
        let x = skel(a), y = skel(b)
        if x.isEmpty || y.isEmpty { return -1 }
        return Double(lev(x, y)) / Double(max(x.count, y.count))
    }

    /// Лучшее (наименьшее) расстояние до любого из вариантов прочтения; -1, если сравнивать нечего
    static func bestDist(_ a: String, _ options: [String]) -> Double {
        var best = -1.0
        for o in options {
            let d = nameDist(a, o)
            if d >= 0 && (best < 0 || d < best) { best = d }
        }
        return best
    }

    /// Строка с одной типичной ошибкой распознавания (O↔0, I/l↔1, S↔5, B↔8)
    static func variants(_ s: String) -> [String] {
        let swaps: [Character: [Character]] = [
            "O": ["0"], "0": ["O"], "I": ["l", "1"], "l": ["I", "1"], "1": ["l", "I"],
            "S": ["5"], "5": ["S"], "B": ["8"], "8": ["B"]
        ]
        let chars = Array(s)
        var out: [String] = []
        for i in 0..<chars.count {
            guard let alts = swaps[chars[i]] else { continue }
            for a in alts {
                var c = chars
                c[i] = a
                out.append(String(c))
            }
        }
        return Array(out.prefix(6))
    }

    /// Запросы для поиска клана по названию: куски без спецсимволов, варианты с ошибками, «s s s s»
    static func makeQueries(_ texts: [String]) -> [String] {
        var base: [String] = []
        var vars: [String] = []
        var spaced: [String] = []
        for t in texts {
            var segs: [String] = []
            var cur = ""
            for ch in t {
                if ch.isLetter || ch.isNumber || ch == " " {
                    cur.append(ch)
                } else {
                    segs.append(cur)
                    cur = ""
                }
            }
            segs.append(cur)
            let trimmed = segs.map { $0.trimmingCharacters(in: .whitespaces) }
            let ordered = trimmed.sorted { $0.count > $1.count }
            for seg in ordered.prefix(2) {
                base.append(seg)
                if seg.count >= 5 { vars += variants(seg) }
            }
            let compact = t.filter { $0.isLetter || $0.isNumber }
            if !t.contains(" ") && compact.count >= 3 && compact.count <= 8 {
                spaced.append(compact.map { String($0) }.joined(separator: " "))
                spaced.append(compact.prefix(3).map { String($0) }.joined(separator: " "))
            }
        }
        var out: [String] = []
        for q in base + vars + spaced {
            let t = q.trimmingCharacters(in: .whitespaces)
            if t.count >= 3 && !out.contains(t) { out.append(t) }
        }
        return Array(out.prefix(10))
    }

    /// Находит кланы, похожие на прочитанное название (может быть много кланов с одним именем)
    static func findClans(texts: [String], key: String) async throws -> [(tag: String, d: Double)] {
        var best: [String: Double] = [:]
        for q in makeQueries(texts) {
            var items: [[String: Any]] = []
            do {
                let r = try await get("/clans?name=\(enc(q))&limit=50", key: key) as? [String: Any]
                items = (r?["items"] as? [[String: Any]]) ?? []
            } catch {
                let c = (error as NSError).code
                if c == 403 || c == 429 { throw error }
                continue
            }
            for c in items {
                guard let tag = c["tag"] as? String, let nm = c["name"] as? String else { continue }
                var d = bestDist(nm, texts)
                if d < 0 { d = 0.3 }
                if best[tag] == nil || d < best[tag]! { best[tag] = d }
            }
            let good = best.values.filter { $0 <= 0.12 }.count
            if good >= 1 { break }
        }
        let ranked = best.filter { $0.value <= 0.5 }.sorted { $0.value < $1.value }
        return ranked.prefix(30).map { (tag: $0.key, d: $0.value) }
    }

    /// Участники клана: [тег, ник, кубки]
    static func members(of tag: String, key: String) async -> [[String]] {
        guard let r = (try? await get("/clans/\(enc(tag))/members", key: key)) as? [String: Any],
              let its = r["items"] as? [[String: Any]] else { return [] }
        var out: [[String]] = []
        for m in its {
            if let t = m["tag"] as? String, let n = m["name"] as? String {
                out.append([t, n, String(m["trophies"] as? Int ?? -1)])
            }
        }
        return out
    }

    /// Чем меньше, тем лучше подходит участник; nil — сравнивать нечего
    static func score(_ m: [String], names: [String], trophies: Int?) -> Double? {
        let mt = Int(m[2]) ?? -1
        let d = bestDist(m[1], names)
        if d < 0 { return nil }
        var s = d
        if let t = trophies {
            if abs(mt - t) <= 40 { s -= 0.1 } else { s += 0.3 }
        }
        return s
    }

    struct Found { var tag: String?; var info: String }

    /// Ищет игрока: клан по названию, затем участника по нику и кубкам
    static func findPlayer(names: [String], clans: [String], trophies: Int?, key: String) async throws -> Found {
        let clanList = try await findClans(texts: clans, key: key)
        if clanList.isEmpty { return Found(tag: nil, info: "такой клан не найден") }
        let nameless = names.allSatisfy { skel($0).isEmpty }   // ник не прочитан (эмодзи и т.п.)
        var idx = 0
        while idx < clanList.count {
            let batch = Array(clanList[idx..<min(idx + 8, clanList.count)])
            idx += 8
            let all: [[String]] = await withTaskGroup(of: [[String]].self) { g -> [[String]] in
                for c in batch {
                    let t = c.tag
                    g.addTask { () -> [[String]] in await CR.members(of: t, key: key) }
                }
                var out: [[String]] = []
                for await x in g { out += x }
                return out
            }
            var best: (tag: String, s: Double)? = nil
            var hits: [String] = []
            for m in all {
                if nameless {
                    let mt = Int(m[2]) ?? -1
                    if let t = trophies, abs(mt - t) <= 40 { hits.append(m[0]) }
                    continue
                }
                guard let s = score(m, names: names, trophies: trophies) else { continue }
                if best == nil || s < best!.s { best = (m[0], s) }
            }
            if nameless {
                if hits.count == 1 { return Found(tag: hits[0], info: "") }
            } else if let b = best, b.s <= 0.35 {
                return Found(tag: b.tag, info: "")
            }
        }
        return Found(tag: nil, info: "проверено кланов: \(clanList.count), игрока в них нет")
    }
}
