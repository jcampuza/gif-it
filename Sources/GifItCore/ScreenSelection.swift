import Foundation

public enum CurrentScreenPolicy {
  /// Both the pointer and frames use AppKit's bottom-left coordinate system.
  public static func select<Screen>(
    from screens: [Screen], at pointer: CGPoint, frame: (Screen) -> CGRect
  ) -> Screen? {
    if screens.count == 1 { return screens.first }
    return screens.first { screen in
      let bounds = frame(screen)
      // The left and top edges belong to this display, including the menu bar.
      return bounds.origin.x <= pointer.x && pointer.x < bounds.origin.x + bounds.size.width
        && bounds.origin.y < pointer.y && pointer.y <= bounds.origin.y + bounds.size.height
    }
  }
}
