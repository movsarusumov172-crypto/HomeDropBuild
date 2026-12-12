import AVFoundation
import Photos
import SwiftUI

@MainActor
@Observable
final class GalleryPlayback {
    let player = AVPlayer()
    var muted = true {
        didSet { player.isMuted = muted }
    }
    var speed: Float = 1 {
        didSet { if playing { player.rate = speed } }
    }
    private(set) var playing = false
    private(set) var duration: Double = 0
    private(set) var position: Double = 0
    private(set) var error: String?
    private(set) var selectedID: String?
    @ObservationIgnored private var observer: Any?
    @ObservationIgnored private var photoRequest: PHImageRequestID?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var shouldAutoplay = false
    @ObservationIgnored private var selectionVersion = 0

    func open(_ item: ViewerItem, connection: CloudConnection) {
        close()
        guard item.isVideo else { return }
        selectedID = item.id
        shouldAutoplay = true
        let version = selectionVersion
        switch item {
        case .nas(let media):
            guard let url = connection.mediaURL(for: media.file) else {
                error = "Не удалось открыть адрес видео"
                return
            }
            start(AVPlayerItem(url: url))
        case .phone(let asset):
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            photoRequest = PHImageManager.default().requestPlayerItem(
                forVideo: asset, options: options
            ) { [weak self] result, _ in
                Task { @MainActor in
                    guard let self, self.selectionVersion == version else { return }
                    self.photoRequest = nil
                    if let result { self.start(result) }
                    else { self.error = "Не удалось получить видео из медиатеки" }
                }
            }
        }
    }

    private func start(_ item: AVPlayerItem) {
        player.isMuted = muted
        player.replaceCurrentItem(with: item)
        statusObservation = item.observe(\.status, options: [.initial, .new]) {
            [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                if item.status == .failed {
                    self.pause()
                    self.error = item.error?.localizedDescription
                        ?? "Не удалось воспроизвести видео"
                }
            }
        }
        let interval = CMTime(seconds: 0.2, preferredTimescale: 600)
        observer = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) {
            [weak self, weak item] time in
            Task { @MainActor in
                guard let self, let item, self.player.currentItem === item else { return }
                let length = item.duration.seconds
                guard length.isFinite, length > 0, time.seconds.isFinite else { return }
                self.duration = length
                self.position = max(0, min(time.seconds, length))
                if self.player.timeControlStatus == .paused { self.playing = false }
            }
        }
        if shouldAutoplay { play() }
    }

    private func play() {
        guard player.currentItem != nil, error == nil else { return }
        if duration > 0 && position >= duration - 0.05 { player.seek(to: .zero) }
        player.playImmediately(atRate: speed)
        playing = true
    }

    func pause() {
        shouldAutoplay = false
        player.pause()
        playing = false
    }

    func toggle() {
        if playing { pause() } else { play() }
    }

    func seek(fraction: Double) {
        guard duration > 0, fraction.isFinite else { return }
        position = duration * min(1, max(0, fraction))
        player.seek(to: CMTime(seconds: position, preferredTimescale: 600))
    }

    func close() {
        selectionVersion += 1
        pause()
        if let photoRequest { PHImageManager.default().cancelImageRequest(photoRequest) }
        photoRequest = nil
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
        statusObservation?.invalidate()
        statusObservation = nil
        player.replaceCurrentItem(with: nil)
        selectedID = nil
        position = 0
        duration = 0
        error = nil
    }
}

private final class VideoSurface: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
}

struct GalleryVideo: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> UIView {
        let surface = VideoSurface()
        (surface.layer as? AVPlayerLayer)?.videoGravity = .resizeAspect
        return surface
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        (uiView.layer as? AVPlayerLayer)?.player = player
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: ()) {
        (uiView.layer as? AVPlayerLayer)?.player = nil
    }
}

struct GalleryTransport: View {
    let playback: GalleryPlayback
    @State private var tracking: Double?

    var body: some View {
        HStack(spacing: 0) {
            Button(action: playback.toggle) {
                Image(systemName: playback.playing ? "pause.fill" : "play.fill")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(playback.playing ? "Пауза" : "Воспроизвести")
            GeometryReader { geometry in
                let progress = playback.duration > 0 ? playback.position / playback.duration : 0
                let width = max(1, geometry.size.width)
                Capsule()
                    .fill(.white.opacity(0.35))
                    .overlay(alignment: .leading) {
                        Rectangle().fill(.white).frame(width: width * (tracking ?? progress))
                    }
                    .clipShape(Capsule())
                    .frame(height: tracking == nil ? 7 : 12)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { tracking = min(1, max(0, $0.location.x / width)) }
                        .onEnded { value in
                            playback.seek(fraction: value.location.x / width)
                            tracking = nil
                        }
                    )
            }
            .frame(height: 44)
            .accessibilityElement()
            .accessibilityLabel("Позиция видео")
            .accessibilityValue("\(Int(playback.position)) с")
            .accessibilityAdjustableAction { direction in
                guard playback.duration > 0 else { return }
                let delta = direction == .increment ? 5.0 : -5.0
                playback.seek(fraction: (playback.position + delta) / playback.duration)
            }
            Button { playback.muted.toggle() } label: {
                Image(systemName: playback.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(playback.muted ? "Включить звук" : "Выключить звук")
        }
        .padding(.horizontal, 4)
        .viewerGlass()
        .padding(.horizontal, 26)
    }
}
