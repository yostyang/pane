#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$PWD"
VERSION=$(plutil -extract CFBundleShortVersionString raw -o - Info.plist)
ARCHIVE="Pane-$VERSION.zip"
mkdir -p .build/ModuleCache build
SOURCES=(Sources/Pane/*.swift)
SWIFT_FLAGS=(-O -parse-as-library -swift-version 5)
if [[ "${DISABLE_COMPILER_SANDBOX:-0}" == "1" ]]; then SWIFT_FLAGS+=(-disable-sandbox); fi
ARCHS=(arm64 x86_64)
if [[ "${HOST_ONLY:-0}" == "1" ]]; then ARCHS=("$(uname -m)"); fi
PIDS=()
for arch in "${ARCHS[@]}"; do
    xcrun swiftc "${SWIFT_FLAGS[@]}" -target "${arch}-apple-macos13" \
        -module-cache-path "$ROOT/.build/ModuleCache" "${SOURCES[@]}" -o ".build/Pane-$arch" &
    PIDS+=("$!")
done
for pid in "${PIDS[@]}"; do wait "$pid"; done
STAGE=$(mktemp -d /private/tmp/pane-package.XXXXXX)
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/分寸.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
BINARIES=()
for arch in "${ARCHS[@]}"; do BINARIES+=(".build/Pane-$arch"); done
lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/Pane"
cp Info.plist "$APP/Contents/Info.plist"
xcrun swift -module-cache-path "$ROOT/.build/ModuleCache" scripts/icon.swift .build/icon.png
mkdir -p .build/AppIcon.iconset
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" .build/icon.png --out ".build/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" .build/icon.png --out ".build/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
if [[ ! -f .build/AppIcon.icns || scripts/icon.swift -nt .build/AppIcon.icns ]]; then
    iconutil -c icns .build/AppIcon.iconset -o .build/AppIcon.icns
fi
cp .build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
xattr -cr "$APP"
SIGNING_ARGS=(--force --sign "${SIGNING_IDENTITY:--}" --identifier com.yost.pane)
if [[ -n "${SIGNING_KEYCHAIN:-}" ]]; then SIGNING_ARGS+=(--keychain "$SIGNING_KEYCHAIN"); fi
codesign "${SIGNING_ARGS[@]}" "$APP"
codesign --verify --deep --strict "$APP"
ditto -c -k --keepParent --norsrc "$APP" "build/$ARCHIVE"
rm -rf build/分寸.app
ditto --noextattr "$APP" build/分寸.app
(cd build && shasum -a 256 "$ARCHIVE" > "$ARCHIVE.sha256")
printf 'Built %s (%s)\n' "$ROOT/build/分寸.app" "${ARCHS[*]}"
