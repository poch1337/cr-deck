import Foundation


enum Shared {
    static let group = "group.com.crtracker.shared"
    static let modes = ["Кубки", "Рейтинговые бои", "Испытания"]

    struct Card: Codable { var name: String; var elixir: Int?; var evo: Bool?; var icon: String?; var hero: Bool? = nil; var alt: [String]? = nil }
    struct State: Codable { var status: String; var name = ""; var clan = ""; var cards: [Card] = []; var verified: Bool? = nil }
    struct Settings: Codable { var apiKey = ""; var mode = 0; var cookie: String?; var cookieTime: Double? }
    /// Один и тот же User-Agent для окна проверки Cloudflare и для запросов из расширения
    static let webUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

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
        if let p = pick, let c = cards(p) { return c.enumerated().map { card($0.element, slot: $0.offset) } }
        let pl = try await get("/players/\(enc(tag))", key: key) as? [String: Any]
        return ((pl?["currentDeck"] as? [[String: Any]]) ?? []).enumerated().map { card($0.element, slot: $0.offset) }
    }

    /// Запасная картинка с CDN RoyaleAPI (на случай, если родная не загрузилась)
    static func cdnURL(_ name: String, form: Int) -> String {
        var slug = name.lowercased()
        slug = slug.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: "'", with: "")
        slug = slug.replacingOccurrences(of: " ", with: "-")
        let suffix = form == 1 ? "-ev1" : (form == 2 ? "-hero" : "")
        return "https://cdn.royaleapi.com/static/img/cards-150/" + slug + suffix + ".png"
    }

    /// Карта из ответа API. evolutionLevel — битовая маска: 1 = эволюция, 2 = герой, 3 = обе формы открыты.
    static func card(_ c: [String: Any], slot: Int = -1) -> Shared.Card {
        let lvl = c["evolutionLevel"] as? Int ?? 0
        var form = 0                                   // 0 обычная, 1 эволюция, 2 герой
        if lvl == 1 {
            form = 1
        } else if lvl == 2 {
            form = 2
        } else if lvl >= 3 {
            form = (slot == 1) ? 2 : 1                 // обе формы открыты: второй слот — герой, остальные — эволюция
        }
        var urls: [String: String] = [:]
        if let raw = c["iconUrls"] as? [String: Any] {
            for (k, v) in raw {
                if let u = v as? String { urls[k] = u }
            }
        }
        let name = c["name"] as? String ?? "?"
        var list: [String] = []
        func add(_ u: String?) {
            if let u, !u.isEmpty, !list.contains(u) { list.append(u) }
        }
        if form == 2 {
            add(urls["heroMedium"])
            add(urls["medium"])
        } else if form == 1 {
            add(urls["evolutionMedium"])
            add(urls["medium"])
        } else {
            add(urls["medium"])
        }
        add(cdnURL(name, form: form))
        return Shared.Card(name: name, elixir: c["elixirCost"] as? Int, evo: form == 1,
                           icon: list.first, hero: form == 2, alt: Array(list.dropFirst()))
    }

    /// Лучшее расстояние между двумя наборами вариантов прочтения; -1, если сравнивать нечего
    static func bestDist2(_ a: [String], _ b: [String]) -> Double {
        var best = -1.0
        for x in a {
            let d = bestDist(x, b)
            if d >= 0 && (best < 0 || d < best) { best = d }
        }
        return best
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

    /// Кавычки и апострофы как в игре (“B”, ’), а не прямые
    static func curly(_ t: String) -> String {
        var out = ""
        var open = true
        for ch in t {
            if ch == "\"" {
                out.append(open ? "“" : "”")
                open.toggle()
            } else if ch == "'" {
                out.append("’")
            } else {
                out.append(ch)
            }
        }
        return out
    }

    /// Запросы для поиска клана по названию: куски без спецсимволов, варианты с ошибками, «s s s s»
    static func makeQueries(_ texts: [String]) -> [String] {
        var base: [String] = []
        var vars: [String] = []
        var spaced: [String] = []
        for t in texts {
            base.append(t)
            let cu = curly(t)
            if cu != t { base.append(cu) }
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
        return Array(out.prefix(8))
    }

    /// Запрос к API с повтором при перегрузке (429/503/504)
    static func getRetry(_ path: String, key: String) async throws -> Any {
        var attempt = 0
        while true {
            do {
                return try await get(path, key: key)
            } catch {
                let c = (error as NSError).code
                if (c == 429 || c == 503 || c == 504) && attempt < 2 {
                    attempt += 1
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    continue
                }
                throw error
            }
        }
    }

    /// Находит кланы, похожие на прочитанное название (все запросы идут одновременно)
    static func findClans(texts: [String], key: String) async throws -> [(tag: String, d: Double)] {
        let queries = makeQueries(texts)
        let results: [(Int, [[String]])] = await withTaskGroup(of: (Int, [[String]]).self) { g -> [(Int, [[String]])] in
            for q in queries {
                g.addTask { () -> (Int, [[String]]) in
                    do {
                        let r = try await CR.getRetry("/clans?name=\(CR.enc(q))&limit=50", key: key)
                        var out: [[String]] = []
                        if let dict = r as? [String: Any], let items = dict["items"] as? [[String: Any]] {
                            for c in items {
                                if let t = c["tag"] as? String, let n = c["name"] as? String { out.append([t, n]) }
                            }
                        }
                        return (200, out)
                    } catch {
                        return ((error as NSError).code, [])
                    }
                }
            }
            var all: [(Int, [[String]])] = []
            for await x in g { all.append(x) }
            return all
        }
        if results.contains(where: { $0.0 == 403 }) { throw NSError(domain: "CR", code: 403) }
        var best: [String: Double] = [:]
        var limited = false
        for r in results {
            if r.0 == 429 { limited = true }
            for c in r.1 {
                var d = bestDist(c[1], texts)
                if d < 0 { d = 0.3 }
                if best[c[0]] == nil || d < best[c[0]]! { best[c[0]] = d }
            }
        }
        if best.isEmpty && limited { throw NSError(domain: "CR", code: 429) }
        let ranked = best.filter { $0.value <= 0.5 }.sorted { $0.value < $1.value }
        return ranked.prefix(30).map { (tag: $0.key, d: $0.value) }
    }

    /// Участники клана: [тег, ник, кубки]; nil — не удалось получить
    static func members(of tag: String, key: String) async -> [[String]]? {
        guard let r = (try? await getRetry("/clans/\(enc(tag))/members", key: key)) as? [String: Any],
              let its = r["items"] as? [[String: Any]] else { return nil }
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

    /// Официальный API: клан по названию, затем участник по нику и кубкам
    static func findPlayer(names: [String], clans: [String], trophies: Int?, key: String) async throws -> Found {
        let found = try await findClans(texts: clans, key: key)
        let clanList = Array(found.filter { $0.d <= 0.4 }.prefix(16))
        if clanList.isEmpty { return Found(tag: nil, info: "клан по названию не найден") }
        let nameless = names.allSatisfy { skel($0).isEmpty }   // ник не прочитан (эмодзи и т.п.)
        var idx = 0
        var failed = 0
        while idx < clanList.count {
            let batch = Array(clanList[idx..<min(idx + 4, clanList.count)])
            idx += 4
            let results: [[[String]]?] = await withTaskGroup(of: [[String]]?.self) { g -> [[[String]]?] in
                for c in batch {
                    let t = c.tag
                    g.addTask { () -> [[String]]? in await CR.members(of: t, key: key) }
                }
                var out: [[[String]]?] = []
                for await x in g { out.append(x) }
                return out
            }
            var all: [[String]] = []
            for r in results {
                if let r { all += r } else { failed += 1 }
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
        var info = "кланов проверено: \(clanList.count), игрока в них нет"
        if failed > 0 { info += ", ошибок сети: \(failed)" }
        return Found(tag: nil, info: info)
    }

    // MARK: Поиск через сайт RoyaleAPI (в том числе игроков без клана)

    static func cleanQuery(_ s: String) -> String {
        var chars = Array(s)
        while let f = chars.first, !(f.isLetter || f.isNumber) { chars.removeFirst() }
        while let l = chars.last, !(l.isLetter || l.isNumber) { chars.removeLast() }
        return String(chars)
    }

    struct Ranked { var hit: WebHit; var s: Double }

    /// Подходящие результаты поиска, лучшие первыми
    static func rankHits(_ hits: [WebHit], names: [String], clans: [String]) -> [WebHit] {
        var list: [Ranked] = []
        for h in hits {
            let d = bestDist(h.name, names)
            if d < 0 || d > 0.35 { continue }
            var s = d
            if clans.isEmpty {
                s += h.clan.isEmpty ? -0.2 : 0.2
            } else {
                let cd = bestDist(h.clan, clans)
                s += cd >= 0 ? 0.5 * cd : 0.3
            }
            list.append(Ranked(hit: h, s: s))
        }
        list.sort { $0.s < $1.s }
        return list.prefix(6).map { $0.hit }
    }

    /// Сверяет найденного на сайте игрока с официальным API (ник и кубки)
    static func verify(_ tag: String, names: [String], trophies: Int?, key: String) async -> Bool {
        guard let p = (try? await getRetry("/players/\(enc("#" + tag))", key: key)) as? [String: Any] else { return false }
        let nm = p["name"] as? String ?? ""
        let d = bestDist(nm, names)
        if d < 0 || d > 0.35 { return false }
        if let t = trophies, let pt = p["trophies"] as? Int, abs(pt - t) > 100 { return false }
        return true
    }

    static func findViaWeb(names: [String], clans: [String], trophies: Int?, cookie: String, key: String) async -> Found {
        var queries: [String] = []
        for n in names {
            let t = cleanQuery(n)
            if t.count >= 2 && !queries.contains(t) { queries.append(t) }
        }
        if queries.isEmpty { return Found(tag: nil, info: "сайт: нечего искать") }
        var info = "сайт: совпадений нет"
        for q in queries.prefix(3) {
            var html = ""
            do {
                html = try await Web.get("/player/" + enc(q), cookie: cookie)
            } catch {
                let c = (error as NSError).code
                return Found(tag: nil, info: c == 403 ? "Cloudflare: пройди проверку в приложении заново" : "сайт недоступен (\(c))")
            }
            let hits = Web.parse(html)
            if hits.isEmpty { info = "сайт: в ответе нет игроков"; continue }
            for h in rankHits(hits, names: names, clans: clans) {
                if await verify(h.tag, names: names, trophies: trophies, key: key) {
                    return Found(tag: "#" + h.tag, info: "")
                }
            }
        }
        return Found(tag: nil, info: info)
    }
}

struct WebHit { var tag: String; var name: String; var clan: String }

enum Web {
    static func get(_ path: String, cookie: String) async throws -> String {
        guard let url = URL(string: "https://royaleapi.com" + path) else { throw NSError(domain: "Web", code: 0) }
        var r = URLRequest(url: url)
        r.httpShouldHandleCookies = false
        r.timeoutInterval = 12
        r.setValue(Shared.webUA, forHTTPHeaderField: "User-Agent")
        r.setValue(cookie, forHTTPHeaderField: "Cookie")
        r.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        r.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        let (d, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let html = String(decoding: d, as: UTF8.self)
        if code == 403 || code == 503 || html.contains("Just a moment") { throw NSError(domain: "CF", code: 403) }
        guard code == 200 else { throw NSError(domain: "Web", code: code) }
        return html
    }

    /// Работает ли сейчас доступ к сайту с сохранённой проверкой
    static func alive() async -> Bool {
        let ck = Shared.loadSettings().cookie ?? ""
        guard let html = try? await get("/player/Test", cookie: ck) else { return false }
        return !parse(html).isEmpty
    }

    /// Убирает теги и расшифровывает &quot; &#x1F480; и т.п.
    static func strip(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let named = ["&quot;": "\"", "&#39;": "'", "&apos;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " ", "&amp;": "&"]
        for (k, v) in named { t = t.replacingOccurrences(of: k, with: v) }
        if let re = try? NSRegularExpression(pattern: "&#(x?)([0-9A-Fa-f]+);") {
            let ns = t as NSString
            var out = ""
            var last = 0
            for m in re.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let isHex = ns.substring(with: m.range(at: 1)) == "x"
                let num = ns.substring(with: m.range(at: 2))
                if let v = UInt32(num, radix: isHex ? 16 : 10), let u = Unicode.Scalar(v) { out.unicodeScalars.append(u) }
                last = m.range.location + m.range.length
            }
            out += ns.substring(from: last)
            t = out
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Разбирает страницу результатов: игроки (/player/ТЕГ) и их кланы (/clan/ТЕГ) по порядку на странице
    static func parse(_ html: String) -> [WebHit] {
        let pat = "href=\"/(player|clan)/([0-9A-Z]{3,12})[^\"]*\"[^>]*>([\\s\\S]*?)</a>"
        guard let re = try? NSRegularExpression(pattern: pat) else { return [] }
        let ns = html as NSString
        var hits: [WebHit] = []
        for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let kind = ns.substring(with: m.range(at: 1))
            let tag = ns.substring(with: m.range(at: 2))
            var text = strip(ns.substring(with: m.range(at: 3)))
            text = text.replacingOccurrences(of: "\\s*#[0-9A-Z]{3,12}\\s*$", with: "", options: .regularExpression)
            if text.isEmpty || text.hasPrefix("#") { continue }
            if kind == "player" {
                if !hits.contains(where: { $0.tag == tag }) {
                    hits.append(WebHit(tag: tag, name: text, clan: ""))
                }
            } else if let i = hits.indices.last, hits[i].clan.isEmpty {
                hits[i].clan = text
            }
        }
        return hits
    }
}
