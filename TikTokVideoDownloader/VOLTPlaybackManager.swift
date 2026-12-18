import Foundation
import Combine
import AVFoundation
import MediaPlayer

/// Shared native playback session for VOLT tabs and lock-screen controls.
/// Supports local files and direct media URLs the app is authorized to play.
final class VOLTPlaybackManager: ObservableObject {
    static let shared = VOLTPlaybackManager()

    @Published private(set) var player: AVPlayer?
    @Published private(set) var title = "VOLT Media"
    @Published private(set) var isPlaying = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var playbackError: String?

    private var timeObserver: Any?
    private var itemNotificationTokens: [NSObjectProtocol] = []
    private var sessionNotificationTokens: [NSObjectProtocol] = []
    private var itemStatusObservation: NSKeyValueObservation?
    private var configured = false
    private var remoteCommandsConfigured = false
    private var recoveryAttempts = 0
    private var wasPlayingBeforeInterruption = false

    private init() {}

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(elapsed / duration, 0), 1)
    }

    func configure() {
        guard !configured else { return }
        configured = true

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playback,
                mode: .moviePlayback,
                options: [.allowAirPlay, .allowBluetoothA2DP]
            )
            try session.setActive(true)
        } catch {
            playbackError = "Audio session: \(error.localizedDescription)"
        }

        configureRemoteCommands()
        observeAudioSession()
    }

    @discardableResult
    func play(url: URL, title newTitle: String) -> AVPlayer {
        configure()
        let item = AVPlayerItem(url: url)
        let newPlayer = AVPlayer(playerItem: item)
        newPlayer.automaticallyWaitsToMinimizeStalling = true
        install(newPlayer, title: newTitle)
        try? AVAudioSession.sharedInstance().setActive(true)
        newPlayer.play()
        refreshPlaybackState()
        return newPlayer
    }

    private func install(_ newPlayer: AVPlayer, title newTitle: String) {
        removePlaybackObservers()
        player?.pause()

        player = newPlayer
        title = newTitle.isEmpty ? "VOLT Media" : newTitle
        elapsed = 0
        duration = 0
        isPlaying = false
        playbackError = nil
        recoveryAttempts = 0

        guard let item = newPlayer.currentItem else { return }

        itemStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if item.status == .failed {
                    self.playbackError = item.error?.localizedDescription ?? "Media could not be loaded."
                    self.refreshPlaybackState()
                }
            }
        }

        let stalled = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled,
            object: item,
            queue: .main
        ) { [weak self] _ in
            self?.playbackError = "Playback is buffering. Waiting for the stream to recover."
            self?.refreshPlaybackState()
        }
        itemNotificationTokens.append(stalled)

        let failed = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self, weak newPlayer] notification in
            guard let self = self, let activePlayer = newPlayer else { return }
            self.recover(
                activePlayer,
                error: notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            )
        }
        itemNotificationTokens.append(failed)

        let ended = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            self?.refreshPlaybackState()
        }
        itemNotificationTokens.append(ended)

        timeObserver = newPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 1, preferredTimescale: 600),
            queue: .main
        ) { [weak self] _ in
            self?.refreshPlaybackState()
        }

        publishNowPlaying()
    }

    private func removePlaybackObservers() {
        if let observer = timeObserver, let activePlayer = player {
            activePlayer.removeTimeObserver(observer)
        }
        timeObserver = nil
        itemStatusObservation = nil
        itemNotificationTokens.forEach { NotificationCenter.default.removeObserver($0) }
        itemNotificationTokens.removeAll()
    }

    func resume() {
        guard let player = player else { return }
        configure()
        try? AVAudioSession.sharedInstance().setActive(true)

        if duration > 0 && elapsed >= duration - 0.25 {
            player.seek(to: .zero) { [weak self] _ in
                DispatchQueue.main.async {
                    player.play()
                    self?.refreshPlaybackState()
                }
            }
        } else {
            player.play()
            refreshPlaybackState()
        }
    }

    func pause() {
        player?.pause()
        refreshPlaybackState()
    }

    func togglePlayback() {
        if isPlaying || player?.timeControlStatus == .playing {
            pause()
        } else {
            resume()
        }
    }

    func stop() {
        player?.pause()
        removePlaybackObservers()
        player = nil
        isPlaying = false
        elapsed = 0
        duration = 0
        playbackError = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func seek(by seconds: Double) {
        guard let player = player else { return }
        let current = CMTimeGetSeconds(player.currentTime())
        guard current.isFinite else { return }
        let target = max(0, min(current + seconds, duration > 0 ? duration : current + seconds))
        player.seek(
            to: CMTime(seconds: target, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.refreshPlaybackState() }
        }
    }

    func seek(to seconds: Double) {
        guard let player = player, seconds.isFinite else { return }
        player.seek(
            to: CMTime(seconds: max(0, seconds), preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.refreshPlaybackState() }
        }
    }

    func updateNowPlaying(rate: Double? = nil) {
        publishNowPlaying(rate: rate)
    }

    private func refreshPlaybackState() {
        guard let player = player else {
            isPlaying = false
            return
        }

        isPlaying = player.timeControlStatus == .playing || player.rate > 0
        let current = CMTimeGetSeconds(player.currentTime())
        if current.isFinite { elapsed = max(0, current) }

        if let item = player.currentItem {
            let length = CMTimeGetSeconds(item.duration)
            if length.isFinite && length > 0 { duration = length }
        }

        publishNowPlaying()
    }

    private func publishNowPlaying(rate overrideRate: Double? = nil) {
        guard player != nil else { return }

        var information: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "VOLT MEDIA",
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: overrideRate ?? (isPlaying ? 1.0 : 0.0),
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0
        ]

        if duration > 0 {
            information[MPMediaItemPropertyPlaybackDuration] = duration
        }

        MPNowPlayingInfoCenter.default().nowPlayingInfo = information
    }

    private func recover(_ failedPlayer: AVPlayer, error: Error?) {
        guard failedPlayer === player, recoveryAttempts == 0 else {
            playbackError = error?.localizedDescription ?? "Playback failed."
            refreshPlaybackState()
            return
        }

        let shouldResume = failedPlayer.rate > 0 || isPlaying
        let position = failedPlayer.currentTime()
        recoveryAttempts += 1
        playbackError = "Playback interrupted. Attempting one recovery."

        failedPlayer.seek(
            to: position,
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { [weak self, weak failedPlayer] finished in
            DispatchQueue.main.async {
                guard let self = self, let activePlayer = failedPlayer,
                      activePlayer === self.player, finished else { return }
                self.playbackError = nil
                if shouldResume { activePlayer.play() }
                self.refreshPlaybackState()
            }
        }
    }

    private func configureRemoteCommands() {
        guard !remoteCommandsConfigured else { return }
        remoteCommandsConfigured = true

        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.isEnabled = true
        commands.pauseCommand.isEnabled = true
        commands.togglePlayPauseCommand.isEnabled = true
        commands.skipForwardCommand.isEnabled = true
        commands.skipBackwardCommand.isEnabled = true
        commands.skipForwardCommand.preferredIntervals = [NSNumber(value: 15)]
        commands.skipBackwardCommand.preferredIntervals = [NSNumber(value: 15)]
        commands.changePlaybackPositionCommand.isEnabled = true

        commands.playCommand.addTarget { [weak self] _ in
            guard let self = self, self.player != nil else { return .commandFailed }
            DispatchQueue.main.async { self.resume() }
            return .success
        }
        commands.pauseCommand.addTarget { [weak self] _ in
            guard let self = self, self.player != nil else { return .commandFailed }
            DispatchQueue.main.async { self.pause() }
            return .success
        }
        commands.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self = self, self.player != nil else { return .commandFailed }
            DispatchQueue.main.async { self.togglePlayback() }
            return .success
        }
        commands.skipForwardCommand.addTarget { [weak self] _ in
            guard let self = self, self.player != nil else { return .commandFailed }
            DispatchQueue.main.async { self.seek(by: 15) }
            return .success
        }
        commands.skipBackwardCommand.addTarget { [weak self] _ in
            guard let self = self, self.player != nil else { return .commandFailed }
            DispatchQueue.main.async { self.seek(by: -15) }
            return .success
        }
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let self = self,
                  let positionEvent = event as? MPChangePlaybackPositionCommandEvent,
                  self.player != nil else { return .commandFailed }
            DispatchQueue.main.async { self.seek(to: positionEvent.positionTime) }
            return .success
        }
    }

    private func observeAudioSession() {
        let interruption = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let self = self,
                  let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }

            if type == .began {
                self.wasPlayingBeforeInterruption = self.isPlaying
                self.pause()
            } else if type == .ended {
                let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
                if self.wasPlayingBeforeInterruption && options.contains(.shouldResume) {
                    self.resume()
                }
                self.wasPlayingBeforeInterruption = false
            }
        }
        sessionNotificationTokens.append(interruption)

        let routeChange = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let self = self,
                  let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else { return }

            // Do not unexpectedly switch private headphone audio to the phone speaker.
            if reason == .oldDeviceUnavailable && self.isPlaying {
                self.pause()
            }
        }
        sessionNotificationTokens.append(routeChange)
    }

    deinit {
        removePlaybackObservers()
        sessionNotificationTokens.forEach { NotificationCenter.default.removeObserver($0) }
    }
}
