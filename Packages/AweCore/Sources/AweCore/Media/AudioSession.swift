// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import Combine

/// 直播、视频和后台听共用同一个系统音频会话。
public enum AudioSession {
    public enum Event {
        case interrupted
        case ended(shouldResume: Bool)
        case outputLost
    }

    public static let events: AnyPublisher<Event, Never> = {
        let center = NotificationCenter.default
        let interruptions: AnyPublisher<Event, Never>
        if #available(iOS 27, *) {
            let began = center.publisher(for: AVAudioSession.didBecomeInactiveNotification).compactMap { note -> Event? in
                guard let context = note.userInfo?[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext,
                      context.source == .system else { return nil }
                return context.interruptionContext?.reason == .routeDisconnected ? .outputLost : .interrupted
            }
            let ended = center.publisher(for: AVAudioSession.resumptionRecommendationNotification).map { note in
                let context = note.userInfo?[AVAudioSession.resumptionContextKey] as? AVAudioSession.ResumptionContext
                return Event.ended(shouldResume: context?.recommendation == .shouldResume)
            }
            interruptions = began.merge(with: ended).eraseToAnyPublisher()
        } else {
            interruptions = center.publisher(for: AVAudioSession.interruptionNotification).compactMap { note -> Event? in
                guard let info = note.userInfo, let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: raw) else { return nil }
                if type == .began {
                    let reason = info[AVAudioSessionInterruptionReasonKey] as? UInt
                    return reason == AVAudioSession.InterruptionReason.routeDisconnected.rawValue ? .outputLost : .interrupted
                }
                let options = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                return .ended(shouldResume: options.contains(.shouldResume))
            }.eraseToAnyPublisher()
        }
        let unplugged = center.publisher(for: AVAudioSession.routeChangeNotification).compactMap { note -> Event? in
            guard note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return nil }
            // 通话时听筒和扬声器之间的切换不算拔耳机。
            if let previous = note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription,
               previous.outputs.allSatisfy({ $0.portType == .builtInReceiver || $0.portType == .builtInSpeaker }) { return nil }
            return .outputLost
        }
        return interruptions.merge(with: unplugged).receive(on: DispatchQueue.main).share().eraseToAnyPublisher()
    }()

    private static let lock = NSLock()
    private static var configured = false

    @discardableResult
    static func activate() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        do {
            let session = AVAudioSession.sharedInstance()
            if !configured { try session.setCategory(.playback, mode: .moviePlayback) }
            try session.setActive(true)
            configured = true
            return true
        } catch {
            configured = false
            return false
        }
    }

    /// 通话结束通知可能早于系统释放音频。只在恢复时短暂重试，切页或手动暂停即取消。
    @concurrent public static func reactivate() async -> Bool {
        for delay in [0, 200, 500, 1000] {
            if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
            guard !Task.isCancelled else { return false }
            if activate() { return true }
        }
        return false
    }
}
