import AVFoundation
import SwiftUI

// Course pictures and video stills, loaded off the main thread and kept.

/// Pictures for Home, read off the main thread at the size they're shown and kept in memory.
enum Art {
    nonisolated(unsafe) private static let cache = NSCache<NSString, CGImage>()
    static func have(_ k: String) -> CGImage? { cache.object(forKey: k as NSString) }
    static func course(_ path: String) async -> CGImage? {
        if let c = have(path) { return c }
        return await Task.detached(priority: .utility) {
            guard let s = CGImageSourceCreateWithURL(Library.file(path) as CFURL, nil),
                let i = CGImageSourceCreateThumbnailAtIndex(
                    s, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 900,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                    ] as CFDictionary)
            else { return nil }
            cache.setObject(i, forKey: path as NSString)
            return i
        }.value
    }
    /// The frame where the lecture was left.
    static func frame(_ v: Video, _ t: Double) async -> CGImage? {
        guard let f = v.file, Downloads.has(v) else { return nil }
        let k = "\(f)@\(Int(t))"
        if let c = have(k) { return c }
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: Library.file(f)))
        g.maximumSize = CGSize(width: 1000, height: 700)
        g.appliesPreferredTrackTransform = true
        g.requestedTimeToleranceBefore = CMTime(seconds: 5, preferredTimescale: 600)
        g.requestedTimeToleranceAfter = CMTime(seconds: 5, preferredTimescale: 600)
        guard let i = try? await g.image(at: CMTime(seconds: max(t, v.start + 20), preferredTimescale: 600)).image else {
            return nil
        }
        cache.setObject(i, forKey: k as NSString)
        return i
    }
}

struct Picture: View {
    let key: String, load: () async -> CGImage?
    var from = Alignment.center  // which part to keep when it's cropped
    @State private var image: CGImage?
    init(_ key: String, from: Alignment = .center, _ load: @escaping () async -> CGImage?) {
        self.key = key
        self.from = from
        self.load = load
        _image = State(initialValue: Art.have(key))
    }
    var body: some View {
        Color(nsColor: .quaternaryLabelColor).overlay(alignment: from) {
            if let image { Image(decorative: image, scale: 2).resizable().scaledToFill().transition(.opacity) }
        }.clipped()
            .task(id: key) {
                if let i = await load(), i !== image { withAnimation(image == nil ? Ease.arrive : Ease.swap) { image = i } }
            }
    }
}
