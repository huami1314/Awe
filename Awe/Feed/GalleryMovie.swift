// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import ImageIO
import CoreGraphics

enum GalleryMovie {
    struct Result: Sendable {
        let url: URL
        let hasSound: Bool
    }

    private enum Failure: LocalizedError {
        case frame, writer, sound
        var errorDescription: String? {
            switch self {
            case .frame: return "图片无法解码，未保存视频"
            case .writer: return "合成视频失败，请检查可用空间"
            case .sound: return "没有可用配乐"
            }
        }
    }

    private static let width = 1080, height = 1920

    static func make(images: [URL], music: URL?, folder: URL) async throws -> Result {
        guard !images.isEmpty else { throw Failure.frame }
        let silent = folder.appendingPathComponent("slides.mp4")
        try await encode(images, to: silent)
        if let music {
            let mixed = folder.appendingPathComponent("gallery.mp4")
            do {
                try await mix(silent, music: music, to: mixed)
                return Result(url: mixed, hasSound: true)
            } catch { try Task.checkCancellation() }
        }
        return Result(url: silent, hasSound: false)
    }

    private static func encode(_ images: [URL], to output: URL) async throws {
        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
        ])
        guard writer.canAdd(input) else { throw Failure.writer }
        writer.add(input)
        guard writer.startWriting() else { throw Failure.writer }
        writer.startSession(atSourceTime: .zero)
        defer { if writer.status == .writing { writer.cancelWriting() } }
        guard let pool = adapter.pixelBufferPool else { throw Failure.writer }
        for (i, url) in images.enumerated() {
            try Task.checkCancellation()
            let buffer = try autoreleasepool { try frame(url, pool: pool) }
            // 静态图每秒一帧，避免为同一张图反复解码。
            for tick in 0..<3 {
                var waits = 0
                while !input.isReadyForMoreMediaData {
                    guard writer.status == .writing, waits < 1500 else { throw Failure.writer }
                    try await Task.sleep(for: .milliseconds(10))
                    waits += 1
                }
                let time = CMTime(value: Int64(i * 3 + tick), timescale: 1)
                guard adapter.append(buffer, withPresentationTime: time) else { throw Failure.writer }
            }
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(images.count * 3), timescale: 1))
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw Failure.writer }
    }

    private static func frame(_ url: URL, pool: CVPixelBufferPool) throws -> CVPixelBuffer {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: height] as CFDictionary
        var pixel: CVPixelBuffer?
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixel) == kCVReturnSuccess,
              let pixel, CVPixelBufferLockBaseAddress(pixel, []) == kCVReturnSuccess else { throw Failure.frame }
        defer { CVPixelBufferUnlockBaseAddress(pixel, []) }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixel),
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { throw Failure.frame }
        let w = CGFloat(width), h = CGFloat(height)
        let scale = min(w / CGFloat(image.width), h / CGFloat(image.height))
        let x = CGFloat(image.width) * scale, y = CGFloat(image.height) * scale
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: (w - x) / 2, y: (h - y) / 2, width: x, height: y))
        return pixel
    }

    private static func mix(_ video: URL, music: URL, to output: URL) async throws {
        let source = AVURLAsset(url: video), audio = AVURLAsset(url: music)
        let composition = AVMutableComposition()
        guard let v = try await source.loadTracks(withMediaType: .video).first,
              let a = try await audio.loadTracks(withMediaType: .audio).first,
              let pictures = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let sound = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw Failure.sound }
        let length = try await source.load(.duration)
        let range = try await a.load(.timeRange)
        guard range.duration.seconds.isFinite, range.duration.seconds > 0.1 else { throw Failure.sound }
        try pictures.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: v, at: .zero)
        var cursor = CMTime.zero
        while cursor < length {
            try Task.checkCancellation()
            let part = min(range.duration, length - cursor)
            try sound.insertTimeRange(CMTimeRange(start: range.start, duration: part), of: a, at: cursor)
            cursor = cursor + part
        }
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else { throw Failure.sound }
        try await exporter.export(to: output, as: .mp4)
    }
}
