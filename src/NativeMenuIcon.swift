// SPDX-License-Identifier: Apache-2.0
import Cocoa

// Use the current SVG-derived mask. macOS supplies its light/dark menu-bar tint.
enum NativeMenuIcon {
    static func image(at url:URL = Bundle.main.resourceURL!.appendingPathComponent("assets/menu-bar-icon.png")) -> NSImage {
        let image = NSImage(contentsOf:url) ?? NSImage(size:NSSize(width:13,height:14.5))
        if image.size.height > 0 { image.size = NSSize(width:14.5*image.size.width/image.size.height,height:14.5) }
        image.isTemplate = true; image.accessibilityDescription = "ChemOLE Add-in for Mac"
        return image
    }
}
