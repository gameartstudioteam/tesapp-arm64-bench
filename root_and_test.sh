#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# TesApp ARM64 bench — boot headless, root via Magisk (rootAVD), install the
# prop+Zygisk module and the test app, then report the emulator signals.
#
# Run AFTER setup_oracle_a1.sh, from the folder that contains:
#   TesApp.apk, magisk-module/ (with zygisk/arm64-v8a.so), this script.
# Bakes in every fix found on the x86_64 bench:
#   * headless "additional setup": populate /data/adb/magisk from the app libs
#   * enable Zygisk in magisk.db
#   * system.prop must NOT spoof ro.hardware (breaks graphics HAL -> boot loop)
# ---------------------------------------------------------------------------
set -euo pipefail
source "$HOME/.tesapp_env"
HERE="$(cd "$(dirname "$0")" && pwd)"
PORT=5554
SER="emulator-$PORT"
RAMDISK="system-images/android-$API/$TAG/$ABI/ramdisk.img"
PKG=com.psv.tesapp

say(){ echo -e "\n[$(date +%H:%M:%S)] == $* =="; }
wait_boot(){
  adb -s "$SER" wait-for-device
  for i in $(seq 1 180); do
    [ "$(adb -s "$SER" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ] && { echo "booted"; return 0; }
    sleep 5
  done
  echo "!! boot timeout"; return 1
}
boot_emu(){
  say "launch emulator headless ($SER)"
  pkill -f "emulator.*$AVD" 2>/dev/null || true; sleep 2
  local accel=""; [ "$(cat "$HOME/.tesapp_kvm" 2>/dev/null)" = "KVM=no" ] && accel="-no-accel"
  nohup emulator -avd "$AVD" -no-window -no-snapshot -no-boot-anim \
      -writable-system -port "$PORT" -gpu swiftshader_indirect $accel \
      >"$HERE/emulator.log" 2>&1 &
  wait_boot
}

# ---- 1. first boot --------------------------------------------------------
boot_emu

# ---- 2. rootAVD -> Magisk into the ramdisk --------------------------------
say "rootAVD (patch arm64 ramdisk with Magisk)"
if [ ! -d "$HERE/rootAVD" ]; then
  git clone --depth=1 https://github.com/newbit1/rootAVD.git "$HERE/rootAVD"
fi
( cd "$HERE/rootAVD" && ANDROID_SERIAL="$SER" bash ./rootAVD.sh "$RAMDISK" ) || true
sleep 3

# rootAVD shuts the AVD down; cold-boot so it loads the patched (Magisk) ramdisk
boot_emu
adb -s "$SER" root >/dev/null 2>&1 || true; sleep 2
say "magisk version"
adb -s "$SER" shell 'su -c "magisk -c" 2>/dev/null || magisk -c' 2>/dev/null | tr -d '\r' || true

# ---- 3. headless "additional setup": populate /data/adb/magisk ------------
say "populate /data/adb/magisk from app libs (arm64)"
cat > /tmp/setup_magisk_env.sh <<'EOS'
#!/system/bin/sh
LIB=$(ls -d /data/app/*/com.topjohnwu.magisk*/lib/arm64 2>/dev/null | head -1)
APK=$(ls /data/app/*/com.topjohnwu.magisk*/base.apk 2>/dev/null | head -1)
M=/data/adb/magisk
mkdir -p "$M"
[ -f "$LIB/libmagisk64.so" ]  && cp -f "$LIB/libmagisk64.so"  "$M/magisk64"
[ -f "$LIB/libmagisk32.so" ]  && cp -f "$LIB/libmagisk32.so"  "$M/magisk32"
[ -f "$LIB/libmagiskinit.so" ] && cp -f "$LIB/libmagiskinit.so" "$M/magiskinit"
[ -f "$LIB/libmagiskboot.so" ] && cp -f "$LIB/libmagiskboot.so" "$M/magiskboot"
[ -f "$LIB/libmagiskpolicy.so" ] && cp -f "$LIB/libmagiskpolicy.so" "$M/magiskpolicy"
[ -f "$LIB/libbusybox.so" ]   && cp -f "$LIB/libbusybox.so"   "$M/busybox"
ln -sf ./magisk64 "$M/magisk"
[ -n "$APK" ] && cp -f "$APK" "$M/magisk.apk"
for f in util_functions.sh boot_patch.sh addon.d.sh module_installer.sh stub.apk; do
  unzip -o "$APK" "assets/$f" -d /data/local/tmp/mkasset >/dev/null 2>&1 && cp -f /data/local/tmp/mkasset/assets/$f "$M/$f" 2>/dev/null
done
chmod -R 0755 "$M"; chcon -R u:object_r:system_file:s0 "$M" 2>/dev/null
echo "populated:"; ls "$M"
EOS
adb -s "$SER" push /tmp/setup_magisk_env.sh /data/local/tmp/ >/dev/null
adb -s "$SER" shell 'su -c "sh /data/local/tmp/setup_magisk_env.sh"' 2>&1 | tr -d '\r' || true

# ---- 4. enable Zygisk -----------------------------------------------------
say "enable Zygisk in magisk.db"
cat > /tmp/enable_zygisk.sh <<'EOS'
#!/system/bin/sh
magisk --sqlite "DELETE FROM settings WHERE key='zygisk';"
magisk --sqlite "INSERT INTO settings (key,value) VALUES ('zygisk',1);"
magisk --sqlite "SELECT * FROM settings;"
EOS
adb -s "$SER" push /tmp/enable_zygisk.sh /data/local/tmp/ >/dev/null
adb -s "$SER" shell 'su -c "sh /data/local/tmp/enable_zygisk.sh"' 2>&1 | tr -d '\r' || true

# ---- 5. install module (prop + service + zygisk/arm64-v8a.so) -------------
say "install module tesapp_prop_spoof"
adb -s "$SER" shell 'mkdir -p /data/local/tmp/mod/zygisk'
adb -s "$SER" push "$HERE/magisk-module/module.prop"            /data/local/tmp/mod/ >/dev/null
adb -s "$SER" push "$HERE/magisk-module/system.prop"            /data/local/tmp/mod/ >/dev/null
adb -s "$SER" push "$HERE/magisk-module/service.sh"             /data/local/tmp/mod/ >/dev/null
adb -s "$SER" push "$HERE/magisk-module/zygisk/arm64-v8a.so"    /data/local/tmp/mod/zygisk/ >/dev/null
cat > /tmp/install_mod.sh <<'EOS'
#!/system/bin/sh
MOD=/data/adb/modules/tesapp_prop_spoof
rm -rf "$MOD"; mkdir -p "$MOD/zygisk"
cp -f /data/local/tmp/mod/module.prop "$MOD/"
cp -f /data/local/tmp/mod/system.prop "$MOD/"
cp -f /data/local/tmp/mod/service.sh  "$MOD/"
cp -f /data/local/tmp/mod/zygisk/arm64-v8a.so "$MOD/zygisk/"
chown -R 0:0 "$MOD"
chmod 0755 "$MOD" "$MOD/zygisk" "$MOD/service.sh"
chmod 0644 "$MOD/module.prop" "$MOD/system.prop" "$MOD/zygisk/arm64-v8a.so"
echo "module files:"; ls -R "$MOD"
EOS
adb -s "$SER" push /tmp/install_mod.sh /data/local/tmp/ >/dev/null
adb -s "$SER" shell 'su -c "sh /data/local/tmp/install_mod.sh"' 2>&1 | tr -d '\r' || true

say "install test app"
adb -s "$SER" install -r "$HERE/TesApp.apk" 2>&1 | tail -2

# ---- 6. reboot & measure --------------------------------------------------
say "reboot to apply module + Zygisk"
adb -s "$SER" reboot
wait_boot
adb -s "$SER" root >/dev/null 2>&1 || true; sleep 2

say "spoof state"
for p in ro.product.model ro.build.fingerprint ro.hardware ro.kernel.qemu; do
  echo "$p = $(adb -s "$SER" shell getprop $p 2>/dev/null | tr -d '\r')"
done
echo "cpuinfo hypervisor lines = $(adb -s "$SER" shell 'grep -ic hypervisor /proc/cpuinfo' 2>/dev/null | tr -d '\r')"
echo "zygote64 zygisk injected = $(adb -s "$SER" shell 'su -c "p=\$(pidof zygote64); grep -c zygisk /proc/\$p/maps"' 2>/dev/null | tr -d '\r')"

say "launch app & capture signals"
adb -s "$SER" logcat -c
adb -s "$SER" shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 5
echo "--- EmuDetect ---"
adb -s "$SER" shell 'logcat -d -s EmuDetect 2>/dev/null' | tr -d '\r' | grep -E "signal:|VERDICT" | tail -20
echo "--- goldfishhide (Zygisk file-hider) ---"
adb -s "$SER" shell 'logcat -d 2>/dev/null | grep -i goldfishhide | tail -10' | tr -d '\r'

say "DONE"
echo "If VERDICT still 'IS EMULATOR', read ./emulator.log and the signal list above."
echo "Note: Build.HARDWARE/ro.hardware=ranchu are spoofed per-APP (not globally, to avoid HAL crash)."
echo "      That per-app spoof + the Zygisk file-hider are what drive the count to 0 — see README."
