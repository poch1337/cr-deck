import SwiftUI
import ReplayKit
import UIKit
import AVKit
import WebKit


@main
struct CRTrackerApp: App {
    var body: some Scene { WindowGroup { RootView() } }
}

// MARK: - Заставка при запуске

/// Заставка показывается один раз за запуск приложения, а не при каждом переключении экранов
enum IntroState { static var played = false }

struct RootView: View {
    @State private var showIntro: Bool = !IntroState.played && IntroModel.videoURL() != nil

    var body: some View {
        ZStack {
            ContentView()
            if showIntro {
                IntroView {
                    IntroState.played = true
                    withAnimation(.easeInOut(duration: 0.6)) { showIntro = false }
                }
                .transition(.opacity)
                .zIndex(1)
            }
        }
    }
}

final class IntroModel: ObservableObject {
    let player: AVPlayer?
    private var done = false
    private var finishCb: (() -> Void)?
    private var obs: NSObjectProtocol?

    static func videoURL() -> URL? {
        Bundle.main.url(forResource: "intro", withExtension: "mov")
            ?? Bundle.main.url(forResource: "intro", withExtension: "mp4")
    }

    init() {
        if let url = IntroModel.videoURL() {
            player = AVPlayer(url: url)
        } else {
            player = nil
        }
    }

    func start(_ cb: @escaping () -> Void) {
        finishCb = cb
        guard let player else { finish(); return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        obs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                     object: player.currentItem, queue: .main) { [weak self] _ in
            self?.finish()
        }
        player.play()
        // страховка: если видео почему-то не доиграло, всё равно открываем меню
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.finish() }
    }

    func finish() {
        if done { return }
        done = true
        player?.pause()
        finishCb?()
    }
}

struct IntroView: View {
    let onFinish: () -> Void
    @StateObject private var model = IntroModel()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let p = model.player {
                PlayerLayerView(player: p).ignoresSafeArea()
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { model.finish() }      // нажатие пропускает заставку
        .onAppear { model.start(onFinish) }
    }
}

final class PlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> PlayerUIView {
        let v = PlayerUIView()
        v.backgroundColor = .black
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspectFill
        return v
    }
    func updateUIView(_ v: PlayerUIView, context: Context) {}
}

// MARK: - Оформление в стиле Liquid Glass

enum Neon {
    static let pink = Color(red: 1.0, green: 0.24, blue: 0.69)
    static let hot = Color(red: 0.94, green: 0.2, blue: 0.62)
    static let violet = Color(red: 0.55, green: 0.25, blue: 0.95)
}

/// Фон: тёмный с неоновыми «лентами» или светлый пастельный
struct AuroraBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let base = dark ? Color.black : Color(red: 0.98, green: 0.95, blue: 0.99)
        ZStack {
            base.ignoresSafeArea()
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                Ellipse()
                    .fill(Neon.hot.opacity(dark ? 0.55 : 0.32))
                    .frame(width: w * 0.95, height: h * 0.16)
                    .rotationEffect(.degrees(-35))
                    .blur(radius: 48)
                    .position(x: w * 0.95, y: h * 0.14)
                Ellipse()
                    .fill(Neon.violet.opacity(dark ? 0.40 : 0.22))
                    .frame(width: w * 1.1, height: h * 0.15)
                    .rotationEffect(.degrees(-30))
                    .blur(radius: 56)
                    .position(x: w * 0.02, y: h * 0.55)
                Ellipse()
                    .fill(Neon.pink.opacity(dark ? 0.35 : 0.25))
                    .frame(width: w * 0.9, height: h * 0.14)
                    .rotationEffect(.degrees(-32))
                    .blur(radius: 52)
                    .position(x: w * 0.95, y: h * 0.9)
            }
            .ignoresSafeArea()
        }
    }
}

