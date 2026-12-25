import Testing
import UIKit

// A05 inventory: every SF Symbol referenced by `Image(systemName:)` /
// `Button(_, systemImage:)` / `Label(_, systemImage:)` / `CTAButton(_, symbol:)` in cubeguide/.
@Test("A05: every control symbol used by the app exists on this runtime")
@MainActor
func controlSymbolsExistOnRuntime() {
  let symbols = [
    "arrow.clockwise",
    "arrow.counterclockwise",
    "arrow.down.circle",
    "arrow.left.and.right",
    "arrow.triangle.2.circlepath",
    "arrow.triangle.2.circlepath.camera.fill",
    "arrow.up",
    "arrow.up.circle",
    "arrow.uturn.forward",
    "bolt.fill",
    "bolt.slash",
    "camera",
    "camera.circle.fill",
    "camera.rotate",
    "camera.viewfinder",
    "checkmark",
    "checkmark.circle",
    "checkmark.circle.fill",
    "checkmark.seal.fill",
    "checkmark.shield.fill",
    "chevron.backward",
    "chevron.down",
    "chevron.forward",
    "chevron.left",
    "chevron.right",
    "circle",
    "clock.arrow.circlepath",
    "cube",
    "eraser.fill",
    "exclamationmark.circle.fill",
    "exclamationmark.triangle",
    "exclamationmark.triangle.fill",
    "gear",
    "gearshape",
    "hand.raised",
    "hand.raised.fill",
    "hand.thumbsup.fill",
    "light.max",
    "paintbrush.fill",
    "paintpalette",
    "pause.fill",
    "play.fill",
    "plus",
    "questionmark.circle",
    "questionmark.circle.fill",
    "rotate.3d",
    "rotate.left",
    "rotate.right",
    "sparkles",
    "square.3.layers.3d.top.filled",
    "square.grid.3x3",
    "square.grid.3x3.fill",
    "wand.and.stars",
  ]
  for symbol in symbols {
    #expect(UIImage(systemName: symbol) != nil, "Missing symbol: \(symbol)")
  }
}
