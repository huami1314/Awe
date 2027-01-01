// SPDX-License-Identifier: GPL-3.0-only
import AVKit
import AweCore

/// 直播由 FLV 播放器提供样本，直接把正在播放的显示层交给系统小窗。
@MainActor
@Observable
final class LivePiP: NSObject, @MainActor AVPictureInPictureControllerDelegate, @MainActor AVPictureInPictureSampleBufferPlaybackDelegate {
    private var controller: AVPictureInPictureController?
    private(set) var active = false
    private var paused = false
    var onPlay: ((Bool) -> Void)?
    private(set) var stopped = 0
    private(set) var failure: String?

    func prepare(_ player: LivePlayer) -> Bool {
        if controller != nil { return true }
        guard AVPictureInPictureController.isPictureInPictureSupported(),
              let layer = player.layer as? AVSampleBufferDisplayLayer else { return false }
        let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: layer, playbackDelegate: self)
        let pip = AVPictureInPictureController(contentSource: source)
        pip.delegate = self
        pip.requiresLinearPlayback = true
        pip.canStartPictureInPictureAutomaticallyFromInline = true
        controller = pip
        return true
    }

    func start() -> Bool {
        guard let controller, controller.isPictureInPicturePossible else { return false }
        controller.startPictureInPicture()
        return true
    }

    func reset() {
        controller?.canStartPictureInPictureAutomaticallyFromInline = false
        controller?.delegate = nil
        controller?.stopPictureInPicture()
        controller = nil
        active = false
        onPlay = nil
        failure = nil
    }

    func setPaused(_ value: Bool) {
        paused = value
        controller?.invalidatePlaybackState()
    }

    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) { active = true }
    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        active = false
        stopped += 1
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        active = false
        failure = error.localizedDescription
        stopped += 1
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
        done(true)
    }
    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        onPlay?(playing)
    }
    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .zero, duration: .positiveInfinity)
    }
    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { paused }
    func pictureInPictureController(_ controller: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}
    func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion done: @escaping () -> Void) { done() }
}
