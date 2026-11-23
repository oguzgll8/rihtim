import AppKit
import SwiftUI

/// Live state for the player content. The clock only ticks while the panel is open.
final class MusicPlayerModel: ObservableObject {
    @Published var info: NowPlayingInfo?
    @Published var now = Date()
    @Published var controlsAvailable = false
    @Published var palette: (Color, Color)?
    private var paletteArtworkID = -1
    private var timer: Timer?
    private var observer: UUID?

    var service: NowPlayingService { .shared }

    func attach() {
        guard observer == nil else { return }
        refresh()
        observer = service.observe { [weak self] in self?.refresh() }
    }

    func detach() {
        if let observer { service.removeObserver(observer) }
        observer = nil
        stopClock()
    }

    func startClock() {
        guard timer == nil else { return }
        now = Date()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, self.info?.playing == true else { return }
            self.now = Date()
        }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stopClock() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        let i = service.info
        info = i
        now = Date()
        controlsAvailable = service.controlsAvailable && i != nil
        if (i?.artworkID ?? -1) != paletteArtworkID {
            paletteArtworkID = i?.artworkID ?? -1
            palette = MusicArt.palette(i?.artwork).map { (Color(nsColor: $0.0), Color(nsColor: $0.1)) }
        }
    }

    func toggle() { service.send(.togglePlayPause) }
    func next() { service.send(.next) }
    func previous() { service.send(.previous) }
    func openSource() { service.openSource() }
}

/// Round transport button with hover and press feedback.
private struct TransportButtonStyle: ButtonStyle {
    var size: CGFloat
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        TransportButtonBody(configuration: configuration, size: size, prominent: prominent)
    }
}

private struct TransportButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let size: CGFloat
    let prominent: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let pressed = configuration.isPressed
        configuration.label
            .font(.system(size: prominent ? size * 0.42 : size * 0.4, weight: .semibold))
            .foregroundStyle(Color.primary.opacity(prominent ? 1 : 0.88))
            .frame(width: size, height: size)
            .background(Circle().fill(Color.primary.opacity(pressed ? 0.20 : (hovering && enabled ? 0.11 : (prominent ? 0.07 : 0)))))
            .contentShape(Circle())
            .scaleEffect(pressed ? 0.88 : 1)
            .opacity(enabled ? 1 : 0.35)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: pressed)
            .animation(.easeOut(duration: 0.12), value: hovering)
            .onHover { hovering = $0 }
    }
}

/// Thin progress bar with a filled part.
private struct ProgressBar: View {
    var fraction: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.14))
                Capsule().fill(Color.primary.opacity(0.75))
                    .frame(width: fraction > 0 ? max(4, g.size.width * fraction) : 0)
            }
        }
        .frame(height: 4)
        .animation(.linear(duration: 0.5), value: fraction)
    }
}

struct MusicPlayerView: View {
    @ObservedObject var model: MusicPlayerModel
    static let width: CGFloat = 300
    static let height: CGFloat = 468
    private let art: CGFloat = 252

    var body: some View {
        ZStack {
            background
            VStack(spacing: 0) {
                artwork
                    .padding(.top, 24)
                info
                    .padding(.top, 18)
                progress
                    .padding(.top, 14)
                controls
                    .padding(.top, 10)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
        }
        .frame(width: Self.width, height: Self.height)
    }

    @ViewBuilder private var background: some View {
        if let image = model.info?.artwork {
            ZStack {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: Self.width * 1.6, height: Self.height * 1.3)
                    .blur(radius: 46)
                    .saturation(1.35)
                if let p = model.palette {
                    LinearGradient(colors: [p.0.opacity(0.35), p.1.opacity(0.5)], startPoint: .top, endPoint: .bottom)
                }
                Rectangle().fill(.thinMaterial).opacity(0.6)
            }
            .frame(width: Self.width, height: Self.height)
            .clipped()
        } else {
            Color.clear
        }
    }

