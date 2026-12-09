#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
SDK="$HOME/Library/Android/sdk"; BT="$SDK/build-tools/34.0.0"; AJ="$SDK/platforms/android-35/android.jar"
rm -rf out && mkdir -p out/gen out/classes out/dex
"$BT/aapt" package -f -m -J out/gen -M AndroidManifest.xml -S res -I "$AJ"
javac -encoding UTF-8 --release 11 -cp "$AJ" -d out/classes $(find out/gen src -name '*.java')
java -cp "$SDK/build-tools/36.0.0/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$AJ" --output out/dex $(find out/classes -name '*.class')
"$BT/aapt" package -f -M AndroidManifest.xml -S res -I "$AJ" -F out/unaligned.apk
( cd out/dex && "$BT/aapt" add ../unaligned.apk classes.dex )
"$BT/zipalign" -f 4 out/unaligned.apk out/aligned.apk
[ -e relay.keystore ] || keytool -genkeypair -keystore relay.keystore -alias relay -keyalg RSA -keysize 2048 \
  -validity 10000 -storepass android -keypass android -dname "CN=Tether NFC relay"
"$BT/apksigner" sign --ks relay.keystore --ks-pass pass:android --key-pass pass:android --out TetherNfcRelay.apk out/aligned.apk
echo "BUILD OK: $PWD/TetherNfcRelay.apk"
