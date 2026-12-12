import CoreGraphics

/// A display-local rectangle in points, measured from the top left (SCStreamConfiguration.sourceRect).
public struct RecordingArea: Equatable, Sendable {
    public enum Ratio: String, CaseIterable, Sendable {
        case free = "Free", landscape = "16:9", square = "1:1", portrait = "9:16"

        fileprivate var units: (width: Int, height: Int)? {
            switch self {
            case .free: nil
            case .landscape: (16, 9)
            case .square: (1, 1)
            case .portrait: (9, 16)
            }
        }
    }

    public let rect: CGRect
    public private(set) var ratio: Ratio = .free

    public init(rect: CGRect) {
        self.rect = rect.standardized
    }

    /// Keep the origin fixed. A preset is applied once, never a constraint on subsequent drags.
    public func fitting(_ ratio: Ratio) -> RecordingArea {
        var result = RecordingArea(rect: rect)
        if let units = ratio.units {
            let unit = min(rect.width / CGFloat(units.width), rect.height / CGFloat(units.height))
            result = RecordingArea(rect: CGRect(origin: rect.origin, size: CGSize(
                width: unit * CGFloat(units.width), height: unit * CGFloat(units.height)
            )))
        }
        result.ratio = ratio
        return result
    }

    public func moved(by delta: CGSize, in bounds: CGRect) -> RecordingArea {
        let x = min(max(rect.minX + delta.width, bounds.minX), bounds.maxX - rect.width)
        let y = min(max(rect.minY + delta.height, bounds.minY), bounds.maxY - rect.height)
        var result = RecordingArea(rect: CGRect(origin: CGPoint(x: x, y: y), size: rect.size))
        result.ratio = ratio
        return result
    }

    public func dimensions(scale: CGFloat) -> CaptureDimensions {
        let width = Int((rect.width * scale).rounded())
        let height = Int((rect.height * scale).rounded())
        guard let units = ratio.units else { return CaptureDimensions(width: width, height: height) }
        // Both sides must be even. Keep an exact ratio even when Retina output hits the 4K cap.
        let unit = min(min(width, CaptureDimensions.maxWidth) / units.width,
                       min(height, CaptureDimensions.maxHeight) / units.height) / 2 * 2
        guard unit > 0 else { return CaptureDimensions(width: width, height: height) }
        return CaptureDimensions(width: units.width * unit, height: units.height * unit)
    }
}
