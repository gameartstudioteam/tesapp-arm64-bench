#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# TesApp ARM64 bench — Oracle Cloud "Always Free" Ampere A1 (Ubuntu 22.04 arm64)
# Provisioning: deps + Android SDK (cmdline-tools, emulator, arm64 image) + AVD.
# Run ONCE on a fresh A1 instance. Idempotent-ish (safe to re-run).
#
# Host MUST be aarch64 (Ampere A1). On an ARM host the arm64-v8a image runs
# natively — no "QEMU2 on x86_64 host" PANIC (that is why x86 PCs can't do it).
# ---------------------------------------------------------------------------
set -euo pipefail

API=33
TAG=google_apis            # non-playstore => rootable
ABI=arm64-v8a
AVD=Root_Test_ARM64_API33
DENSITY=480                 # xxhdpi
SDK="$HOME/android-sdk"
CLT_URL="https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip"

echo "== 0. sanity: host arch =="
arch="$(uname -m)"
echo "uname -m = $arch"
if [ "$arch" != "aarch64" ] && [ "$arch" != "arm64" ]; then
  echo "!! This host is NOT ARM ($arch). arm64-v8a will NOT run here. Abort." >&2
  exit 1
fi

echo "== 1. system packages =="
sudo apt-get update -y
# JDK for sdkmanager/avdmanager; adb/fastboot (arm64 builds via apt);
# emulator runtime libs; unzip/curl; xvfb for a virtual display (headless).
sudo apt-get install -y --no-install-recommends \
  openjdk-17-jdk-headless unzip curl ca-certificates \
  adb fastboot cpu-checker \
  libc6 libstdc++6 libpulse0 libnss3 libxcomposite1 libxcursor1 libxi6 \
  libxtst6 libxrandr2 libxdamage1 libgl1 libglu1-mesa libasound2 \
  xvfb x11-utils

echo "== 2. KVM availability (acceleration) =="
if [ -e /dev/kvm ]; then
  echo "/dev/kvm present -> hardware acceleration AVAILABLE (fast)."
  sudo apt-get install -y qemu-kvm || true
  sudo usermod -aG kvm "$USER" || true
  KVM=yes
else
  echo "/dev/kvm ABSENT -> emulator will run in software/TCG (SLOW but works on ARM host)."
  KVM=no
fi
echo "KVM=$KVM" > "$HOME/.tesapp_kvm"

echo "== 3. Android cmdline-tools =="
mkdir -p "$SDK/cmdline-tools"
if [ ! -x "$SDK/cmdline-tools/latest/bin/sdkmanager" ]; then
  tmp="$(mktemp -d)"
  curl -L -o "$tmp/clt.zip" "$CLT_URL"
  rm -rf "$SDK/cmdline-tools/latest"
  unzip -q "$tmp/clt.zip" -d "$tmp"
  mkdir -p "$SDK/cmdline-tools/latest"
  mv "$tmp/cmdline-tools/"* "$SDK/cmdline-tools/latest/"
  rm -rf "$tmp"
fi

export ANDROID_SDK_ROOT="$SDK"
export ANDROID_HOME="$SDK"
export PATH="$SDK/cmdline-tools/latest/bin:$SDK/platform-tools:$SDK/emulator:$PATH"

echo "== 4. SDK packages (emulator + arm64 image) =="
yes | sdkmanager --licenses >/dev/null 2>&1 || true
# On an aarch64 host sdkmanager fetches the linux-aarch64 emulator automatically.
sdkmanager --install \
  "platform-tools" \
  "emulator" \
  "system-images;android-$API;$TAG;$ABI"
yes | sdkmanager --licenses >/dev/null 2>&1 || true

echo "== 5. create AVD ($AVD, $ABI, density $DENSITY) =="
echo "no" | avdmanager create avd -n "$AVD" -k "system-images;android-$API;$TAG;$ABI" --force
CFG="$HOME/.android/avd/$AVD.avd/config.ini"
set_cfg() { grep -q "^$1" "$CFG" && sed -i "s|^$1.*|$1 = $2|" "$CFG" || echo "$1 = $2" >> "$CFG"; }
set_cfg "hw.lcd.density" "$DENSITY"
set_cfg "hw.lcd.width"  "1080"
set_cfg "hw.lcd.height" "2340"
set_cfg "hw.ramSize"    "4096"
set_cfg "disk.dataPartition.size" "6442450944"
set_cfg "PlayStore.enabled" "false"
set_cfg "hw.gpu.enabled" "yes"
set_cfg "hw.gpu.mode" "swiftshader_indirect"

echo "== 6. persist env for later scripts =="
cat > "$HOME/.tesapp_env" <<ENV
export ANDROID_SDK_ROOT="$SDK"
export ANDROID_HOME="$SDK"
export PATH="$SDK/cmdline-tools/latest/bin:$SDK/platform-tools:$SDK/emulator:\$PATH"
export AVD="$AVD"
export API="$API"
export TAG="$TAG"
export ABI="$ABI"
ENV

echo
echo "== DONE =="
echo "AVD '$AVD' created. KVM=$KVM."
echo "Next: ./root_and_test.sh   (boots headless, roots via Magisk, installs module+app, reports signals)"
echo "If you logged in before 'usermod -aG kvm' took effect, re-login once so /dev/kvm is usable."
