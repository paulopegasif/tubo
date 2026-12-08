#!/bin/bash
# Builds dist/Tubo.app and dist/Tubo-<version>.pkg (universal, macOS 14+).
#   Scripts/build.sh          app and installer
#   Scripts/build.sh --app    app only
# Optional: SIGN_IDENTITY and INSTALLER_SIGN_IDENTITY for Developer ID signing.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
DIST="$ROOT/dist"
APP="$DIST/Tubo.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$ROOT/Packaging/Info.plist")"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

rm -rf "$BUILD" "$DIST"
mkdir -p "$BUILD" "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> Compiling Tubo $VERSION"
for arch in arm64 x86_64; do
    swiftc -O -parse-as-library -module-name Tubo \
        -module-cache-path "$BUILD/ModuleCache" \
        -target "$arch-apple-macosx14.0" \
        "$ROOT"/Sources/*.swift -o "$BUILD/Tubo-$arch"
done
lipo -create "$BUILD/Tubo-arm64" "$BUILD/Tubo-x86_64" -output "$APP/Contents/MacOS/Tubo"

echo "==> Drawing icon"
swift -module-cache-path "$BUILD/ModuleCache" "$ROOT/Packaging/generate_icon.swift" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/Packaging/Info.plist" "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources/"{pt-BR,en}.lproj

echo "==> Signing ($SIGN_IDENTITY)"
if [ "$SIGN_IDENTITY" = "-" ]; then
    codesign --force --sign - "$APP"
else
    codesign --force --options runtime --timestamp \
        --entitlements "$ROOT/Packaging/Tubo.entitlements" --sign "$SIGN_IDENTITY" "$APP"
fi
codesign --verify --strict "$APP"
[ "${1:-}" = "--app" ] && { echo "Done: $APP"; exit 0; }

echo "==> Packaging"
export COPYFILE_DISABLE=1
PKG="$DIST/Tubo-$VERSION.pkg"
mkdir -p "$BUILD/root/Applications" "$BUILD/resources"
cp -R "$APP" "$BUILD/root/Applications/"
xattr -cr "$BUILD/root"
# Without this, Installer may "update" another copy of Tubo.app instead of /Applications.
pkgbuild --analyze --root "$BUILD/root" "$BUILD/components.plist" >/dev/null
plutil -replace 0.BundleIsRelocatable -bool NO "$BUILD/components.plist"
pkgbuild --root "$BUILD/root" --component-plist "$BUILD/components.plist" \
    --identifier io.github.paulopegasif.tubo.pkg --version "$VERSION" \
    --install-location / "$BUILD/Tubo-component.pkg" >/dev/null

cp "$ROOT/Packaging/welcome.html" "$BUILD/resources/"
cp "$ROOT/LICENSE" "$BUILD/resources/license.txt"
sed "s/__VERSION__/$VERSION/" "$ROOT/Packaging/distribution.xml" > "$BUILD/distribution.xml"
productbuild --distribution "$BUILD/distribution.xml" --resources "$BUILD/resources" \
    --package-path "$BUILD" ${INSTALLER_SIGN_IDENTITY:+--sign "$INSTALLER_SIGN_IDENTITY"} "$PKG" >/dev/null
(cd "$DIST" && shasum -a 256 "Tubo-$VERSION.pkg" > "Tubo-$VERSION.pkg.sha256")
echo "Done: $PKG"
