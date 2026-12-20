import ReplayKit
import Vision

class SampleHandler: RPBroadcastSampleHandler {
    private var lastRun = Date.distantPast
    private var candidate = ""
    private var confirmed = ""

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        Shared.save(.init(status: "Запись идёт. Начни бой в Clash Royale"))
    }

    override func processSampleBuffer(_ sb: CMSampleBuffer, with type: RPSampleBufferType) {
        guard type == .video, Date().timeIntervalSince(lastRun) > 1.5,
              let px = CMSampleBufferGetImageBuffer(sb) else { return }
        lastRun = Date()

        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false
        // Левый верхний угол: ник и клан соперника (доли экрана, начало координат снизу слева)
        req.regionOfInterest = CGRect(x: 0.09, y: 0.885, width: 0.45, height: 0.065)
        try? VNImageRequestHandler(cvPixelBuffer: px, orientation: .up).perform([req])

        let lines = (req.results ?? [])
            .sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            .compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.count >= 2 else { return }
        let key = lines[0] + "|" + lines[1]

        // принимаем, только если дважды подряд прочитали одно и то же
        if key == candidate, key != confirmed {
            confirmed = key
            fetch(name: lines[0], clan: lines[1])
        }
        candidate = key
    }

    private func fetch(name: String, clan: String) {
        Shared.save(.init(status: "Ищу колоду…", name: name, clan: clan))
        Task {
            let set = Shared.loadSettings()
            do {
                guard let tag = try await CR.findTag(name: name, clan: clan, key: set.apiKey) else {
                    Shared.save(.init(status: "Не найден: \(name) / \(clan)", name: name, clan: clan)); return
                }
                let cards = try await CR.deck(tag: tag, mode: set.mode, key: set.apiKey)
                Shared.save(.init(status: cards.isEmpty ? "Колода пуста" : "", name: name, clan: clan, cards: cards))
            } catch {
                let code = (error as NSError).code
                Shared.save(.init(status: code == 403 ? "Ключ API отклонён" : "Ошибка сети (\(code))", name: name, clan: clan))
            }
        }
    }
}
