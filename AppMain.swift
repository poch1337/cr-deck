import SwiftUI
import ReplayKit
import UIKit
import AVKit
import WebKit


@main
struct CRTrackerApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}

struct ContentView: View {
    @State private var key = Shared.loadSettings().apiKey
    @State private var mode = Shared.loadSettings().mode
    @State private var keyOK = false
    @State private var checking = false
    @State private var err = ""
    @State private var captured = UIScreen.main.isCaptured
    @State private var status = ""
    @State private var cfOK = false
    @State private var showWeb = false
    private let picker = PickerBox()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("Poch")
                            .font(.custom("SnellRoundhand-Black", size: 58))
                            .foregroundColor(Color(red: 1.0, green: 0.84, blue: 0.94))
                            .shadow(color: Color(red: 1.0, green: 0.15, blue: 0.65), radius: 2)
                            .shadow(color: Color(red: 1.0, green: 0.15, blue: 0.65), radius: 6)
                            .shadow(color: Color(red: 1.0, green: 0.15, blue: 0.65).opacity(0.8), radius: 14)
                        Text("Deck").font(.largeTitle.bold())
                    }
                    Text("сборка 13").font(.caption).foregroundColor(.secondary) }
                card {
                    if keyOK {
                        HStack {
                            Text("Проверка RoyaleAPI пройдена")
                            Spacer()
                            Image(systemName: "checkmark.circle.fill").foregroundColor(.green).font(.title)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Ключ API Clash Royale").font(.headline)
                            SecureField("Вставь ключ", text: $key).textFieldStyle(.roundedBorder)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                            if !err.isEmpty { Text(err).foregroundColor(.red).font(.footnote) }
                            Button(checking ? "Проверяю…" : "Проверить ключ") { check() }
                                .buttonStyle(.borderedProminent).disabled(key.isEmpty || checking)
                        }
                    }
                }
                card {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Поиск через сайт RoyaleAPI").font(.headline)
                            Spacer()
                            if cfOK { Image(systemName: "checkmark.circle.fill").foregroundColor(.green).font(.title) }
                        }
                        Text(cfOK ? "Проверка Cloudflare пройдена: ищем и игроков без клана."
                                  : "Нужна для игроков без клана и точного поиска. Открой проверку, дождись сайта и нажми «Готово».")
                            .font(.footnote).foregroundColor(.secondary)
                        Button(cfOK ? "Пройти заново" : "Открыть проверку") { showWeb = true }.buttonStyle(.bordered)
                    }
                }
                card {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Запуск помощника").font(.title3.bold())
                        step(1, "Включите трансляцию экрана", active: keyOK)
                        big(captured ? "Трансляция идёт" : "Включить трансляцию", "record.circle", on: keyOK && !captured) { picker.tap() }
                        Divider()
                        step(2, "Откройте окно колоды", active: captured)
                        PiPHost().frame(height: 120).background(Color.black).cornerRadius(10)
                        big("Открыть окно колоды", "rectangle.on.rectangle", on: captured) { PiPManager.shared.start() }
                    }
                }
                card {
                    HStack {
                        Text("Выберите режим")
                        Spacer()
                        Picker("", selection: $mode) {
                            ForEach(0..<Shared.modes.count, id: \.self) { Text(Shared.modes[$0]).tag($0) }
                        }.pickerStyle(.menu).onChange(of: mode) { _ in save() }
                    }
                }
                card { Text("Статус: " + status).font(.footnote).foregroundColor(.secondary) }
            }.padding()
        }
        .background(Color(.systemGroupedBackground))
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            let st = Shared.load()
            if captured && st.cards.isEmpty && st.status.hasPrefix("Жду начала") {
                status = "Запись идёт, но Poch Deck её не получает. Выбери в списке записи именно Poch Deck, а не «Фото»"
            } else {
                status = st.cards.isEmpty ? st.status : "\(st.name) · \(st.clan)"
            }
        }
        .background(PickerHost(box: picker).frame(width: 1, height: 1))
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
            captured = UIScreen.main.isCaptured
        }
        .sheet(isPresented: $showWeb) { WebCheck { ok in cfOK = ok; showWeb = false } }
        .onAppear {
            if !key.isEmpty { check() }
            Task {
                let ok = await Web.alive()
                if !ok {
                    var st = Shared.loadSettings()
                    st.cookie = nil
                    Shared.saveSettings(st)
                }
                await MainActor.run { cfOK = ok }
            }
        }
    }

    func save() {
        var st = Shared.loadSettings()
        st.apiKey = key
        st.mode = mode
        Shared.saveSettings(st)
    }

    func check() {
        checking = true; err = ""; save()
        let k = key
        Task {
            var ok = false
            do { _ = try await CR.get("/locations?limit=1", key: k); ok = true }
            catch { await MainActor.run { err = "Ключ не принят. Проверь токен и IP 45.79.218.79 в настройках ключа." } }
            await MainActor.run { keyOK = ok; checking = false }
        }
    }

    func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        c().padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.systemBackground)).cornerRadius(24)
    }
    func step(_ n: Int, _ t: String, active: Bool) -> some View {
        HStack {
            Text("\(n)").bold().foregroundColor(.white).frame(width: 34, height: 34)
                .background(Circle().fill(active ? Color.blue : Color.gray))
            Text(t).font(.headline).foregroundColor(active ? .primary : .gray)
        }
    }
    func big(_ t: String, _ icon: String, on: Bool, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Label(t, systemImage: icon).font(.title3).frame(maxWidth: .infinity).padding(.vertical, 16)
                .foregroundColor(on ? .white : .gray)
                .background(Capsule().fill(on ? Color(red: 0.18, green: 0.27, blue: 0.6) : Color(.systemGray5)))
        }.disabled(!on)
    }
}

