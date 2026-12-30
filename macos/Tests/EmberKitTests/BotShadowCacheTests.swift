import CoreGraphics
import Foundation
import Testing
@testable import EmberKit

private let amber = CGColor(srgbRed: 1, green: 0.7, blue: 0, alpha: 1)

private func pose(_ change: (inout BotPose) -> Void) -> BotPose {
    var p = BotPose()
    change(&p)
    return p
}

private let poses: [(name: String, pose: BotPose)] = [
    ("viewer", pose { $0.gazeX = 0; $0.gazeY = 0 }),
    ("hop", pose { $0.offsetY = 0.34; $0.scaleX = 0.94; $0.scaleY = 1.07 }),
    ("squash", pose { $0.scaleX = 1.14; $0.scaleY = 0.84 }),
    ("error", pose { $0.triangle = 1; $0.eyes = .angry; $0.badge = 1; $0.mood = .error }),
    ("morph", pose { $0.triangle = 0.43; $0.badge = 0.6 }),
    ("badge", pose { $0.badge = 1; $0.eyes = .round; $0.mood = .waiting }),
    ("print-badge", pose { $0.printBadge = 1; $0.fill = 0.4 }),
    ("fill", pose { $0.fill = 0.7 }),
    ("sparkle", pose { $0.sparkle = 0.5; $0.fill = 1; $0.eyes = .happy }),
]

private let transitional: Set<String> = ["morph"]

private func image(_ pose: BotPose, size: Int, cached: Bool, scale: Double = 1) -> CGImage {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    var style = BotStyle.dock(badge: pose.badge > 0 ? amber : nil)
    style.cachesShadows = cached
    ctx.scaleBy(x: scale, y: scale)
    let side = Double(size) / scale
    BotRenderer.draw(pose, in: ctx, rect: CGRect(x: 0, y: 0, width: side, height: side), style: style)
    return ctx.makeImage()!
}

private func largestDifference(_ a: CGImage, _ b: CGImage) -> Int {
    zip(bytes(a), bytes(b)).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
}

struct BotShadowCacheTests {
    @Test(arguments: [(256, 6), (128, 12)])
    func cachedShadowsLookLikeLiveShadows(size: Int, bound: Int) {
        for (name, p) in poses {
            let old = image(p, size: size, cached: false), new = image(p, size: size, cached: true)
            let diff = largestDifference(old, new)
            #expect(diff <= bound, "\(name) at \(size) px differs by \(diff)")
        }
    }

    @Test func cachedShadowsAreSizedInDevicePixels() {
        for (name, p) in poses where !transitional.contains(name) {
            let once = image(p, size: 256, cached: true), retina = image(p, size: 256, cached: true, scale: 2)
            #expect(sameImage(once, retina), "\(name)")
        }
    }

    @Test func changingSilhouettesKeepTheLiveBodyShadow() {
        for (name, p) in poses where transitional.contains(name) {
            let diff = largestDifference(image(p, size: 256, cached: false), image(p, size: 256, cached: true))
            #expect(diff <= 2, "\(name) differs by \(diff)")
        }
    }

    @Test func cachedShadowsDoNotDependOnWhatWasDrawnBefore() {
        for (name, p) in poses {
            let first = image(p, size: 256, cached: true)
            _ = image(BotPose(), size: 96, cached: true)
            _ = image(pose { $0.triangle = p.triangle == 0 ? 1 : 0 }, size: 256, cached: true)
            #expect(sameImage(first, image(p, size: 256, cached: true)), "\(name)")
        }
    }
}
