#!/bin/bash
# Builds "build/Piano Drop.app" with its own Python inside.
# Needs an Apple Silicon Mac, Xcode command line tools and uv (brew install uv).
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/Piano Drop.app"
RES="$APP/Contents/Resources"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$RES/app" "$RES/transkun"

# A relocatable Python inside the app. The download stays in build/python and
# the Python versions already on this Mac are left alone.
PYTHON=3.10.21
SRC="build/python/cpython-$PYTHON-macos-aarch64-none"
[ -d "$SRC" ] || uv python install --no-bin --install-dir build/python "$PYTHON"
cp -cR "$SRC/." "$RES/python"
rm -f "$RES/python/lib/python3.10/EXTERNALLY-MANAGED"
uv pip install --quiet --compile-bytecode --python "$RES/python/bin/python3" -r app/requirements.txt

cp app/convert.py app/listen.py "$RES/app/"
cp -R transkun/. "$RES/transkun/"
find "$RES/transkun" -name __pycache__ -prune -exec rm -rf {} +
"$RES/python/bin/python3" -m compileall -q "$RES/transkun"
# Fail here rather than in the finished app if a package is missing.
"$RES/python/bin/python3" -I -B -c "import sys; sys.path.insert(0, '$RES/app'); import convert, listen; convert.load_model()" 2>/dev/null ||
  { echo "The bundled Python cannot load the model." >&2; exit 1; }
cp LICENSE "$RES/"
cp app/Info.plist "$APP/Contents/"

ICONS="$(mktemp -d)/AppIcon.iconset"
mkdir "$ICONS"
swift app/icon.swift "$ICONS/icon_512x512@2x.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$ICONS/icon_512x512@2x.png" --out "$ICONS/icon_${s}x${s}.png" >/dev/null
done
iconutil -c icns "$ICONS" -o "$RES/AppIcon.icns"

swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macosx14.0 \
  app/PianoDrop.swift app/Stage.swift app/PieceViews.swift app/Settings.swift app/Library.swift app/Player.swift \
  app/Music.swift app/Meter.swift app/Hands.swift app/Keys.swift app/ChordNow.swift app/LeadSheet.swift app/Arrangement.swift app/LiveRecorder.swift app/Listener.swift app/AppTap.swift app/Score.swift app/Practice.swift app/Trim.swift app/MidiSound.swift app/ReadmeArt.swift -o "$APP/Contents/MacOS/PianoDrop"
codesign --force --sign - "$APP"
echo "$APP"
