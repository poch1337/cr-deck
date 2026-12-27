import ReplayKit
import Vision

class SampleHandler: RPBroadcastSampleHandler {
    private let lock = NSLock()
    private var lastRun = Date.distantPast
    private var lastTry = Date.distantPast
    private var busy = false
    private var lastKey = ""
    private var doneKey = ""
    private var failKey = ""
    private var fails = 0
    private var vsName = ""
    private var vsTrophies = 0
    private var vsTime = Date.distantPast
    private var lastSeen = ""
    private var doneNames: [String] = []
    private var doneClans: [String] = []
    private var diffCount = 0

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        if Shared.dir == nil {
            finishBroadcastWithError(NSError(domain: "PochDeck", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Нет доступа к общей папке (App Group). ID: \(Bundle.main.bundleIdentifier ?? "?")"]))
            return
        }
        Shared.save(.init(status: "Запись идёт. Начни бой в Clash Royale"))
    }

    override func processSampleBuffer(_ sb: CMSampleBuffer, with type: RPSampleBufferType) {
        guard type == .video, let px = CMSampleBufferGetImageBuffer(sb) else { return }
        lock.lock()
        let wait = doneKey.isEmpty ? 0.4 : 1.0
        if Date().timeIntervalSince(lastRun) < wait { lock.unlock(); return }
        lastRun = Date()
        lock.unlock()

        // 1) Экран «VS»: ник и кубки соперника (слева в середине экрана) — доп. проверка
        let vsLines = readLines(px, CGRect(x: 0.08, y: 0.59, width: 0.47, height: 0.08)).map { $0[0] }
        if let name = vsLines.first(where: { number($0) == nil && CR.fold($0).count >= 2 }),
           let t = vsLines.compactMap({ number($0) }).first {
            lock.lock(); vsName = name; vsTrophies = t; vsTime = Date(); lock.unlock()
        }

        // 2) Бой: ник, клан и кубки в левом верхнем углу
        let roi = CGRect(x: 0.05, y: 0.85, width: 0.43, height: 0.09)   // начало левее: не режем первую букву
        let all = readLines(px, roi)
        let lines = all.map { $0[0] }

        lock.lock(); let done = doneKey; lock.unlock()
        if done.isEmpty {
            let seen = lines.isEmpty ? "-" : lines.joined(separator: " | ")
            if seen != lastSeen {
                lastSeen = seen
                Shared.save(.init(status: lines.isEmpty ? "Жду начала боя…" : "Вижу: " + seen))
            }
        }
        guard let name = lines.first else { return }

        var clan: String? = nil
        var clanIdx = -1
        var trophies: Int? = nil
        for i in 1..<min(lines.count, 3) {
            if let t = number(lines[i]) {
                trophies = t
            } else if clan == nil {
                clan = lines[i]
                clanIdx = i
            }
        }
        if let c = clan, isNoClan(c) { clan = nil; clanIdx = -1 }
        var nameAlts = all[0]
        var clanAlts = clanIdx >= 0 ? all[clanIdx] : []
        let key = CR.skel(name) + "|" + CR.skel(clan ?? "")   // не зависит от регистра и похожих символов

        lock.lock()
        // Тот же соперник, если ник (или клан) похож на уже найденного: мелкие сбои чтения колоду не сбрасывают
        var sameOpp = false
        if !doneKey.isEmpty {
            if key == doneKey {
                sameOpp = true
            } else {
                let dn = CR.bestDist2(nameAlts, doneNames)
                let dc = clanIdx >= 0 ? CR.bestDist2(clanAlts, doneClans) : -1.0
                if dn >= 0 {
                    sameOpp = dn <= 0.5 || (dc >= 0 && dc <= 0.2 && dn <= 0.75)
                } else if dc >= 0 {
                    sameOpp = dc <= 0.3
                } else {
                    sameOpp = true
                }
            }
            if sameOpp { diffCount = 0 } else { diffCount += 1 }
        }
        let stable = (key == lastKey)          // одно и то же дважды подряд
        lastKey = key
        let tried = (failKey == key) ? fails : 0
        let newOpp = doneKey.isEmpty || (!sameOpp && diffCount >= 3)   // новый бой: другой соперник несколько чтений подряд
        let need = stable && newOpp && key != doneKey && !busy && tried < 3 && Date().timeIntervalSince(lastTry) > 2.5
        if need { busy = true; lastTry = Date(); doneKey = ""; diffCount = 0 }
        let fresh = Date().timeIntervalSince(vsTime) < 25
        let vn = fresh ? vsName : ""
        let vt: Int? = fresh ? vsTrophies : nil
        lock.unlock()
        guard need else { return }

        // Второй проход только латиницей: у декоративных шрифтов так бывает точнее
        let lat = readLines(px, roi, languages: ["en-US"])
        if lat.count == all.count {
            for a in lat[0] where !nameAlts.contains(a) { nameAlts.append(a) }
            if clanIdx >= 0 {
                for a in lat[clanIdx] where !clanAlts.contains(a) { clanAlts.append(a) }
            }
        }

        lookup(key: key, name: name, nameAlts: nameAlts, clan: clan, clanAlts: clanAlts, trophies: vt ?? trophies, vsName: vn)
    }

    // MARK: распознавание текста (любые языки)
    /// Для каждой строки текста — до трёх вариантов прочтения (сверху вниз)
    private func readLines(_ px: CVPixelBuffer, _ roi: CGRect, languages: [String]? = nil) -> [[String]] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false
        if let l = languages {
            req.recognitionLanguages = l
        } else {
            req.automaticallyDetectsLanguage = true
        }
        req.regionOfInterest = roi
        try? VNImageRequestHandler(cvPixelBuffer: px, orientation: .up).perform([req])
        let obs = (req.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
        var out: [[String]] = []
        for o in obs {
            var alts: [String] = []
            for c in o.topCandidates(3) {
                let t = c.string.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty && !alts.contains(t) { alts.append(t) }
            }
            if !alts.isEmpty { out.append(alts) }
        }
        return out
    }

    /// Кубки: строка только из 3–6 цифр (без точек и запятых: «3.5?» — это название клана)
    private func number(_ s: String) -> Int? {
        let t = s.filter { $0 != " " }
        guard (3...6).contains(t.count), t.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(t)
    }

    /// Надпись «нет клана» на разных языках
    private func isNoClan(_ s: String) -> Bool {
        let f = CR.fold(s)
        let list = ["noclan", "безклана", "нетклана", "sinclan", "semcla", "senzaclan", "keinclan", "pasdeclan", "klanyok", "klansiz"]
        return list.contains(f)
    }

    // MARK: поиск колоды
    private func lookup(key: String, name: String, nameAlts: [String], clan: String?, clanAlts: [String], trophies: Int?, vsName: String) {
        Shared.save(.init(status: "Ищу колоду: \(name)…", name: name, clan: clan ?? ""))
        Task {
            let set = Shared.loadSettings()
            var status = ""
            var cards: [Shared.Card] = []
            var isFinal = false        // ответ окончательный, повторять не надо
            do {
                var names = nameAlts
                if !vsName.isEmpty { names.append(vsName) }
                var tag: String? = nil
                var info: [String] = []

                // 1) Сайт RoyaleAPI: быстро и работает даже для игроков без клана
                if let ck = set.cookie {
                    let w = await CR.findViaWeb(names: names, clans: clanAlts, trophies: trophies, cookie: ck, key: set.apiKey)
                    tag = w.tag
                    if tag == nil { info.append(w.info) }
                }
                // 2) Официальный API: клан по названию, потом игрок в клане
                if tag == nil, clan != nil {
                    let r = try await CR.findPlayer(names: names, clans: clanAlts, trophies: trophies, key: set.apiKey)
                    tag = r.tag
                    if tag == nil { info.append(r.info) }
                }
                // 3) Клана нет, но первая строка могла быть названием клана (ник из эмодзи)
                if tag == nil, clan == nil {
                    let d = vsName.isEmpty ? -1 : CR.nameDist(vsName, name)
                    if !(d >= 0 && d <= 0.35) {
                        let r = try await CR.findPlayer(names: [], clans: nameAlts, trophies: trophies, key: set.apiKey)
                        tag = r.tag
                    }
                }
                if tag == nil {
                    let why = info.joined(separator: "; ")
                    if let clan {
                        status = "Не найден: \(name) / \(clan) (\(why))"
                    } else if set.cookie == nil {
                        status = "Игрок без клана. Пройди проверку Cloudflare в приложении, чтобы искать таких"
                        isFinal = true
                    } else {
                        status = "Игрок без клана не найден (\(why))"
                    }
                }
                if let tag {
                    cards = try await CR.deck(tag: tag, mode: set.mode, key: set.apiKey)
                    if cards.isEmpty { status = "Колода пуста" }
                }
            } catch {
                let code = (error as NSError).code
                status = code == 403 ? "Ключ API отклонён" : code == 429 ? "Слишком много запросов, подожди" : "Ошибка сети (\(code))"
            }
            Shared.save(.init(status: status, name: name, clan: clan ?? "", cards: cards))
            finish(key: key, ok: !cards.isEmpty || isFinal, names: nameAlts + (vsName.isEmpty ? [] : [vsName]), clans: clanAlts)
        }
    }

    private func finish(key: String, ok: Bool, names: [String], clans: [String]) {
        lock.lock()
        busy = false
        if ok {
            doneKey = key
            doneNames = names
            doneClans = clans
            diffCount = 0
        } else if failKey == key {
            fails += 1
        } else {
            failKey = key
            fails = 1
        }
        lock.unlock()
    }
}