    private var artwork: some View {
        ZStack {
            if let image = model.info?.artwork {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: MusicArt.tileColors(dark: false).map { Color(cgColor: $0) },
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note")
                    .font(.system(size: art * 0.36, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: art, height: art)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
        .scaleEffect(model.info?.playing == false ? 0.93 : 1)
        .animation(.spring(response: 0.4, dampingFraction: 0.72), value: model.info?.playing)
    }

    private var info: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.info?.title ?? L("Çalan yok", "Nothing playing"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(model.info == nil ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: true)
                if let album = model.info?.album, !album.isEmpty {
                    Text(album)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .opacity(0.8)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            sourceButton
        }
        .frame(height: 56, alignment: .top)
    }

    private var subtitle: String {
        guard let i = model.info else {
            return L("Spotify, Müzik ya da bir tarayıcıda bir şey çal.", "Play something in Spotify, Music or a browser.")
        }
        return i.artist.isEmpty ? (i.sourceName ?? "") : i.artist
    }

    @ViewBuilder private var sourceButton: some View {
        if let i = model.info, let icon = i.sourceIcon {
            Button(action: model.openSource) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(TransportButtonStyle(size: 34))
            .help(i.sourceName.map { L("\($0) uygulamasını aç", "Open \($0)") } ?? L("Kaynağı aç", "Open source app"))
            .accessibilityLabel(L("Kaynağı aç", "Open source app"))
        }
    }

    @ViewBuilder private var progress: some View {
        let i = model.info
        let duration = i?.duration ?? 0
        let elapsed = i?.elapsed(at: model.now)
        VStack(spacing: 5) {
            ProgressBar(fraction: duration > 0 ? min(1, (elapsed ?? 0) / duration) : 0)
            HStack {
                Text(elapsed.map(MusicArt.time) ?? "–:––")
                Spacer()
                Text(duration > 0 ? "−" + MusicArt.time(max(0, duration - (elapsed ?? 0))) : "–:––")
            }
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .opacity(i == nil || duration <= 0 ? 0.45 : 1)
    }

    private var controls: some View {
        let playing = model.info?.playing ?? false
        let tip = model.controlsAvailable ? "" : L("Bu macOS sürümünde yalnızca bilgi gösterilebiliyor; kontroller kapalı.",
                                                   "On this macOS version only the song info is available; controls are off.")
        return HStack(spacing: 22) {
            Button(action: model.previous) { Image(systemName: "backward.fill") }
                .buttonStyle(TransportButtonStyle(size: 44))
                .help(model.controlsAvailable ? L("Önceki", "Previous") : tip)
                .accessibilityLabel(L("Önceki", "Previous"))
            Button(action: model.toggle) {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(TransportButtonStyle(size: 58, prominent: true))
            .help(model.controlsAvailable ? (playing ? L("Duraklat", "Pause") : L("Oynat", "Play")) : tip)
            .accessibilityLabel(playing ? L("Duraklat", "Pause") : L("Oynat", "Play"))
            .keyboardShortcut(.space, modifiers: [])
            Button(action: model.next) { Image(systemName: "forward.fill") }
                .buttonStyle(TransportButtonStyle(size: 44))
                .help(model.controlsAvailable ? L("Sonraki", "Next") : tip)
                .accessibilityLabel(L("Sonraki", "Next"))
        }
        .disabled(!model.controlsAvailable)
        .frame(maxWidth: .infinity)
    }
}

/// Builds the panel's view tree (behind-window material + SwiftUI content). Also used by the
/// debug window with `blending = .withinWindow`.
enum MusicPlayerContent {
    static func make(model: MusicPlayerModel, blending: NSVisualEffectView.BlendingMode) -> NSView {
        let size = NSSize(width: MusicPlayerView.width, height: MusicPlayerView.height)
        let r: CGFloat = 20
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.layer?.cornerRadius = r
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        let fx = NSVisualEffectView(frame: container.bounds)
        fx.material = .popover
        fx.blendingMode = blending
        fx.state = .active
        fx.maskImage = RihtimPanel.roundedMask(radius: r)
        fx.autoresizingMask = [.width, .height]
        container.addSubview(fx)
        let host = NSHostingView(rootView: MusicPlayerView(model: model))
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        // Hairline edge like the system popovers.
        let border = CALayer()
        border.frame = container.bounds
        border.cornerRadius = r
        border.cornerCurve = .continuous
        border.borderWidth = 0.5
        border.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        border.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        container.layer?.addSublayer(border)
        return container
    }
}

/// The big player that opens from the music widget.
final class MusicPlayerController {
    static let shared = MusicPlayerController()

    private var panel: RihtimPanel?
    private let model = MusicPlayerModel()
    private let outside = OutsideClickMonitor()
    private var keyMonitor: Any?
    private(set) var isOpen = false

    func toggle(anchor: NSRect, edge: DockEdge, screen: NSScreen) {
        if isOpen { close() } else { show(anchor: anchor, edge: edge, screen: screen) }
    }

    func show(anchor: NSRect, edge: DockEdge, screen: NSScreen) {
        let size = NSSize(width: MusicPlayerView.width, height: MusicPlayerView.height)
        let p = panel ?? RihtimPanel(size: size)
        panel = p
        p.onCancel = { [weak self] in self?.close() }
        model.attach()
        model.startClock()
        if p.contentView == nil || !isOpen {
            p.contentView = MusicPlayerContent.make(model: model, blending: .behindWindow)
        }
        p.appearance = Theme.appearance
        p.setFrame(PanelPlacement.frame(size: size, anchor: anchor, edge: edge, screen: screen, gap: 12), display: false)
        p.animateIn(from: edge)
        // Key so Esc / Space work; the panel is non-activating, so the app you were in stays active.
        p.makeKey()
        isOpen = true
        outside.bump()
        outside.start(owns: { [weak p] w in w === p }, onOutside: { [weak self] in self?.close() })
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard let self, self.isOpen, e.window === self.panel else { return e }
                switch e.keyCode {
                case 53: self.close(); return nil                       // Esc
                case 123: self.model.previous(); return nil              // ←
                case 124: self.model.next(); return nil                  // →
                default: return e
                }
            }
        }
    }

    func close() {
        guard isOpen, let p = panel else { return }
        isOpen = false
        outside.stop()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        model.detach()
        p.animateOut { [weak self] in
            guard let self, !self.isOpen else { return }
            p.contentView = nil   // drops the SwiftUI tree: nothing ticks while closed
        }
    }
}
