#!/bin/zsh
# Installs a camera app (.apk) on the Sony a6500 from any Mac.
#   zsh install-camera-app.sh TetherCam.apk
# First run sets up Sony-PMCA-RE in ~/Sony-PMCA-RE (needs git, python3 and Homebrew's libusb).
# Camera: USB Connection = Mass Storage, plugged straight into the Mac (no hub), showing "USB Mode".
set -e
APK="${1:?usage: zsh install-camera-app.sh <app.apk>}"
APK="${APK:A}"
[ -f "$APK" ] || { echo "not found: $APK"; exit 1; }

if [ ! -d ~/Sony-PMCA-RE/.venv ]; then
  echo "== first run: setting up Sony-PMCA-RE"
  command -v brew >/dev/null || { echo "Homebrew is needed: https://brew.sh"; exit 1; }
  brew list libusb >/dev/null 2>&1 || brew install libusb
  [ -d ~/Sony-PMCA-RE ] || git clone --depth 1 https://github.com/ma1co/Sony-PMCA-RE.git ~/Sony-PMCA-RE
  python3 -m venv ~/Sony-PMCA-RE/.venv
  ~/Sony-PMCA-RE/.venv/bin/pip install -q -r ~/Sony-PMCA-RE/requirements.txt
fi
cd ~/Sony-PMCA-RE

# let the camera's mode switch never cut off a mounted card
for d in $(diskutil list external physical 2>/dev/null | awk '/^\/dev\//{print $1}'); do
  if diskutil info "$d" | grep -qiE 'sony|Media Name: +DSC$'; then echo "unmounting camera card $d"; diskutil unmountDisk "$d"; fi
done
echo "== your Mac password (for USB access):"
sudo -v || exit 1
# macOS's photo import service grabs the camera mid-install; keep it away while installing
( while true; do killall ptpcamerad 2>/dev/null; sleep 0.5; done ) &
KP=$!
trap 'kill $KP 2>/dev/null' EXIT
sudo .venv/bin/python pmca-console.py install -f "$APK"
