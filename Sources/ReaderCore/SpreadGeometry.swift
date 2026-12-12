import Foundation

/// Match page heights while preserving each page's aspect ratio. Frames follow reading order (right to left).
public enum SpreadGeometry {
    public static func isTallPage(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width > 0 && size.height / size.width >= 3
    }
    public static func frames(for sizes: [CGSize], in bounds: CGRect) -> [CGRect] {
        guard !sizes.isEmpty, bounds.width > 0, bounds.height > 0,
              bounds.width.isFinite, bounds.height.isFinite,
              sizes.allSatisfy({ $0.width > 0 && $0.height > 0 && $0.width.isFinite && $0.height.isFinite }) else { return [] }
        let ratios = sizes.map { $0.width / $0.height }
        let totalRatio = ratios.reduce(0, +)
        guard totalRatio.isFinite, totalRatio > 0 else { return [] }
        let height = min(bounds.height, bounds.width / totalRatio)
        var rightEdge = bounds.midX + height * totalRatio / 2
        return ratios.map { ratio in
            let width = height * ratio
            rightEdge -= width
            return CGRect(x: rightEdge, y: bounds.midY - height / 2, width: width, height: height)
        }
    }
}

/// Center a phone-width page, exposing only the visible source slice.
public struct VerticalPageLayout {
    public let sourceRect: CGRect
    public let destinationRect: CGRect
    public let offset: CGFloat
    public let maximumOffset: CGFloat

    public init(imageSize: CGSize, viewport: CGRect, offset requested: CGFloat) {
        let displayWidth = min(440, viewport.width)
        let fullHeight = imageSize.height / imageSize.width * displayWidth
        guard imageSize.width > 0, imageSize.height > 0, viewport.width > 0, viewport.height > 0,
              fullHeight.isFinite, fullHeight > 0, requested.isFinite else {
            sourceRect = .zero; destinationRect = .zero; offset = 0; maximumOffset = 0
            return
        }
        maximumOffset = max(0, fullHeight - viewport.height)
        offset = min(max(0, requested), maximumOffset)
        let height = min(fullHeight, viewport.height)
        let sourceScale = imageSize.width / displayWidth
        sourceRect = CGRect(x: 0, y: max(0, imageSize.height - (offset + height) * sourceScale),
                            width: imageSize.width, height: height * sourceScale)
        destinationRect = CGRect(x: viewport.midX - displayWidth / 2, y: viewport.maxY - height, width: displayWidth, height: height)
    }

    /// Reaching an edge is one action; leaving the image requires another action.
    public func offsetAfterPaging(forward: Bool) -> CGFloat? {
        if forward {
            guard offset < maximumOffset else { return nil }
            return min(maximumOffset, offset + destinationRect.height * 0.9)
        }
        guard offset > 0 else { return nil }
        return max(0, offset - destinationRect.height * 0.9)
    }
}
