#!/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PY="$REPO_ROOT/.venv/bin/python"
SDK="${PLATFORM_NAME:-iphoneos}"
BUNDLE_ID="${PRODUCT_BUNDLE_IDENTIFIER:-com.example.factorio}"
OUT_APP="${TARGET_BUILD_DIR}/${WRAPPER_NAME}"

echo "=== FactorioIOS Build Phase (sdk=$SDK, bundle=$BUNDLE_ID) ==="
if [ ! -f "$REPO_ROOT/build/sdl3-$SDK/libSDL3.0.dylib" ]; then
    "$PY" "$REPO_ROOT/tools/build_sdl3.py" --sdk "$SDK"
fi

"$PY" "$REPO_ROOT/tools/build_app.py" \
    --source "/Applications/Factorio.app" \
    --sdk "$SDK" \
    --bundle-id "$BUNDLE_ID" \
    --out "$REPO_ROOT/build/$SDK/FactorioIOS.app"

rm -rf "$OUT_APP/data" "$OUT_APP/Frameworks"
cp -cR "$REPO_ROOT/build/$SDK/FactorioIOS.app/FactorioIOS" "$OUT_APP/FactorioIOS"
cp -cR "$REPO_ROOT/build/$SDK/FactorioIOS.app/Frameworks" "$OUT_APP/Frameworks"
cp -cR "$REPO_ROOT/build/$SDK/FactorioIOS.app/data" "$OUT_APP/data"
cp -f "$REPO_ROOT/build/$SDK/FactorioIOS.app/Info.plist" "$OUT_APP/Info.plist"
if [ -f "$REPO_ROOT/build/$SDK/FactorioIOS.app/Assets.car" ]; then
    cp -f "$REPO_ROOT/build/$SDK/FactorioIOS.app/Assets.car" "$OUT_APP/Assets.car"
fi

# Re-sign all embedded dylibs with the Xcode signing identity
SIGN_ID="${EXPANDED_CODE_SIGN_IDENTITY:--}"
for dylib in "$OUT_APP/Frameworks"/*.dylib; do
    if [ -f "$dylib" ]; then
        codesign --force --sign "$SIGN_ID" --timestamp=none "$dylib"
    fi
done
echo "=== FactorioIOS staged into $OUT_APP ==="
