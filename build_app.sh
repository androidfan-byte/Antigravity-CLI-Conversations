#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

APP_NAME="Antigravity Conversations"
BUNDLE_ID="com.antigravity.conversations-manager"
APP_BUNDLE="/Applications/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "Building release binary..."
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/AntigravityConversations"
if [[ ! -x "$BIN_PATH" ]]; then
    echo "Error: compiled binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "Generating app icon..."
ICONSET_DIR="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET_DIR"
swift - "$ICONSET_DIR" <<'SWIFT'
import AppKit

let outDir = URL(fileURLWithPath: CommandLine.arguments[1])
let sizes = [16, 32, 64, 128, 256, 512, 1024]

func renderIcon(px: Int) -> Data? {
    let s = CGFloat(px)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = NSRect(x: 0, y: 0, width: s, height: s)
    let inset = s * 0.08
    let cardRect = rect.insetBy(dx: inset, dy: inset)
    let radius = s * 0.22
    let bgPath = NSBezierPath(roundedRect: cardRect, xRadius: radius, yRadius: radius)

    let gradient = NSGradient(
        colors: [
            NSColor(calibratedRed: 0.14, green: 0.17, blue: 0.30, alpha: 1.0),
            NSColor(calibratedRed: 0.24, green: 0.14, blue: 0.42, alpha: 1.0)
        ]
    )!
    gradient.draw(in: bgPath, angle: -55)

    // Subtle border highlight
    NSColor.white.withAlphaComponent(0.18).setStroke()
    bgPath.lineWidth = max(1.0, s * 0.015)
    bgPath.stroke()

    // Subtle space starfield dots on background
    let stars: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (0.18, 0.79, 0.008, 0.50),
        (0.49, 0.83, 0.007, 0.45),
        (0.17, 0.28, 0.008, 0.50),
        (0.84, 0.48, 0.007, 0.40),
        (0.55, 0.17, 0.006, 0.35)
    ]
    for (sx, sy, sr, sa) in stars {
        let r = max(1.0, s * sr)
        NSColor.white.withAlphaComponent(sa).setFill()
        NSBezierPath(ovalIn: NSRect(x: s * sx - r, y: s * sy - r, width: r * 2, height: r * 2)).fill()
    }

    // Draw two stylized chat bubbles
    let b1 = NSRect(x: s * 0.22, y: s * 0.44, width: s * 0.44, height: s * 0.28)
    let p1 = NSBezierPath(roundedRect: b1, xRadius: s * 0.09, yRadius: s * 0.09)
    NSColor(calibratedRed: 0.38, green: 0.72, blue: 1.0, alpha: 0.95).setFill()
    p1.fill()

    let b2 = NSRect(x: s * 0.34, y: s * 0.24, width: s * 0.44, height: s * 0.26)
    let p2 = NSBezierPath(roundedRect: b2, xRadius: s * 0.09, yRadius: s * 0.09)
    NSColor.white.withAlphaComponent(0.95).setFill()
    p2.fill()

    // Lines inside front bubble
    NSColor(calibratedRed: 0.18, green: 0.20, blue: 0.34, alpha: 0.75).setFill()
    let line1 = NSRect(x: s * 0.41, y: s * 0.39, width: s * 0.28, height: max(1.5, s * 0.035))
    NSBezierPath(roundedRect: line1, xRadius: s * 0.015, yRadius: s * 0.015).fill()
    let line2 = NSRect(x: s * 0.41, y: s * 0.31, width: s * 0.20, height: max(1.5, s * 0.035))
    NSBezierPath(roundedRect: line2, xRadius: s * 0.015, yRadius: s * 0.015).fill()

    // 4-point Gemini star at top right (curved concave sides, no halo)
    let cx = s * 0.74
    let cy = s * 0.74
    let rOuter = s * 0.095
    let star = NSBezierPath()
    star.move(to: NSPoint(x: cx, y: cy + rOuter))
    star.curve(
        to: NSPoint(x: cx + rOuter, y: cy),
        controlPoint1: NSPoint(x: cx, y: cy + rOuter * 0.16),
        controlPoint2: NSPoint(x: cx + rOuter * 0.16, y: cy)
    )
    star.curve(
        to: NSPoint(x: cx, y: cy - rOuter),
        controlPoint1: NSPoint(x: cx + rOuter * 0.16, y: cy),
        controlPoint2: NSPoint(x: cx, y: cy - rOuter * 0.16)
    )
    star.curve(
        to: NSPoint(x: cx - rOuter, y: cy),
        controlPoint1: NSPoint(x: cx, y: cy - rOuter * 0.16),
        controlPoint2: NSPoint(x: cx - rOuter * 0.16, y: cy)
    )
    star.curve(
        to: NSPoint(x: cx, y: cy + rOuter),
        controlPoint1: NSPoint(x: cx - rOuter * 0.16, y: cy),
        controlPoint2: NSPoint(x: cx, y: cy + rOuter * 0.16)
    )
    star.close()

    let starGrad = NSGradient(
        colors: [
            NSColor(calibratedRed: 0.28, green: 0.76, blue: 1.0, alpha: 1.0),
            NSColor(calibratedRed: 0.48, green: 0.54, blue: 0.99, alpha: 1.0),
            NSColor(calibratedRed: 0.72, green: 0.44, blue: 0.96, alpha: 1.0)
        ]
    )!
    starGrad.draw(in: star, angle: -45)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for px in sizes {
    if let png = renderIcon(px: px) {
        if px <= 512 {
            try? png.write(to: outDir.appendingPathComponent("icon_\(px)x\(px).png"))
        }
        if px >= 32 {
            let half = px / 2
            try? png.write(to: outDir.appendingPathComponent("icon_\(half)x\(half)@2x.png"))
        }
    }
}
SWIFT

ICNS_PATH="$(dirname "$ICONSET_DIR")/AppIcon.icns"
iconutil -c icns "$ICONSET_DIR" -o "$ICNS_PATH"

echo "Installing bundle to ${APP_BUNDLE}..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "${MACOS_DIR}/${APP_NAME}"
cp "$ICNS_PATH" "${RESOURCES_DIR}/AppIcon.icns"

cat > "${CONTENTS_DIR}/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

echo "Ad-hoc signing app bundle..."
codesign --force --deep --sign - "$APP_BUNDLE"

rm -rf "$(dirname "$ICONSET_DIR")"
echo "Done: ${APP_BUNDLE}"
