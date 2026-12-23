#!/bin/bash
# Builds "build/Piano Drop.app" for the App Sandbox, with its own Python inside.
# Needs an Apple Silicon Mac, Xcode command line tools and uv (brew install uv).
#
#   app/build.sh                         signed for this Mac only
#   IDENTITY="Apple Distribution: …" app/build.sh    signed for TestFlight and the App Store
#   BUNDLE_ID=…                          another identifier, to test next to an installed copy
#   PROFILE=file.provisionprofile        needed for TestFlight
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY="${IDENTITY:--}"
APP="build/Piano Drop.app"
RES="$APP/Contents/Resources"
LIB="$RES/python/lib/python3.10"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$RES/app" "$RES/transkun"

# A relocatable Python inside the app. The download stays in build/python and
# the Python versions already on this Mac are left alone.
PYTHON=3.10.21
SRC="build/python/cpython-$PYTHON-macos-aarch64-none"
[ -d "$SRC" ] || uv python install --no-bin --install-dir build/python "$PYTHON"
cp -cR "$SRC/." "$RES/python"
rm -f "$LIB/EXTERNALLY-MANAGED"
uv pip install --quiet --python "$RES/python/bin/python3" -r app/requirements.txt

# Only what converting needs may go to the App Store: no other programs, no Tcl/Tk, no installer.
SITE="$LIB/site-packages"
mv "$RES/python/lib/libpython3.10.dylib" "$APP/Contents/Frameworks/"
rm -rf "$RES/python/"{bin,include,share,BUILD} "$RES/python/lib/"{pkgconfig,itcl*,tcl*,tk*,thread*,libtcl*}
rm -rf "$LIB/"{test,idlelib,tkinter,turtledemo,ensurepip,lib2to3,distutils/command,config-*} "$LIB/lib-dynload/"_tkinter*
rm -rf "$SITE/"{pip,pip-*,setuptools,setuptools-*,_distutils_hack,distutils-precedence.pth,pkg_resources} "$SITE/torch/"{include,share}
"$SRC/bin/python3" app/licenses.py "$LIB/site-packages" "$LIB/LICENSE.txt" LICENSE > "$RES/Licenses.txt"
find "$RES/python" \( -name '*.a' -o -name '*.o' \) -delete
rm -rf "$SITE/torch/bin"; mkdir "$SITE/torch/bin"
# PyTorch looks for this program when it starts, but only uses it to share memory between processes.
: > "$SITE/torch/bin/torch_shm_manager"

cp app/convert.py app/listen.py "$RES/app/"
cp -R transkun/. "$RES/transkun/"
find "$RES/python" "$RES/transkun" -name __pycache__ -prune -exec rm -rf {} +
"$SRC/bin/python3" -m compileall -q -j 0 --invalidation-mode unchecked-hash "$RES/python/lib" "$RES/transkun" "$RES/app" || true

install_name_tool -id @rpath/libpython3.10.dylib "$APP/Contents/Frameworks/libpython3.10.dylib" 2>/dev/null
clang -O2 -Wall -target arm64-apple-macosx14.0 -I "$SRC/include/python3.10" app/converter.c \
  "$APP/Contents/Frameworks/libpython3.10.dylib" -Wl,-rpath,@executable_path/../Frameworks -o "$APP/Contents/MacOS/PianoDropConverter"

cp LICENSE "$RES/"
cp app/Info.plist "$APP/Contents/"
[ -z "${BUNDLE_ID:-}" ] || plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$APP/Contents/Info.plist"
ID=$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist")
[ -z "${PROFILE:-}" ] || cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"

ICONS="$(mktemp -d)/AppIcon.iconset"
mkdir "$ICONS"
swift app/icon.swift "$ICONS/icon_512x512@2x.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$ICONS/icon_512x512@2x.png" --out "$ICONS/icon_${s}x${s}.png" >/dev/null
  [ $s = 16 ] || cp "$ICONS/icon_${s}x${s}.png" "$ICONS/icon_$((s / 2))x$((s / 2))@2x.png"
done
iconutil -c icns "$ICONS" -o "$RES/AppIcon.icns"

swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macosx14.0 \
  app/PianoDrop.swift app/Store.swift app/Stage.swift app/PieceViews.swift app/Settings.swift app/Library.swift app/Player.swift \
  app/Music.swift app/Meter.swift app/LeadSheet.swift app/Arrangement.swift app/LiveRecorder.swift app/Listener.swift app/AppTap.swift app/ReadmeArt.swift -o "$APP/Contents/MacOS/PianoDrop"

# Every program and library is signed on its own, from the inside out.
STAMP=--timestamp; [ "$IDENTITY" != - ] || STAMP=--timestamp=none
find "$RES" "$APP/Contents/Frameworks" -type f \( -name '*.so' -o -name '*.dylib' \) -print0 |
  xargs -0 -n 20 -P 8 codesign --force --sign "$IDENTITY" $STAMP 2>/dev/null
codesign --force --sign "$IDENTITY" $STAMP -i "$ID.converter" --entitlements app/converter.entitlements "$APP/Contents/MacOS/PianoDropConverter"
xattr -cr "$APP"
codesign --force --sign "$IDENTITY" $STAMP --entitlements app/app.entitlements "$APP"
codesign --verify --deep --strict "$APP"
echo "$APP"
