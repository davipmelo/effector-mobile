#!/bin/zsh
# Builds the Rust engine for the iPhone and the simulator, generates the Swift bindings (UniFFI)
# and packs everything into ios/Frameworks/EffectorCore.xcframework.
#
#   scripts/build-core.sh            release (what the app uses)
#   scripts/build-core.sh debug      faster build, slow engine
set -euo pipefail

ROOT="${0:A:h:h}"
CORE="$ROOT/core"
PROFILE="${1:-release}"
FLAG=$([[ "$PROFILE" == release ]] && echo "--release" || echo "")
OUT="$ROOT/ios/Frameworks"
GEN="$ROOT/ios/Effector/Generated"
TMP="$CORE/target/uniffi"

export IPHONEOS_DEPLOYMENT_TARGET=26.0

cd "$CORE"
for T in aarch64-apple-ios aarch64-apple-ios-sim; do
  echo "== cargo build $PROFILE $T"
  cargo build $FLAG --lib --target "$T"
done

echo "== Swift bindings"
rm -rf "$TMP" && mkdir -p "$TMP/headers" "$GEN"
cargo run -q --bin uniffi-bindgen -- generate --library "target/aarch64-apple-ios/$PROFILE/libeffector_core.a" \
  --language swift --out-dir "$TMP/gen"
cp "$TMP/gen/effector_core.swift" "$GEN/"
cp "$TMP/gen/effector_coreFFI.h" "$TMP/headers/"
# the module name Swift imports (`import effector_coreFFI` in the generated file)
cp "$TMP/gen/effector_coreFFI.modulemap" "$TMP/headers/module.modulemap"

echo "== XCFramework"
rm -rf "$OUT/EffectorCore.xcframework" && mkdir -p "$OUT"
xcodebuild -create-xcframework \
  -library "target/aarch64-apple-ios/$PROFILE/libeffector_core.a" -headers "$TMP/headers" \
  -library "target/aarch64-apple-ios-sim/$PROFILE/libeffector_core.a" -headers "$TMP/headers" \
  -output "$OUT/EffectorCore.xcframework"
echo "ok: $OUT/EffectorCore.xcframework"
