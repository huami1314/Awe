// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import CoreMedia

/// 直播拉流。抖音的直播线路现在基本是 H.265，HLS 里的 H.265 系统播放器只出声不出画，
/// 所以走 FLV：一条 HTTP 长连接，拆出压缩数据，直接交给系统硬解和音画同步。
final class DYLiveFLV: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    enum State: Sendable { case waiting, playing, failed }

    let layer = AVSampleBufferDisplayLayer()
    /// 都在主线程回调
    var onState: (@MainActor (Int, State) -> Void)?
    var onSize: (@MainActor (Int, CGSize) -> Void)?
    /// 换线清空显示层时回调，避免复用播放层时把上一场的 ready 状态当成新房间首帧
    var onCleared: (@MainActor (Int) -> Void)?

    // 以下全部只在 queue 上碰
    private let queue = DispatchQueue(label: "awe.live", qos: .userInitiated)
    private let video: AVSampleBufferVideoRenderer
    private let audio = AVSampleBufferAudioRenderer()
    private let sync = AVSampleBufferRenderSynchronizer()
    private var session: URLSession?
    private var streams: [URL] = []
    private var generation = 0
    private var attempt = 0
    private var nextStream = 0
    private var buffer = Data()
    private var skippedHeader = false
    private var videoFormat: CMVideoFormatDescription?
    private var audioFormat: CMAudioFormatDescription?
    private var audioConfig = Data()
    /// 一包声音多长，按采样数算
    private var packetLength = CMTime(value: 1024, timescale: 48000)
    /// 下一包声音该接在哪
    private var nextAudio: CMTime?
    private var hasKeyframe = false
    /// 后台只播放音频，视频压缩帧留给前台恢复。
    private var backgroundAudioOnly = false
    /// 回前台恢复正常画面时，等下一个关键帧接上
    private var awaitingKeyframe = false
    private var keyframeWait = 0.0
    /// 回前台清空画面缓冲期间先不往渲染器塞帧，等 flush 完成后整体补进 GOP
    private var flushPending = false
    private var flushToken = 0
    /// 保留覆盖播放时钟的关键帧及后续压缩帧。网络可能领先播放数个 GOP。
    private var cachedGOP: [CMSampleBuffer] = []
    private var keyframes: [Int] = []
    private var cachedBytes = 0
    private let gopLimit = 600
    private let cacheByteLimit = 24 * 1024 * 1024
    /// 刚重建画面后给解码器一点恢复时间，期间不因为残留的 failed/flush 状态再次清帧
    private var rendererGraceUntil = Date.distantPast
    private var failedReplayTime = 0.0
    private var first: Double?
    private var last = 0.0
    private var isPlaying = false
    private var timer: DispatchSourceTimer?
    private var lastVideoPTS = -Double.infinity
    private var lastVideoProgress = ContinuousClock.now
    private var startedThisConnection = false
    private var connectionStarted = ContinuousClock.now
    private var lastClockTime = 0.0
    private var lastClockProgress = ContinuousClock.now
    private var closed = false
    private var heldAt: Date?
    private var dark = 0.0
    #if DEBUG
    private var beats = 0
    #endif

    /// 攒够这么多秒再开播 / 落后超过这么多就稍微加速追上
    private static let startBuffer = 0.25, rebuffer = 0.5, maxLag = 4.0
    /// 首条线路迟迟不给配置、视频包或画面时尽快换线，避免一直停在封面上等满 4 秒。
    private static let startupConfigTimeout: Duration = .milliseconds(1500)
    private static let startupVideoTimeout: Duration = .milliseconds(2500)
    private static let startupPictureTimeout: Duration = .milliseconds(3000)

    override init() {
        video = layer.sampleBufferRenderer
        super.init()
        layer.videoGravity = .resizeAspectFill
        // 直播自己控制首播和再缓冲水位，避免同步器再等一轮音视频数据。
        sync.delaysRateChangeUntilHasSufficientMediaData = false
        sync.addRenderer(video)
        sync.addRenderer(audio)
        audio.audioTimePitchAlgorithm = .timeDomain
    }

    func open(_ urls: [URL], suspended: Bool, generation: Int) {
        queue.async { [self] in
            // connect 会断开旧连接并重置音画时钟。
            timer?.cancel()
            self.generation = generation
            streams = urls
            attempt = 0
            nextStream = 0
            closed = false
            heldAt = suspended ? .now : nil
            backgroundAudioOnly = false
            connect(clearPicture: true)
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 0.25, repeating: 0.25)
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            timer = t
        }
    }

    func close() {
        queue.async { [self] in
            closed = true
            timer?.cancel()
            timer = nil
            session?.invalidateAndCancel()
            session = nil
            heldAt = nil
            backgroundAudioOnly = false
            reset(clearPicture: true)
        }
    }

    func setMuted(_ muted: Bool) {
        queue.async { [self] in audio.isMuted = muted }
    }

    /// 停住时画面留在最后一帧，数据照收；停得久了就重新连
    func hold(_ on: Bool) {
        queue.async { [self] in
            guard !closed, on != (heldAt != nil) else { return }
            if on {
                heldAt = .now
                sync.rate = 0
                return
            }
            let since = heldAt.map { Date.now.timeIntervalSince($0) } ?? 0
            heldAt = nil
            if audio.status == .failed { connect(); return }
            guard isPlaying else { return }
            // 短时间暂停直接从原时钟接着放；停得久了重新连，避免跳时间时视频等关键帧而声音先走造成不同步
            if since > 1.5 { connect(); return }
            sync.rate = 1
        }
    }

    /// 退到后台期间只保留音频，减少画面渲染器堆积
    func enterBackgroundAudio() {
        queue.async { [self] in
            guard !closed, !backgroundAudioOnly else { return }
            backgroundAudioOnly = true
            flushVideo()
        }
    }

    /// 快速切回时复用正在进行的 flush，完成回调负责补帧。
    func resumeForeground() {
        queue.async { [self] in
            guard !closed, !streams.isEmpty else { return }
            let wasBackground = backgroundAudioOnly
            backgroundAudioOnly = false
            if let held = heldAt {
                let since = Date.now.timeIntervalSince(held)
                heldAt = nil
                if since > 1.5 || audio.status == .failed {
                    attempt = 0
                    connect()
                    return
                }
                sync.rate = 1
            }
            if wasBackground, !flushPending {
                if video.status == .failed || video.requiresFlushToResumeDecoding {
                    flushVideo()
                } else {
                    enqueueReplayGOP()
                }
            }
        }
    }

    private func flushVideo() {
        guard !flushPending else { return }
        flushPending = true
        awaitingKeyframe = false
        keyframeWait = 0
        flushToken += 1
        let token = flushToken
        // 保留当前定格画面，只清掉排队里的旧帧
        video.flush(removingDisplayedImage: false) { [weak self] in
            guard let self else { return }
            self.queue.async { [weak self] in
                guard let self, !self.closed, token == self.flushToken else { return }
                self.flushPending = false
                if !self.backgroundAudioOnly { self.enqueueReplayGOP() }
            }
        }
    }

    /// 用时钟之前的帧重建解码器，只显示赶得上当前音频的画面。
    private func enqueueReplayGOP() {
        rendererGraceUntil = Date.now.addingTimeInterval(1)
        guard !cachedGOP.isEmpty else {
            awaitingKeyframe = true
            keyframeWait = 0
            return
        }
        awaitingKeyframe = false
        keyframeWait = 0
        let now = sync.currentTime().seconds
        let start = keyframes.last { cachedGOP[$0].presentationTimeStamp.seconds <= now } ?? 0
        // 按解码顺序重建参考帧，第一帧未过期的画面就交给同步时钟显示。
        for sample in cachedGOP[start...] {
            let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            let onTime = pts.isFinite && pts >= now
            if let copy = Self.replaySample(sample, display: onTime) { video.enqueue(copy) }
        }
    }

    // MARK: 连接

    private func connect(clearPicture: Bool = false) {
        session?.invalidateAndCancel()
        session = nil
        guard !closed else { return }
        guard !streams.isEmpty, attempt < max(3, streams.count) else {
            timer?.cancel()
            timer = nil
            sync.rate = 0
            report(.failed)
            return
        }
        let url = streams[nextStream]
        nextStream = (nextStream + 1) % streams.count
        dark = 0
        attempt += 1
        reset(clearPicture: clearPicture)
        report(.waiting)
        let q = OperationQueue()
        q.underlyingQueue = queue
        q.maxConcurrentOperationCount = 1
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.timeoutIntervalForRequest = 10
        c.httpAdditionalHeaders = DYMedia.liveHeaders
        let s = URLSession(configuration: c, delegate: self, delegateQueue: q)
        session = s
        s.dataTask(with: url).resume()
        DYLiveModel.log("DDLIVE open \(url.lastPathComponent)")
    }

    private func reset(clearPicture: Bool) {
        buffer.removeAll(keepingCapacity: true)
        skippedHeader = false
        videoFormat = nil
        audioFormat = nil
        audioConfig = Data()
        restartClock(clearPicture: clearPicture)
    }

    private func restartClock(clearPicture: Bool = false) {
        hasKeyframe = false
        awaitingKeyframe = false
        keyframeWait = 0
        flushPending = false
        flushToken += 1
        rendererGraceUntil = .distantPast
        failedReplayTime = 0
        clearReplayCache()
        first = nil
        lastVideoPTS = -.infinity
        lastVideoProgress = .now
        startedThisConnection = false
        connectionStarted = .now
        lastClockTime = 0
        lastClockProgress = .now
        last = 0
        nextAudio = nil
        isPlaying = false
        sync.setRate(0, time: .zero)
        if clearPicture {
            let token = generation
            Task { @MainActor [weak self] in self?.onCleared?(token) }
            video.flush(removingDisplayedImage: true) {}
        } else {
            video.flush()
        }
        audio.flush()
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let ok = (r as? HTTPURLResponse).map { $0.statusCode == 200 } ?? false
        if !ok { DYLiveModel.log("DDLIVE http \((r as? HTTPURLResponse)?.statusCode ?? 0)") }
        completionHandler(ok ? .allow : .cancel)
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive d: Data) {
        guard s === session else { return }
        buffer.append(d)
        parse()
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
        guard s === session, !closed else { return }
        DYLiveModel.log("DDLIVE end \(e?.localizedDescription ?? "eof")")
        // 断了：主播下播或线路抖动，换下一条再试
        let delay = attempt < streams.count ? 0.15 : 0.6
        queue.asyncAfter(deadline: .now() + delay) { [weak self, weak s] in
            guard let self, let s, s === self.session else { return }
            self.connect()
        }
    }

    // MARK: 拆包

    private func parse() {
        buffer.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
            var i = 0
            if !skippedHeader {
                guard p.count >= 13 else { return }
                i = 13
                skippedHeader = true
            }
            func u24(_ o: Int) -> Int { Int(p[o]) << 16 | Int(p[o + 1]) << 8 | Int(p[o + 2]) }
            while i + 11 <= p.count {
                let size = u24(i + 1)
                guard i + 11 + size + 4 <= p.count else { break }
                let ms = u24(i + 4) | Int(p[i + 7]) << 24
                let body = UnsafeRawBufferPointer(rebasing: p[(i + 11)..<(i + 11 + size)])
                if p[i] == 9 { readVideo(body, ms) } else if p[i] == 8 { readAudio(body, ms) }
                i += 11 + size + 4
            }
            consumed = i
        }
        if consumed > 0 { buffer.removeSubrange(buffer.startIndex..<(buffer.startIndex + consumed)); consumed = 0 }
    }
    private var consumed = 0

    private func readVideo(_ b: UnsafeRawBufferPointer, _ ms: Int) {
        guard b.count > 5 else { return }
        let key: Bool, isHEVC: Bool, type: Int, head: Int
        var offset = 0
        if b[0] & 0x80 != 0 {
            // 新版 FLV：四字符编码名
            key = (b[0] >> 4) & 7 == 1
            isHEVC = b[1] == 0x68
            let t = Int(b[0] & 0x0f)
            if t == 0 { type = 0; head = 5 } else if t == 1, b.count > 8 { type = 1; head = 8; offset = signed24(b, 5) } else if t == 3 { type = 1; head = 5 } else { return }
        } else {
            let codec = b[0] & 0x0f
            guard codec == 7 || codec == 12 else { return }
            key = b[0] >> 4 == 1
            isHEVC = codec == 12
            type = Int(b[1])
            head = 5
            offset = signed24(b, 2)
        }
        let body = UnsafeRawBufferPointer(rebasing: b[head...])
        if type == 0 {
            guard let f = isHEVC ? Self.hevcFormat(body) : Self.avcFormat(body) else { return }
            videoFormat = f
            let d = CMVideoFormatDescriptionGetPresentationDimensions(f, usePixelAspectRatio: true, useCleanAperture: true)
            DYLiveModel.log("DDLIVE video \(isHEVC ? "hevc" : "avc") \(Int(d.width))x\(Int(d.height))")
            Task { @MainActor [weak self, generation] in self?.onSize?(generation, d) }
            return
        }
        guard type == 1, let format = videoFormat, !body.isEmpty else { return }
        checkJump(ms)
        if awaitingKeyframe {
            guard key else { return }
            awaitingKeyframe = false
            keyframeWait = 0
        }
        guard hasKeyframe || key else { return }
        hasKeyframe = true
        guard let block = Self.block(body) else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: Int64(ms + offset), timescale: 1000),
                                        decodeTimeStamp: CMTime(value: Int64(ms), timescale: 1000))
        var size = body.count, out: CMSampleBuffer?
        CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1,
                                  sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &out)
        guard let out else { return }
        if !key, let a = CMSampleBufferGetSampleAttachmentsArray(out, createIfNecessary: true), CFArrayGetCount(a) > 0 {
            let d = unsafeBitCast(CFArrayGetValueAtIndex(a, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(d, Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        if timing.presentationTimeStamp.seconds > lastVideoPTS {
            lastVideoPTS = timing.presentationTimeStamp.seconds
            lastVideoProgress = .now
        }
        rememberVideo(out, key: key)
        defer { arrived(Double(ms) / 1000) }
        guard !backgroundAudioOnly, !flushPending else { return }
        if Date.now >= rendererGraceUntil, video.status == .failed || video.requiresFlushToResumeDecoding {
            flushVideo()
            return
        }
        video.enqueue(out)
    }

    private func clearReplayCache() {
        cachedGOP.removeAll(keepingCapacity: true)
        keyframes.removeAll(keepingCapacity: true)
        cachedBytes = 0
    }

    private func rememberVideo(_ sample: CMSampleBuffer, key: Bool) {
        guard key || !cachedGOP.isEmpty else { return }
        if key { keyframes.append(cachedGOP.count) }
        cachedGOP.append(sample)
        cachedBytes += sample.totalSampleSize
        let now = key ? sync.currentTime().seconds : nil
        // 只按整组淘汰，避免缓存从无法解码的差分帧开始。
        while keyframes.count > 1 {
            let next = keyframes[1]
            let expired = now.map { cachedGOP[next].presentationTimeStamp.seconds <= $0 } ?? false
            guard expired || cachedGOP.count > gopLimit || cachedBytes > cacheByteLimit else { break }
            for frame in cachedGOP.prefix(next) { cachedBytes -= frame.totalSampleSize }
            cachedGOP.removeFirst(next)
            keyframes = keyframes.dropFirst().map { $0 - next }
        }
        if cachedGOP.count > gopLimit || cachedBytes > cacheByteLimit { clearReplayCache() }
    }

    /// 复制帧并按需标记只解码不显示，用来重建参考帧
    private static func replaySample(_ sample: CMSampleBuffer, display: Bool) -> CMSampleBuffer? {
        var copy: CMSampleBuffer?
        guard CMSampleBufferCreateCopy(allocator: nil, sampleBuffer: sample, sampleBufferOut: &copy) == noErr, let copy else { return nil }
        guard !display else { return copy }
        guard let a = CMSampleBufferGetSampleAttachmentsArray(copy, createIfNecessary: true), CFArrayGetCount(a) > 0 else { return copy }
        let d = unsafeBitCast(CFArrayGetValueAtIndex(a, 0), to: CFMutableDictionary.self)
        CFDictionarySetValue(d, Unmanaged.passUnretained(kCMSampleAttachmentKey_DoNotDisplay).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        return copy
    }

    private func readAudio(_ b: UnsafeRawBufferPointer, _ ms: Int) {
        guard b.count > 2, b[0] >> 4 == 10 else { return }
        let body = UnsafeRawBufferPointer(rebasing: b[2...])
        if b[1] == 0 { setAudioFormat(Data(body)); return }
        // 有画面的流等第一个关键帧，声音不抢跑
        guard let format = audioFormat, hasKeyframe, let block = Self.block(body) else { return }
        var packet = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(body.count)), out: CMSampleBuffer?
        // 流里的时间只精确到毫秒，一包却是 21.33 毫秒：照着排，每两包之间不是缺一点就是叠一点，每秒响四十多下，听着就是电流声。
        // 所以按采样数一包接一包排，只有和流里的时间差得多了（丢包、重推流）才重新对一次
        let stamp = Double(ms) / 1000
        var at = nextAudio ?? CMTime(seconds: stamp, preferredTimescale: packetLength.timescale)
        if abs(at.seconds - stamp) > 0.08 {
            DYLiveModel.log("DDLIVE audio resync \(Int((stamp - at.seconds) * 1000))ms")
            at = CMTime(seconds: stamp, preferredTimescale: packetLength.timescale)
        }
        nextAudio = at + packetLength
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
                                                             presentationTimeStamp: at, packetDescriptions: &packet, sampleBufferOut: &out)
        if let out { audio.enqueue(out) }
        arrived(Double(ms) / 1000)
    }

    private func signed24(_ b: UnsafeRawBufferPointer, _ i: Int) -> Int {
        let v = Int(b[i]) << 16 | Int(b[i + 1]) << 8 | Int(b[i + 2])
        return v & 0x800000 != 0 ? v - 0x1000000 : v
    }

    private static func block(_ b: UnsafeRawBufferPointer) -> CMBlockBuffer? {
        var out: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: b.count, blockAllocator: nil, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: b.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &out) == noErr,
              let out, let base = b.baseAddress,
              CMBlockBufferReplaceDataBytes(with: base, blockBuffer: out, offsetIntoDestination: 0, dataLength: b.count) == noErr else { return nil }
        return out
    }

    // MARK: 编码参数

    private static func avcFormat(_ b: UnsafeRawBufferPointer) -> CMVideoFormatDescription? {
        guard b.count > 7 else { return nil }
        var sets: [[UInt8]] = [], i = 5
        for mask in [UInt8(0x1f), 0xff] {
            guard i < b.count else { return nil }
            let n = Int(b[i] & mask)
            i += 1
            for _ in 0..<n { guard let s = nal(b, &i) else { return nil }; sets.append(s) }
        }
        return withPointers(sets) { p, sizes, n in
            var f: CMFormatDescription?
            CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: n, parameterSetPointers: p, parameterSetSizes: sizes,
                                                                nalUnitHeaderLength: Int32(b[4] & 3) + 1, formatDescriptionOut: &f)
            return f
        }
    }

    private static func hevcFormat(_ b: UnsafeRawBufferPointer) -> CMVideoFormatDescription? {
        guard b.count > 23 else { return nil }
        var sets: [[UInt8]] = [], i = 23
        for _ in 0..<Int(b[22]) {
            guard i + 3 <= b.count else { return nil }
            let type = b[i] & 0x3f, n = Int(b[i + 1]) << 8 | Int(b[i + 2])
            i += 3
            // 只要 VPS / SPS / PPS
            for _ in 0..<n { guard let s = nal(b, &i) else { return nil }; if (32...34).contains(type) { sets.append(s) } }
        }
        return withPointers(sets) { p, sizes, n in
            var f: CMFormatDescription?
            CMVideoFormatDescriptionCreateFromHEVCParameterSets(allocator: nil, parameterSetCount: n, parameterSetPointers: p, parameterSetSizes: sizes,
                                                                nalUnitHeaderLength: Int32(b[21] & 3) + 1, extensions: nil, formatDescriptionOut: &f)
            return f
        }
    }

    private static func nal(_ b: UnsafeRawBufferPointer, _ i: inout Int) -> [UInt8]? {
        guard i + 2 <= b.count else { return nil }
        let n = Int(b[i]) << 8 | Int(b[i + 1])
        guard n > 0, i + 2 + n <= b.count else { return nil }
        defer { i += 2 + n }
        return Array(b[(i + 2)..<(i + 2 + n)])
    }

    private static func withPointers(_ sets: [[UInt8]], _ body: (UnsafePointer<UnsafePointer<UInt8>>, UnsafePointer<Int>, Int) -> CMFormatDescription?) -> CMFormatDescription? {
        guard !sets.isEmpty else { return nil }
        let flat = sets.flatMap { $0 }, sizes = sets.map(\.count)
        return flat.withUnsafeBufferPointer { f in
            var at = 0
            let p = sizes.map { n in defer { at += n }; return f.baseAddress! + at }
            return body(p, sizes, sets.count)
        }
    }

    /// AAC：把参数包成 ES 描述，让系统自己认是普通 AAC 还是 HE-AAC
    private func setAudioFormat(_ asc: Data) {
        guard !asc.isEmpty, asc.count < 80, asc != audioConfig else { return }
        let specific = [UInt8](arrayLiteral: 0x05, UInt8(asc.count)) + asc
        let config = [UInt8](arrayLiteral: 0x40, 0x15, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0) + specific
        let body = [UInt8](arrayLiteral: 0, 0, 0, 0x04, UInt8(config.count)) + config + [0x06, 0x01, 0x02]
        let esds = [UInt8](arrayLiteral: 0x03, UInt8(body.count)) + body
        var d = AudioStreamBasicDescription(), size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size), f: CMAudioFormatDescription?
        guard AudioFormatGetProperty(kAudioFormatProperty_ASBDFromESDS, UInt32(esds.count), esds, &size, &d) == noErr,
              CMAudioFormatDescriptionCreate(allocator: nil, asbd: &d, layoutSize: 0, layout: nil, magicCookieSize: esds.count, magicCookie: esds,
                                             extensions: nil, formatDescriptionOut: &f) == noErr else { DYLiveModel.log("DDLIVE audio config rejected"); return }
        audioFormat = f
        audioConfig = asc
        packetLength = CMTime(value: CMTimeValue(d.mFramesPerPacket > 0 ? d.mFramesPerPacket : 1024), timescale: CMTimeScale(d.mSampleRate))
        nextAudio = nil
        DYLiveModel.log("DDLIVE audio \(Int(d.mSampleRate)) ch=\(d.mChannelsPerFrame) frames=\(d.mFramesPerPacket)")
    }

    // MARK: 时钟

    /// 主播重推流时时间戳会跳，跳了就从新的位置重来
    private func checkJump(_ ms: Int) {
        let t = Double(ms) / 1000
        if first != nil, abs(t - last) > 6 { restartClock() }
    }

    private func arrived(_ t: Double) {
        if first == nil { first = t }
        if backgroundAudioOnly, t > last { lastVideoProgress = .now }
        last = max(last, t)
        guard !isPlaying, heldAt == nil, let first, last - first >= Self.startBuffer else { return }
        let now = sync.currentTime().seconds
        // 第一次从最早的画面开始；中途卡住后从停住的地方接着放
        let from = now >= first && now < last ? now : first
        let required = now > 0 ? Self.rebuffer : Self.startBuffer
        guard last - from >= required else { return }
        sync.setRate(1, time: CMTime(seconds: from, preferredTimescale: 1000))
        isPlaying = true
        startedThisConnection = true
        lastClockTime = from
        lastClockProgress = .now
        report(.playing)
    }

    private func tick() {
        guard !closed, session != nil else { return }
        if heldAt != nil {
            lastVideoProgress = .now
            lastClockProgress = .now
            connectionStarted = .now
            return
        }
        if !startedThisConnection {
            let waited = connectionStarted.duration(to: .now)
            let limit: Duration
            let stage: String
            if lastVideoPTS.isInfinite {
                if videoFormat == nil {
                    limit = Self.startupConfigTimeout
                    stage = "config"
                } else {
                    limit = Self.startupVideoTimeout
                    stage = "video"
                }
            } else {
                limit = Self.startupPictureTimeout
                stage = "picture"
            }
            if waited >= limit {
                DYLiveModel.log("DDLIVE startup timeout stage=\(stage)")
                connect()
                return
            }
        }
        if awaitingKeyframe {
            keyframeWait += 0.25
            if keyframeWait > 3 {
                DYLiveModel.log("DDLIVE foreground no keyframe, reconnect")
                awaitingKeyframe = false
                keyframeWait = 0
                connect()
                return
            }
        }
        // 即使连接还在收数据，关键帧、视频时间戳或渲染时钟也可能一直停住。
        if lastVideoProgress.duration(to: .now) >= .seconds(4) {
            connect()
            return
        }
        let needsRecovery = video.status == .failed || video.requiresFlushToResumeDecoding
        if isPlaying {
            let now = sync.currentTime().seconds
            if now > lastClockTime {
                lastClockTime = now
                lastClockProgress = .now
                if let first, now - first >= 1, backgroundAudioOnly || (layer.isReadyForDisplay && !needsRecovery) {
                    attempt = 0
                }
            } else if lastClockProgress.duration(to: .now) >= .seconds(3) {
                connect()
                return
            }
            let left = last - now
            if left < 0.05 {
                // 放空了，停住等数据
                sync.rate = 0
                isPlaying = false
                first = sync.currentTime().seconds
                report(.waiting)
            } else if left > Self.maxLag, sync.rate == 1 { sync.rate = 1.1 } else if left < 1.5, sync.rate > 1 { sync.rate = 1 }
        }
        if !backgroundAudioOnly, needsRecovery, !flushPending {
            failedReplayTime += 0.25
            if failedReplayTime > 1.5 {
                DYLiveModel.log("DDLIVE video failed, reconnect")
                failedReplayTime = 0
                connect()
                return
            }
        } else if !needsRecovery {
            failedReplayTime = 0
        }
        // 声音在走、画面一直不出来：换一条线路
        dark = isPlaying && !backgroundAudioOnly && videoFormat != nil && !layer.isReadyForDisplay ? dark + 0.25 : 0
        if dark > 3 {
            DYLiveModel.log("DDLIVE no picture, next")
            connect()
            return
        }
        #if DEBUG
        beats += 1
        if beats % 12 == 0 { DYLiveModel.log("DDLIVE state=\(video.status.rawValue) err=\(video.error?.localizedDescription ?? "-") flush=\(video.requiresFlushToResumeDecoding) ready=\(video.isReadyForMoreMediaData) t=\(sync.currentTime().seconds) last=\(last) rate=\(sync.rate) frame=\(layer.frame) up=\(layer.superlayer != nil) shown=\(layer.isReadyForDisplay)") }
        #endif
    }

    private func report(_ s: State) {
        Task { @MainActor [weak self, generation] in self?.onState?(generation, s) }
    }
}
