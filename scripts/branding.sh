#!/bin/zsh
# SPDX-License-Identifier: Apache-2.0
# Inkscape is a build-time renderer only; the installed app uses native images.
set -euo pipefail
PROJECT_DIR="${0:A:h:h}"
CFM_INKSCAPE="${CFM_INKSCAPE:-$(command -v inkscape || true)}"
[[ -x "$CFM_INKSCAPE" ]] || { print -u2 'Install Inkscape or set CFM_INKSCAPE to its executable before building.'; exit 1; }
CFM_BRANDING="$PROJECT_DIR/build/branding"
mkdir -p "$CFM_BRANDING/app.iconset"
cfm_render() {
    if [[ ! "$3" -nt "$1" || ! "$3" -nt "$PROJECT_DIR/scripts/branding.sh" ]]; then
        "$CFM_INKSCAPE" "$1" --export-area-page --export-width="$2" --export-filename="$3" >/dev/null
    fi
}
for CFM_SIZE in 16 32 80; do
    cfm_render "$PROJECT_DIR/office/addin/icon.svg" "$CFM_SIZE" "$PROJECT_DIR/office/addin/icon-$CFM_SIZE.png"
done
cfm_render "$PROJECT_DIR/office/addin/icon.svg" 1024 "$CFM_BRANDING/icon-raw-1024.png"
swift - "$CFM_BRANDING/icon-raw-1024.png" "$CFM_BRANDING/app.iconset" <<'SWIFT'
import Cocoa
import ImageIO
import UniformTypeIdentifiers
let srcPath = CommandLine.arguments[1]
let outDir = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
guard let provider = CGDataProvider(filename: srcPath),
      let srcCG = CGImage(pngDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { exit(1) }
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
guard let masterCtx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
masterCtx.interpolationQuality = .high
masterCtx.setShadow(offset: CGSize(width: 0, height: -12), blur: 22, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.28))
masterCtx.draw(srcCG, in: CGRect(x: 100, y: 100, width: 824, height: 824))
guard let masterCG = masterCtx.makeImage() else { exit(1) }
for (name, px, dpi) in [("icon_16x16.png",16,72),("icon_16x16@2x.png",32,144),("icon_32x32.png",32,72),("icon_32x32@2x.png",64,144),("icon_128x128.png",128,72),("icon_128x128@2x.png",256,144),("icon_256x256.png",256,72),("icon_256x256@2x.png",512,144),("icon_512x512.png",512,72),("icon_512x512@2x.png",1024,144)] {
    guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
    ctx.interpolationQuality = .high; ctx.draw(masterCG, in: CGRect(x: 0, y: 0, width: px, height: px))
    guard let img = ctx.makeImage(), let dest = CGImageDestinationCreateWithURL(outDir.appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString, 1, nil) else { exit(1) }
    CGImageDestinationAddImage(dest, img, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { exit(1) }
}
SWIFT
/usr/bin/iconutil -c icns "$CFM_BRANDING/app.iconset" -o "$CFM_BRANDING/app.icns"
cfm_render "$PROJECT_DIR/assets/menu-bar-icon.svg" 72 "$CFM_BRANDING/menu-bar-icon.png"
print 'Generated application, Office, banner and menu-bar images from the current SVG artwork.'