/// Стеклянная панель: размытие, блик, светящаяся кромка
struct GlassBackground: View {
    var radius: CGFloat = 24
    var tint: Color = Neon.pink
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let sheen = LinearGradient(
            colors: [Color.white.opacity(dark ? 0.16 : 0.55), Color.white.opacity(0.02), tint.opacity(dark ? 0.14 : 0.10)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
        let rim = LinearGradient(
            colors: [Color.white.opacity(dark ? 0.55 : 0.95), Color.white.opacity(0.06), tint.opacity(dark ? 0.45 : 0.35)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
        shape
            .fill(.ultraThinMaterial)
            .overlay(shape.fill(sheen))
            .overlay(shape.strokeBorder(rim, lineWidth: 1))
            .shadow(color: tint.opacity(dark ? 0.22 : 0.18), radius: 16, x: 0, y: 8)
    }
}

extension View {
    func glass(_ radius: CGFloat = 24, tint: Color = Neon.pink) -> some View {
        background(GlassBackground(radius: radius, tint: tint))
    }
}

/// Основная кнопка: глянцевое розово-фиолетовое стекло со свечением
struct GlassButtonStyle: ButtonStyle {
    var enabled: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        let fill = LinearGradient(colors: [Neon.pink.opacity(0.85), Neon.violet.opacity(0.65)], startPoint: .top, endPoint: .bottom)
        let gloss = LinearGradient(colors: [Color.white.opacity(0.38), Color.white.opacity(0.0)], startPoint: .top, endPoint: .center)
        let rim = LinearGradient(colors: [Color.white.opacity(0.85), Color.white.opacity(0.1), Neon.pink.opacity(0.7)], startPoint: .top, endPoint: .bottom)
        configuration.label
            .foregroundColor(enabled ? Color.white : Color.secondary)
            .background(
                ZStack {
                    Capsule().fill(.ultraThinMaterial)
                    if enabled {
                        Capsule().fill(fill)
                        Capsule().fill(gloss)
                        Capsule().strokeBorder(rim, lineWidth: 1)
                    } else {
                        Capsule().fill(Color.gray.opacity(0.22))
                        Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 1)
                    }
                }
            )
            .shadow(color: enabled ? Neon.pink.opacity(0.5) : Color.clear, radius: 12, x: 0, y: 5)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Лёгкая кнопка: прозрачное стекло с розовым текстом
struct SoftGlassButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        let dark = scheme == .dark
        let rim = LinearGradient(colors: [Color.white.opacity(dark ? 0.5 : 0.9), Color.white.opacity(0.05), Neon.pink.opacity(0.4)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing)
        configuration.label
            .foregroundColor(dark ? Neon.pink : Neon.hot)
            .background(
                ZStack {
                    Capsule().fill(.ultraThinMaterial)
                    Capsule().strokeBorder(rim, lineWidth: 1)
                }
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct GlassLabel: View {
    let text: String
    let icon: String
    init(_ text: String, _ icon: String) { self.text = text; self.icon = icon }
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
            Text(text)
        }
        .font(.system(size: 17, weight: .semibold))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 13)
    }
}

struct StepBadge: View {
    let n: Int
    let active: Bool
    var body: some View {
        let on = AnyShapeStyle(LinearGradient(colors: [Neon.pink, Neon.hot], startPoint: .top, endPoint: .bottom))
        let off = AnyShapeStyle(Color.gray.opacity(0.55))
        Text("\(n)")
            .font(.system(size: 15, weight: .bold))
            .foregroundColor(.white)
            .frame(width: 32, height: 32)
            .background(Circle().fill(active ? on : off))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.5), lineWidth: 0.8))
            .shadow(color: active ? Neon.pink.opacity(0.6) : Color.clear, radius: 6)
    }
}

struct OKBadge: View {
    var body: some View {
        let green = LinearGradient(colors: [Color(red: 0.35, green: 0.9, blue: 0.5), Color(red: 0.1, green: 0.7, blue: 0.35)],
                                   startPoint: .top, endPoint: .bottom)
        Image(systemName: "checkmark")
            .font(.system(size: 15, weight: .bold))
            .foregroundColor(.white)
            .frame(width: 32, height: 32)
            .background(Circle().fill(green))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.6), lineWidth: 1))
            .shadow(color: Color.green.opacity(0.65), radius: 8)
    }
}

