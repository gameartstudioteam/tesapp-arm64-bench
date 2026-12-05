#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# TesApp ARM64 bench — GitHub Actions (macOS, Apple Silicon arm64) variant.
# Boots an arm64-v8a emulator (HVF-accelerated), roots it with Magisk via
# rootAVD, installs the prop+Zygisk module and the test app, prints signals.
# Invoked by .github/workflows/arm64-bench.yml on a macos-latest runner.
# ---------------------------------------------------------------------------
set -uo pipefail

API=33
TAG=google_apis
ABI=arm64-v8a
AVD=arm64bench
PORT=5554
SER="emulator-$PORT"
PKG=com.psv.tesapp
HERE="$(cd "$(dirname "$0")" && pwd)"

: "${ANDROID_SDK_ROOT:=${ANDROID_HOME:-$HOME/Library/Android/sdk}}"
export ANDROID_SDK_ROOT ANDROID_HOME="$ANDROID_SDK_ROOT"
export PATH="$ANDROID_SDK_ROOT/cmdline-tools/latest/bin:$ANDROID_SDK_ROOT/platform-tools:$ANDROID_SDK_ROOT/emulator:$PATH"

say(){ echo "::group::$*"; }
end(){ echo "::endgroup::"; }
RAMDISK="system-images/android-$API/$TAG/$ABI/ramdisk.img"

wait_boot(){
  adb -s "$SER" wait-for-device
  for i in $(seq 1 120); do
    [ "$(adb -s "$SER" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ] && { echo "booted"; return 0; }
    sleep 5
  done
  echo "boot timeout"; return 1
}
boot_emu(){
  pkill -f "emulator.*$AVD" 2>/dev/null || true; sleep 2
  nohup "$ANDROID_SDK_ROOT/emulator/emulator" -avd "$AVD" \
    -no-window -no-audio -no-boot-anim -no-snapshot -writable-system \
    -port "$PORT" -gpu swiftshader_indirect >"$HERE/emulator.log" 2>&1 &
  wait_boot
}

say "SDK packages (emulator + arm64 image)"
yes | sdkmanager --licenses >/dev/null 2>&1 || true
sdkmanager "platform-tools" "emulator" "system-images;android-$API;$TAG;$ABI" >/dev/null
yes | sdkmanager --licenses >/dev/null 2>&1 || true
end

say "create AVD ($ABI, xxhdpi/480)"
echo no | avdmanager create avd -n "$AVD" -k "system-images;android-$API;$TAG;$ABI" --force
CFG="$HOME/.android/avd/$AVD.avd/config.ini"
setc(){ grep -q "^$1" "$CFG" && sed -i '' "s|^$1.*|$1 = $2|" "$CFG" || echo "$1 = $2" >> "$CFG"; }
setc "hw.lcd.density" "480"; setc "hw.lcd.width" "1080"; setc "hw.lcd.height" "2340"
setc "hw.ramSize" "4096"; setc "disk.dataPartition.size" "6442450944"; setc "PlayStore.enabled" "false"
end

say "first boot"; boot_emu; end

say "rootAVD (Magisk into ramdisk)"
[ -d "$HERE/rootAVD" ] || git clone --depth=1 https://github.com/newbit1/rootAVD.git "$HERE/rootAVD"
( cd "$HERE/rootAVD" && ANDROID_SERIAL="$SER" bash ./rootAVD.sh "$RAMDISK" ) || true
sleep 3; boot_emu
adb -s "$SER" root >/dev/null 2>&1 || true; sleep 2
adb -s "$SER" shell 'su -c "magisk -c"' 2>/dev/null | tr -d '\r' || true
end

say "headless additional-setup: populate /data/adb/magisk (arm64 libs)"
cat > /tmp/setup_magisk_env.sh <<'EOS'
#!/system/bin/sh
LIB=$(ls -d /data/app/*/com.topjohnwu.magisk*/lib/arm64 2>/dev/null | head -1)
APK=$(ls /data/app/*/com.topjohnwu.magisk*/base.apk 2>/dev/null | head -1)
M=/data/adb/magisk; mkdir -p "$M"
for s in magisk64 magisk32 magiskinit magiskboot magiskpolicy busybox; do
  case $s in magisk64) f=libmagisk64.so;; magisk32) f=libmagisk32.so;; magiskinit) f=libmagiskinit.so;;
    magiskboot) f=libmagiskboot.so;; magiskpolicy) f=libmagiskpolicy.so;; busybox) f=libbusybox.so;; esac
  [ -f "$LIB/$f" ] && cp -f "$LIB/$f" "$M/$s"
