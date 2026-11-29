#if os(iOS)
import CoreGraphics

/// Mirrored physical-edge gestures share the same direction and completion
/// thresholds. Ordinary vertical scrolls are never mode switches.
public enum XVEdgeSwipePolicy {
    public static func distance(startX: CGFloat, translation: CGSize) -> CGFloat {
        guard startX >= 0, startX <= 24,
              translation.width > 0,
              translation.width > abs(translation.height) * 1.2 else { return 0 }
        return translation.width
    }

    public static func openDistance(startX: CGFloat, width: CGFloat, translation: CGSize) -> CGFloat {
        guard width > 0 else { return 0 }
        return distance(startX: width - startX, translation: CGSize(width: -translation.width, height: translation.height))
    }

    public static func shouldOpen(startX: CGFloat, width: CGFloat, translation: CGSize, projectedX: CGFloat) -> Bool {
        guard width > 0 else { return false }
        return shouldReturn(startX: width - startX,
                            translation: CGSize(width: -translation.width, height: translation.height),
                            projectedX: -projectedX)
    }

    public static func shouldReturn(startX: CGFloat, translation: CGSize, projectedX: CGFloat) -> Bool {
        let x = distance(startX: startX, translation: translation)
        return x >= 112 || (x >= 30 && projectedX >= 180)
    }
}
#endif