struct NeonTitle: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        let core = dark ? Color(red: 1.0, green: 0.78, blue: 0.92) : Color(red: 0.93, green: 0.18, blue: 0.62)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Poch")
                .font(.custom("SnellRoundhand-Black", size: 50))
                .foregroundColor(core)
                .shadow(color: Neon.hot.opacity(dark ? 1.0 : 0.5), radius: 2)
                .shadow(color: Neon.hot.opacity(dark ? 0.9 : 0.35), radius: dark ? 8 : 5)
                .shadow(color: Neon.hot.opacity(dark ? 0.7 : 0.2), radius: dark ? 18 : 10)
            Text("Deck")
                .font(.system(size: 34, weight: .bold))
                .foregroundColor(.primary)
        }
    }
}

struct BuildPill: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Text("сборка 14")
            .font(.caption2)
            .foregroundColor(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(Capsule().fill(.ultraThinMaterial))
            .overlay(Capsule().strokeBorder(Color.white.opacity(scheme == .dark ? 0.2 : 0.7), lineWidth: 0.8))
    }
}

struct BounceIfNeeded: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.scrollBounceBehavior(.basedOnSize)
        } else {
            content
        }
    }
}

// MARK: - Главный экран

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
        ZStack {
            AuroraBackground()
            ScrollView {
                VStack(spacing: 12) {
                    VStack(spacing: 4) {
                        NeonTitle()
                        BuildPill()
                    }
                    keyCard
                    siteCard
                    launchCard
                    modeCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 12)
            }
            .modifier(BounceIfNeeded())
        }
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

    private var keyCard: some View {
        Group {
            if keyOK {
                HStack {
                    Text("Проверка RoyaleAPI пройдена").font(.system(size: 16, weight: .medium))
                    Spacer()
                    OKBadge()
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Ключ API Clash Royale").font(.headline)
                    SecureField("Вставь ключ", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(.thinMaterial))
                    if !err.isEmpty { Text(err).foregroundColor(.red).font(.footnote) }
                    Button { check() } label: {
                        Text(checking ? "Проверяю…" : "Проверить ключ")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                    }
                    .buttonStyle(GlassButtonStyle(enabled: !(key.isEmpty || checking)))
                    .disabled(key.isEmpty || checking)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    private var siteCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Поиск через сайт RoyaleAPI").font(.system(size: 16, weight: .semibold))
                Spacer()
                if cfOK { OKBadge() }
            }
            Text(cfOK ? "Проверка Cloudflare пройдена: ищем и игроков без клана."
                      : "Нужна для игроков без клана. Открой проверку, дождись сайта и нажми «Готово».")
                .font(.footnote)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button { showWeb = true } label: {
                Text(cfOK ? "Пройти заново" : "Открыть проверку")
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
            }
            .buttonStyle(SoftGlassButtonStyle())
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    private var launchCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Запуск помощника").font(.system(size: 18, weight: .bold))
            HStack(spacing: 10) {
                StepBadge(n: 1, active: keyOK)
                Button { picker.tap() } label: {
                    GlassLabel(captured ? "Трансляция идёт" : "Включить трансляцию", "record.circle")
                }
                .buttonStyle(GlassButtonStyle(enabled: keyOK && !captured))
                .disabled(!(keyOK && !captured))
            }
            HStack(spacing: 10) {
                StepBadge(n: 2, active: captured)
                Button { PiPManager.shared.start() } label: {
                    GlassLabel("Открыть окно колоды", "rectangle.on.rectangle")
                }
                .buttonStyle(GlassButtonStyle(enabled: captured))
                .disabled(!captured)
            }
            PiPHost()
                .frame(height: 72)
                .frame(maxWidth: .infinity)
                .background(Color.black.opacity(0.85))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    private var modeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Выберите режим").font(.system(size: 16, weight: .medium))
                Spacer()
                Picker("", selection: $mode) {
                    ForEach(0..<Shared.modes.count, id: \.self) { Text(Shared.modes[$0]).tag($0) }
                }
                .pickerStyle(.menu)
                .tint(Neon.pink)
                .onChange(of: mode) { _ in save() }
            }
            Divider().opacity(0.4)
            Text("Статус: " + status)
                .font(.footnote)
                .foregroundColor(.secondary)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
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