/// Системная кнопка записи экрана: прячем и нажимаем из своей кнопки
final class PickerBox {
    let view = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    init() {
        // ID расширения берём из самого пакета: AltStore/SideStore переписывают ID при подписи
        if let dir = Bundle.main.builtInPlugInsURL,
           let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil),
           let appex = items.first(where: { $0.pathExtension == "appex" }),
           let id = Bundle(url: appex)?.bundleIdentifier {
            view.preferredExtension = id
        }
        view.showsMicrophoneButton = false
    }
    func tap() {
        for s in view.subviews { (s as? UIButton)?.sendActions(for: .allTouchEvents) }
    }
}
struct PickerHost: UIViewRepresentable {
    let box: PickerBox
    func makeUIView(context: Context) -> UIView { box.view }
    func updateUIView(_ v: UIView, context: Context) {}
}
struct PiPHost: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { PiPManager.shared.host }
    func updateUIView(_ v: UIView, context: Context) {}
}


final class HostView: UIView {
    let dl = AVSampleBufferDisplayLayer()
    override init(frame: CGRect) {
        super.init(frame: frame)
        dl.videoGravity = .resizeAspect
        layer.addSublayer(dl)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() { super.layoutSubviews(); dl.frame = bounds }
}

final class PiPManager: NSObject, AVPictureInPictureSampleBufferPlaybackDelegate {
    static let shared = PiPManager()
    let host = HostView(frame: CGRect(x: 0, y: 0, width: 320, height: 170))
    private var layer: AVSampleBufferDisplayLayer { host.dl }
    private var pip: AVPictureInPictureController?
    private var timer: Timer?
    private var icons: [String: UIImage] = [:]
    private let size = CGSize(width: 640, height: 340)


