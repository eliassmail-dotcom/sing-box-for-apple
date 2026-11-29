#if os(iOS)
import CoreGraphics

/// The edge gesture must start at the physical leading edge, move right and
/// be predominantly horizontal. Ordinary content scrolls are never commands.
public enum XVEdgeSwipePolicy {
    public static func distance(startX: CGFloat, translation: CGSize) -> CGFloat {
        guard startX >= 0, startX <= 24,
              translation.width > 0,
              translation.width > abs(translation.height) * 1.2 else { return 0 }
        return translation.width
    }

    public static func shouldReturn(startX: CGFloat, translation: CGSize, projectedX: CGFloat) -> Bool {
        let x = distance(startX: startX, translation: translation)
        return x >= 112 || (x >= 30 && projectedX >= 180)
    }
}
#endif
