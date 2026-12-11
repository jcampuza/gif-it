import CoreGraphics
import GifItCore
import Testing

private let laptop = CGRect(x: 0, y: 0, width: 1_440, height: 900)
private let left = CGRect(x: -1_920, y: -180, width: 1_920, height: 1_080)
private let above = CGRect(x: 0, y: 900, width: 2_560, height: 1_440)

private func select(_ screens: [CGRect], x: Double, y: Double) -> CGRect? {
  CurrentScreenPolicy.select(from: screens, at: CGPoint(x: x, y: y), frame: { $0 })
}

@Test func singleScreenIsAutomatic() {
  #expect(select([laptop], x: 300, y: 500) == laptop)
  #expect(select([laptop], x: -1, y: -1) == laptop)
}

@Test func selectsScreenUnderPointerAcrossHorizontalAndVerticalLayouts() {
  let screens = [laptop, left, above]
  #expect(select(screens, x: -100, y: -100) == left)
  #expect(select(screens, x: 720, y: 450) == laptop)
  #expect(select(screens, x: 100, y: 1_000) == above)
}

@Test func sharedEdgesAndMenuBarBelongToOneScreenRegardlessOfOrder() {
  let screens = [above, left, laptop]
  #expect(select(screens, x: 0, y: 50) == laptop)
  #expect(select(screens, x: 50, y: 900) == laptop)
  #expect(select(screens, x: 50, y: 2_340) == above)
}

@Test func missingScreenDoesNotSelectAnUnrelatedDisplay() {
  #expect(select([], x: 0, y: 0) == nil)
  #expect(select([laptop, above], x: 2_000, y: 100) == nil)
}