    func start() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        if layer.controlTimebase == nil {
            var tb: CMTimebase?
            CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &tb)
            if let tb {
                CMTimebaseSetTime(tb, time: CMClockGetTime(CMClockGetHostTimeClock()))
                CMTimebaseSetRate(tb, rate: 1)
                layer.controlTimebase = tb
            }
        }
        if pip == nil {
            let src = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: layer, playbackDelegate: self)
            pip = AVPictureInPictureController(contentSource: src)
            pip?.canStartPictureInPictureAutomaticallyFromInline = true
        }
        tick()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { self.pip?.startPictureInPicture() }
    }

    private func tick() {
        let s = Shared.load()
        for c in s.cards { ensureIcon(c) }
        if let sb = sampleBuffer(from: render(s)) {
            if layer.status == .failed { layer.flush() }
            if layer.isReadyForMoreMediaData { layer.enqueue(sb) }
        }
    }

    // MARK: картинки карт: несколько адресов, повторы и кэш на диске
    private var loading: Set<String> = []
    private var retryAt: [String: Date] = [:]

    private func iconKey(_ c: Shared.Card) -> String {
        c.icon ?? ("name:" + c.name + (c.hero == true ? "-hero" : (c.evo == true ? "-evo" : "")))
    }

    private func cacheURL(_ k: String) -> URL? {
        guard let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        var h: UInt64 = 1469598103934665603
        for b in k.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return dir.appendingPathComponent("card_" + String(h, radix: 16) + ".png")
    }

    private func ensureIcon(_ c: Shared.Card) {
        let k = iconKey(c)
        if icons[k] != nil || loading.contains(k) { return }
        if let t = retryAt[k], t > Date() { return }
        if let u = cacheURL(k), let d = try? Data(contentsOf: u), let img = UIImage(data: d) {
            icons[k] = img
            return
        }
        loading.insert(k)
        var urls: [String] = []
        if let p = c.icon { urls.append(p) }
        urls += c.alt ?? []
        fetchIcon(urls, 0) { [weak self] img in
            DispatchQueue.main.async {
                guard let self else { return }
                self.loading.remove(k)
                if let img {
                    self.icons[k] = img
                    if let u = self.cacheURL(k), let d = img.pngData() { try? d.write(to: u) }
                } else {
                    self.retryAt[k] = Date().addingTimeInterval(4)
                }
            }
        }
    }

    private func fetchIcon(_ urls: [String], _ i: Int, _ done: @escaping (UIImage?) -> Void) {
        guard i < urls.count, let url = URL(string: urls[i]) else { done(nil); return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        URLSession.shared.dataTask(with: req) { [weak self] d, resp, _ in
            let ok = (resp as? HTTPURLResponse)?.statusCode == 200
            if ok, let d, let img = UIImage(data: d) {
                done(img)
            } else if let s = self {
                s.fetchIcon(urls, i + 1, done)
            } else {
                done(nil)
            }
        }.resume()
    }

    private func render(_ s: Shared.State) -> UIImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        return UIGraphicsImageRenderer(size: size, format: f).image { _ in
            UIColor(red: 0.06, green: 0.08, blue: 0.12, alpha: 1).setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            let white: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 22), .foregroundColor: UIColor.white]
            if s.cards.isEmpty {
                (s.status as NSString).draw(in: CGRect(x: 16, y: 100, width: 608, height: 200), withAttributes: white); return
            }
            let avg = Double(s.cards.compactMap { $0.elixir }.reduce(0, +)) / Double(max(s.cards.count, 1))
            let mark = s.verified == true ? "✓ " : (s.verified == false ? "? " : "")
            let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingTail
            var head = white; head[.paragraphStyle] = para
            ("\(mark)\(s.name) · \(s.clan) · ср. " + String(format: "%.1f", avg) as NSString)
                .draw(in: CGRect(x: 16, y: 8, width: 608, height: 30), withAttributes: head)
            for (i, c) in s.cards.prefix(8).enumerated() {
                let r = CGRect(x: 16 + CGFloat(i % 4) * 152, y: 48 + CGFloat(i / 4) * 144, width: 136, height: 128)
                if let img = icons[iconKey(c)], img.size.width > 0 { img.draw(in: r) }
                else {
                    UIColor(white: 0.2, alpha: 1).setFill(); UIRectFill(r)
                    (c.name as NSString).draw(at: CGPoint(x: r.minX + 6, y: r.midY - 8),
                        withAttributes: [.font: UIFont.systemFont(ofSize: 15), .foregroundColor: UIColor.white])
                }
                UIColor(red: 0.84, green: 0.25, blue: 0.82, alpha: 1).setFill()
                UIBezierPath(ovalIn: CGRect(x: r.minX, y: r.minY, width: 32, height: 32)).fill()
                ("\(c.elixir ?? 0)" as NSString).draw(at: CGPoint(x: r.minX + 10, y: r.minY + 5),
                    withAttributes: [.font: UIFont.boldSystemFont(ofSize: 18), .foregroundColor: UIColor.white])
            }
        }
    }

    private func sampleBuffer(from img: UIImage) -> CMSampleBuffer? {
        guard let cg = img.cgImage else { return nil }
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, cg.width, cg.height, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true,
             kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &pb)
        guard let pb else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: cg.width, height: cg.height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        CVPixelBufferUnlockBaseAddress(pb, [])
        var fmt: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &fmt)
        var t = CMSampleTimingInfo(duration: .invalid,
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pb, formatDescription: fmt!, sampleTiming: &t, sampleBufferOut: &sb)
        if let sb, let arr = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true), CFArrayGetCount(arr) > 0 {
            let d = unsafeBitCast(CFArrayGetValueAtIndex(arr, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(d, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sb
    }

    // MARK: AVPictureInPictureSampleBufferPlaybackDelegate
    func pictureInPictureController(_ c: AVPictureInPictureController, setPlaying playing: Bool) {}
    func pictureInPictureControllerTimeRangeForPlayback(_ c: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }
    func pictureInPictureControllerIsPlaybackPaused(_ c: AVPictureInPictureController) -> Bool { false }
    func pictureInPictureController(_ c: AVPictureInPictureController, didTransitionToRenderSize s: CMVideoDimensions) {}
    func pictureInPictureController(_ c: AVPictureInPictureController, skipByInterval i: CMTime, completion h: @escaping () -> Void) { h() }
}


// MARK: проверка Cloudflare на сайте RoyaleAPI
struct CFWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        let w = WKWebView(frame: .zero)
        w.customUserAgent = Shared.webUA
        if let u = URL(string: "https://royaleapi.com/player/Test") { w.load(URLRequest(url: u)) }
        return w
    }
    func updateUIView(_ v: WKWebView, context: Context) {}
}

struct WebCheck: View {
    let onDone: (Bool) -> Void
    @State private var busy = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Дождись страницы RoyaleAPI с результатами, затем нажми «Готово»").font(.footnote)
                Spacer()
                Button(busy ? "…" : "Готово") { finish() }.buttonStyle(.borderedProminent).disabled(busy)
            }.padding()
            CFWebView()
        }
    }

    func finish() {
        busy = true
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            let rc = cookies.filter { $0.domain.contains("royaleapi.com") }
            let header = rc.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
            var st = Shared.loadSettings()
            st.cookie = header
            st.cookieTime = Date().timeIntervalSince1970
            Shared.saveSettings(st)
            Task {
                let ok = await Web.alive()
                if !ok {
                    var s2 = Shared.loadSettings()
                    s2.cookie = nil
                    Shared.saveSettings(s2)
                }
                await MainActor.run { busy = false; onDone(ok) }
            }
        }
    }
}
