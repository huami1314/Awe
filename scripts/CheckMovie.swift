// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

@main
struct CheckMovie {
    static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let images = [folder.appendingPathComponent("a.png"), folder.appendingPathComponent("b.png")]
        for (i, url) in images.enumerated() {
            let context = CGContext(data: nil, width: 64, height: 96, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(gray: CGFloat(i), alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 96))
            let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(dest, context.makeImage()!, nil)
            precondition(CGImageDestinationFinalize(dest))
        }
        let music = folder.appendingPathComponent("test.caf")
        do {
            let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
            let file = try AVAudioFile(forWriting: music, settings: format.settings)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)!
            buffer.frameLength = 44100
            buffer.floatChannelData![0].update(repeating: 0, count: 44100)
            try file.write(from: buffer)
        }
        let result = try await GalleryMovie.make(images: images, music: music, folder: folder)
        precondition(result.hasSound)
        for url in [folder.appendingPathComponent("slides.mp4"), result.url] {
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let sound = try await asset.loadTracks(withMediaType: .audio)
            precondition(abs(duration.seconds - 6) < 0.15 && tracks.count == 1)
            precondition(sound.count == (url == result.url ? 1 : 0))
            let size = try await tracks[0].load(.naturalSize)
            precondition(size == CGSize(width: 1080, height: 1920))
        }
        print("Gallery MP4 checks passed (silent, looped audio, duration, resolution)")
    }
}
