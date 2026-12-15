#!/bin/zsh
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="SwitchUpdater"
DISPLAY_NAME="Switch 助手"
BUNDLE_DIR="$PROJECT_DIR/dist/${DISPLAY_NAME}.app"
RAW_ICON="$PROJECT_DIR/assets/icon_raw.jpg"

cd "$PROJECT_DIR"

echo "Building release binary..."
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
BIN_PATH="${BIN_DIR}/${APP_NAME}"
MCP_BIN_PATH="${BIN_DIR}/switch-helper-mcp"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Binary not found at $BIN_PATH"
  exit 1
fi

rm -rf "$BUNDLE_DIR"
mkdir -p "$BUNDLE_DIR/Contents/MacOS"
mkdir -p "$BUNDLE_DIR/Contents/Resources"

cp "$BIN_PATH" "$BUNDLE_DIR/Contents/MacOS/${APP_NAME}"
chmod +x "$BUNDLE_DIR/Contents/MacOS/${APP_NAME}"

if [[ -f "$MCP_BIN_PATH" ]]; then
  cp "$MCP_BIN_PATH" "$BUNDLE_DIR/Contents/MacOS/switch-helper-mcp"
  chmod +x "$BUNDLE_DIR/Contents/MacOS/switch-helper-mcp"
fi

# Build Go MTP helper binary (statically linked against libusb-1.0.a)
MTP_HELPER_DIR="$PROJECT_DIR/MtpHelper"
if [[ -d "$MTP_HELPER_DIR" ]] && command -v go >/dev/null 2>&1; then
  echo "Building Go MTP helper (go-mtpx + static libusb)..."
  SHIM_DIR="$(mktemp -d)"
  LIBUSB_INCLUDE="/opt/homebrew/opt/libusb/include/libusb-1.0"
  LIBUSB_STATIC="/opt/homebrew/opt/libusb/lib/libusb-1.0.a"
  if [[ ! -f "$LIBUSB_STATIC" && -f "/usr/local/opt/libusb/lib/libusb-1.0.a" ]]; then
    LIBUSB_INCLUDE="/usr/local/opt/libusb/include/libusb-1.0"
    LIBUSB_STATIC="/usr/local/opt/libusb/lib/libusb-1.0.a"
  fi
  cat > "$SHIM_DIR/pkg-config" <<EOF
#!/bin/zsh
case "\$*" in
  *--cflags*) echo "-I${LIBUSB_INCLUDE}" ;;
  *--libs*) echo "${LIBUSB_STATIC} -framework IOKit -framework CoreFoundation -framework Security" ;;
  *--modversion*) echo "1.0.30" ;;
esac
EOF
  chmod +x "$SHIM_DIR/pkg-config"
  (
    cd "$MTP_HELPER_DIR"
    PATH="$SHIM_DIR:$PATH" go build -ldflags="-s -w" -o "$BUNDLE_DIR/Contents/MacOS/switch-mtp-helper" .
  )
  chmod +x "$BUNDLE_DIR/Contents/MacOS/switch-mtp-helper"
  rm -rf "$SHIM_DIR"
fi

# Render macOS squircle-masked iconset from assets/icon_raw.jpg using CoreGraphics
ICONSET_DIR="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET_DIR"

if [[ -f "$RAW_ICON" ]]; then
  swift - "$RAW_ICON" "$ICONSET_DIR" <<'SWIFT'
import AppKit
import Foundation

let rawPath = CommandLine.arguments[1]
let outDir = CommandLine.arguments[2]

guard let sourceImage = NSImage(contentsOfFile: rawPath) else {
    fputs("Failed to load icon artwork\n", stderr)
    exit(1)
}

func renderIcon(size: Int, outputPath: String) {
    let px = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: px, height: px)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high

    NSColor.clear.set()
    NSRect(x: 0, y: 0, width: px, height: px).fill()

    // Standard Apple macOS icon grid: ~824/1024 active tile with ~22.5% corner radius
    let inset = px * (100.0 / 1024.0)
    let tileRect = NSRect(x: inset, y: inset, width: px - inset * 2.0, height: px - inset * 2.0)
    let cornerRadius = tileRect.width * 0.225

    // Subtle macOS drop shadow under the tile
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.32)
    shadow.shadowOffset = NSSize(width: 0, height: -px * 0.015)
    shadow.shadowBlurRadius = px * 0.03

    let clipPath = NSBezierPath(roundedRect: tileRect, xRadius: cornerRadius, yRadius: cornerRadius)

    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor(calibratedRed: 0.07, green: 0.10, blue: 0.22, alpha: 1.0).setFill()
    clipPath.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    clipPath.addClip()
    sourceImage.draw(
        in: tileRect,
        from: NSRect(origin: .zero, size: sourceImage.size),
        operation: .sourceOver,
        fraction: 1.0
    )
    // Subtle inner rim highlight
    NSColor.white.withAlphaComponent(0.14).setStroke()
    clipPath.lineWidth = max(1.0, px * 0.006)
    clipPath.stroke()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        exit(1)
    }
    try! pngData.write(to: URL(fileURLWithPath: outputPath))
}

for s in [16, 32, 128, 256, 512] {
    renderIcon(size: s, outputPath: "\(outDir)/icon_\(s)x\(s).png")
    renderIcon(size: s * 2, outputPath: "\(outDir)/icon_\(s)x\(s)@2x.png")
}
SWIFT
fi

if command -v iconutil >/dev/null 2>&1; then
  iconutil -c icns "$ICONSET_DIR" -o "$BUNDLE_DIR/Contents/Resources/AppIcon.icns"
fi
rm -rf "$(dirname "$ICONSET_DIR")"

cat > "$BUNDLE_DIR/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>local.baimochen.SwitchUpdater</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.1.0</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$BUNDLE_DIR"

echo "Built app bundle at: $BUNDLE_DIR"