done
ln -sf ./magisk64 "$M/magisk"
[ -n "$APK" ] && cp -f "$APK" "$M/magisk.apk"
for f in util_functions.sh boot_patch.sh addon.d.sh module_installer.sh stub.apk; do
  unzip -o "$APK" "assets/$f" -d /data/local/tmp/mkasset >/dev/null 2>&1 && cp -f /data/local/tmp/mkasset/assets/$f "$M/$f" 2>/dev/null
done
chmod -R 0755 "$M"; chcon -R u:object_r:system_file:s0 "$M" 2>/dev/null
ls "$M"
EOS
adb -s "$SER" push /tmp/setup_magisk_env.sh /data/local/tmp/ >/dev/null
adb -s "$SER" shell 'su -c "sh /data/local/tmp/setup_magisk_env.sh"' 2>&1 | tr -d '\r' || true
end

say "enable Zygisk"
cat > /tmp/enable_zygisk.sh <<'EOS'
#!/system/bin/sh
magisk --sqlite "DELETE FROM settings WHERE key='zygisk';"
magisk --sqlite "INSERT INTO settings (key,value) VALUES ('zygisk',1);"
magisk --sqlite "SELECT * FROM settings;"
EOS
adb -s "$SER" push /tmp/enable_zygisk.sh /data/local/tmp/ >/dev/null
adb -s "$SER" shell 'su -c "sh /data/local/tmp/enable_zygisk.sh"' 2>&1 | tr -d '\r' || true
end

say "install module + app"
adb -s "$SER" shell 'mkdir -p /data/local/tmp/mod/zygisk'
adb -s "$SER" push "$HERE/magisk-module/module.prop"         /data/local/tmp/mod/ >/dev/null
adb -s "$SER" push "$HERE/magisk-module/system.prop"         /data/local/tmp/mod/ >/dev/null
adb -s "$SER" push "$HERE/magisk-module/service.sh"          /data/local/tmp/mod/ >/dev/null
adb -s "$SER" push "$HERE/magisk-module/zygisk/arm64-v8a.so" /data/local/tmp/mod/zygisk/ >/dev/null
cat > /tmp/install_mod.sh <<'EOS'
#!/system/bin/sh
MOD=/data/adb/modules/tesapp_prop_spoof
rm -rf "$MOD"; mkdir -p "$MOD/zygisk"
cp -f /data/local/tmp/mod/module.prop "$MOD/"; cp -f /data/local/tmp/mod/system.prop "$MOD/"
cp -f /data/local/tmp/mod/service.sh "$MOD/"; cp -f /data/local/tmp/mod/zygisk/arm64-v8a.so "$MOD/zygisk/"
chown -R 0:0 "$MOD"; chmod 0755 "$MOD" "$MOD/zygisk" "$MOD/service.sh"
chmod 0644 "$MOD/module.prop" "$MOD/system.prop" "$MOD/zygisk/arm64-v8a.so"
ls -R "$MOD"
EOS
adb -s "$SER" push /tmp/install_mod.sh /data/local/tmp/ >/dev/null
adb -s "$SER" shell 'su -c "sh /data/local/tmp/install_mod.sh"' 2>&1 | tr -d '\r' || true
adb -s "$SER" install -r "$HERE/TesApp.apk" 2>&1 | tail -2
end

say "reboot & measure"
adb -s "$SER" reboot; wait_boot
adb -s "$SER" root >/dev/null 2>&1 || true; sleep 2
for p in ro.product.model ro.build.fingerprint ro.hardware ro.kernel.qemu; do
  echo "$p = $(adb -s "$SER" shell getprop $p 2>/dev/null | tr -d '\r')"
done
echo "cpuinfo hypervisor = $(adb -s "$SER" shell 'grep -ic hypervisor /proc/cpuinfo' 2>/dev/null | tr -d '\r')"
echo "zygisk injected = $(adb -s "$SER" shell 'su -c "p=\$(pidof zygote64); grep -c zygisk /proc/\$p/maps"' 2>/dev/null | tr -d '\r')"
adb -s "$SER" logcat -c
adb -s "$SER" shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 6
echo "----- EmuDetect -----"
adb -s "$SER" shell 'logcat -d -s EmuDetect 2>/dev/null' | tr -d '\r' | grep -E "signal:|VERDICT" | tail -20
echo "----- goldfishhide -----"
adb -s "$SER" shell 'logcat -d 2>/dev/null | grep -i goldfishhide | tail -10' | tr -d '\r'
end

verdict="$(adb -s "$SER" shell 'logcat -d -s EmuDetect 2>/dev/null' | tr -d '\r' | grep -oE 'VERDICT: [A-Z ]+\([0-9]+ signals\)|VERDICT: real device' | tail -1)"
echo "FINAL: ${verdict:-<no verdict captured>}"
echo "(Полный 0 требует per-app спуфа Build.HARDWARE/ro.hardware — TA-10, см. README.)"
