#!/usr/bin/env bash
# Builds TetherCam.apk the way Recipe Lab does: aapt + javac + d8 + v1 signing, no Gradle.
# Sony APIs come from the OpenMemories stubs jar (compile-only; the camera provides the real classes).
set -euo pipefail
cd "$(dirname "$0")"
: "${ANDROID_SDK:=$HOME/Library/Android/sdk}"
: "${BUILD_TOOLS:=34.0.0}"
: "${PLATFORM_JAR:=$ANDROID_SDK/platforms/android-35/android.jar}"
BT="$ANDROID_SDK/build-tools/$BUILD_TOOLS"
STUBS=../libs/stubs.jar
AJ="$PLATFORM_JAR"

rm -rf out && mkdir -p out/gen out/classes out/dex
echo "[1/6] aapt R.java"
"$BT/aapt" package -f -m -J out/gen -M AndroidManifest.xml -S res -A assets -I "$AJ"
echo "[2/6] javac"
javac -encoding UTF-8 --release 8 -Xlint:-options -cp "$AJ:$STUBS" -d out/classes \
  $(find out/gen src -name '*.java')
echo "[3/6] d8"
find out/classes -name '*.class' > out/classes.txt
java -cp "$ANDROID_SDK/build-tools/${D8_TOOLS:-36.0.0}/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 10 \
  --lib "$AJ" --output out/dex "@out/classes.txt"
echo "[4/6] package"
"$BT/aapt" package -f -M AndroidManifest.xml -S res -A assets -I "$AJ" -F out/unaligned.apk
( cd . && "$BT/aapt" add out/unaligned.apk lib/armeabi/librecipelab.so )   # Recipe Lab's settings-store reader (MIT, lib/RECIPE-LAB-LICENSE.txt)
( cd out/dex && "$BT/aapt" add ../unaligned.apk classes.dex )
"$BT/zipalign" -f 4 out/unaligned.apk out/aligned.apk
echo "[5/6] sign (v1 only)"
[ -e cam.keystore ] || keytool -genkeypair -keystore cam.keystore -alias cam -keyalg RSA -keysize 2048 \
  -validity 10000 -storepass android -keypass android -dname "CN=TetherCam"
"$BT/apksigner" sign --ks cam.keystore --ks-pass pass:android --key-pass pass:android \
  --min-sdk-version 10 --v1-signing-enabled true --v2-signing-enabled false --v3-signing-enabled false \
  --out TetherCam.apk out/aligned.apk
echo "[6/6] verify"
"$BT/apksigner" verify --min-sdk-version 10 TetherCam.apk
echo "BUILD OK: $PWD/TetherCam.apk"
