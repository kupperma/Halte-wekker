import AVFoundation
import SwiftUI
import UIKit

// MARK: boarding pass

struct PassLine: Identifiable { let id = UUID(); let text: String; var warn = false }

struct DottedLine: Shape {
    let vertical: Bool
    func path(in r: CGRect) -> Path {
        var p = Path()
        if vertical { p.move(to: CGPoint(x: r.midX, y: r.minY)); p.addLine(to: CGPoint(x: r.midX, y: r.maxY)) }
        else { p.move(to: CGPoint(x: r.minX, y: r.midY)); p.addLine(to: CGPoint(x: r.maxX, y: r.midY)) }
        return p
    }
}

// MARK: the station behind the home screen

/// A short looping video of the 3D station: the phone's video chip plays it for almost nothing.
final class LoopingVideoView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private var current = ""
    private var restartToken = 0
    private var wantsPlay = false
    override init(frame: CGRect) {
        super.init(frame: frame)
        // iOS pauses video in the background (and while you swipe between apps): carry on when you're back
        for n in [UIApplication.didBecomeActiveNotification, UIApplication.willEnterForegroundNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(resume), name: n, object: nil)
        }
    }
    required init?(coder: NSCoder) { super.init(coder: coder) }
    deinit { NotificationCenter.default.removeObserver(self) }
    @objc private func resume() {
        guard wantsPlay else { return }
        if player.currentItem == nil, !current.isEmpty, let url = Bundle.main.url(forResource: current, withExtension: "mp4") {
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        }
        player.play()
    }
    func show(_ name: String, playing: Bool, restart: Int = 0) {
        wantsPlay = playing
        if restart != restartToken { restartToken = restart; player.seek(to: .zero) }
        if current != name, let url = Bundle.main.url(forResource: name, withExtension: "mp4") {
            current = name
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            playerLayer.player = player
            playerLayer.videoGravity = .resizeAspectFill
        }
        if playing { player.play() } else { player.pause() }
    }
}

struct StationVideo: UIViewRepresentable {
    let name: String
    let playing: Bool
    var restart = 0                 // change it to start the loop from the beginning
    func makeUIView(context: Context) -> LoopingVideoView { LoopingVideoView() }
    func updateUIView(_ v: LoopingVideoView, context: Context) { v.show(name, playing: playing, restart: restart) }
}

/// A short video that plays once each time `token` changes (the camera stepping back from the map, or towards it).
final class OneShotVideoView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    private let player = AVPlayer()
    private var current = ""
    private var token = 0
    func show(_ name: String, token t: Int) {
        if current != name, let url = Bundle.main.url(forResource: name, withExtension: "mp4") {
            current = name
            player.replaceCurrentItem(with: AVPlayerItem(url: url))
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            player.actionAtItemEnd = .pause
            playerLayer.player = player
            playerLayer.videoGravity = .resizeAspectFill
        }
        if t != token {
            token = t
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in self?.player.play() }
        }
    }
}

struct OneShotVideo: UIViewRepresentable {
    let name: String
    let token: Int
    func makeUIView(context: Context) -> OneShotVideoView { OneShotVideoView() }
    func updateUIView(_ v: OneShotVideoView, context: Context) { v.show(name, token: token) }
}

/// The full-screen stills (the map on the wall, the station), read and decoded once and then kept while the home
/// screen can show them. Each screen redraw used to read the JPEG from disk and decode it again on the main thread
/// (`UIImage(named:)` without the extension finds only PNGs), many times in the first seconds after launch. `warm`
/// decodes them off the main thread before they show. Decoded they're some 25 MB: kept in an NSCache (iOS takes them
/// back when memory is short), and let go when a trip starts and in the background while one runs (`purge`, from
/// TripManager), so the app that has to ring isn't the one iOS ends for its memory; warmed again on the way back. (With
/// no trip the home screen holds them anyway: decoding them again on every return would only stall it.)
final class StillCache: @unchecked Sendable {
    static let shared = StillCache()
    static let all = ["map-home", "map-out", "still-home", "still-out"]
    private let images = NSCache<NSString, UIImage>()

    /// The still `name` (a JPEG in the app), decoded: kept from before, else read and decoded now.
    func image(_ name: String) -> UIImage? {
        if let i = images.object(forKey: name as NSString) { return i }
        guard let img = Self.load(name) else { return nil }
        images.setObject(img, forKey: name as NSString)
        return img
    }

    /// Read and decode these off the main thread, so the screen finds them ready.
    func warm(_ names: [String] = StillCache.all) {
        DispatchQueue.global(qos: .userInitiated).async { for n in names { _ = self.image(n) } }
    }

    /// Let them all go (what's on screen keeps its own).
    func purge() { images.removeAllObjects() }

    private static func load(_ name: String) -> UIImage? {
        guard let raw = Bundle.main.path(forResource: name, ofType: "jpg").flatMap(UIImage.init(contentsOfFile:)) ?? UIImage(named: name) else { return nil }
        return raw.preparingForDisplay() ?? raw
    }
}

struct StationBackdrop: View {
    let home: Bool
    let moving: Bool
    var dim: Double = 0.38
    var pan: String? = nil          // a short video first: turning from the boards on the wall to the platform
    var restart = 0                 // change it to start the station loop again from its first frame
    var body: some View {
        ZStack {
            HWPalette.bg
            ForEach([false, true], id: \.self) { h in
                Group {
                    if moving { StationVideo(name: h ? "station-home" : "station-out", playing: h == home, restart: restart) }
                    else if let img = StillCache.shared.image(h ? "still-home" : "still-out") {
                        Image(uiImage: img).resizable().scaledToFill()
                    }
                }
                .opacity(h == home ? 1 : 0)
                .animation(.easeInOut(duration: 0.8), value: home)
            }
            if let pan { OneShotVideo(name: pan, token: 1).transition(.opacity) }
            Color.black.opacity(dim)
            RadialGradient(colors: [.clear, .black.opacity(0.6)], center: .init(x: 0.5, y: 0.3), startRadius: 120, endRadius: 520)
            FilmGrain()
        }
        .ignoresSafeArea()
    }
}

/// Old-film grain: one noise picture, shifted a few times a second. (power P3, 2.8, ios-ui-L5) Still in Low Power Mode
/// and with Reduce Motion: the same grain, not shifting.
struct FilmGrain: View {
    var strength: Double = 0.12
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let noise: UIImage = {
        let w = 160
        var px = [UInt8](repeating: 255, count: w * w * 4)
        for i in 0..<(w * w) { let v = UInt8.random(in: 0...255); px[i * 4] = v; px[i * 4 + 1] = v; px[i * 4 + 2] = v; px[i * 4 + 3] = 255 }
        let img: CGImage = px.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: w, height: w, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            return ctx.makeImage()!
        }
        return UIImage(cgImage: img)
    }()
    var body: some View {
        let still: Bool = reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled
        TimelineView(.periodic(from: .now, by: still ? MapPace.paused : 0.14)) { tl in
            let s = still ? 0 : Int(tl.date.timeIntervalSinceReferenceDate * 7) % 7
            Image(uiImage: Self.noise).resizable(resizingMode: .tile)
                .offset(x: CGFloat((s * 37) % 70) - 35, y: CGFloat((s * 53) % 70) - 35)
                .padding(-60)
                .opacity(strength).blendMode(.overlay)
        }
        .allowsHitTesting(false)
    }
}
