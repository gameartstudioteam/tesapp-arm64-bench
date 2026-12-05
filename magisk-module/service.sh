#!/system/bin/sh
# Late-boot. Delete QEMU/emulator-specific props that must be absent, and
# re-assert a few props that other services may set back.
until [ "$(getprop sys.boot_completed)" = "1" ]; do sleep 1; done

resetprop --delete ro.kernel.qemu
resetprop --delete ro.kernel.qemu.gles
resetprop --delete ro.boot.qemu
resetprop --delete qemu.hw.mainkeys
resetprop --delete ro.hardware.egl 2>/dev/null

# Re-assert the core identity in case a late setter touched it.
# (ro.hardware / ro.boot.hardware intentionally NOT touched — see system.prop.)
resetprop ro.build.fingerprint "google/shiba/shiba:14/UQ1A.240205.004/11269751:user/release-keys"
resetprop ro.product.model "Pixel 8"

# Mask the QEMU/hypervisor markers in /proc/cpuinfo by bind-mounting a cleaned
# copy over it. Does NOT touch /dev/goldfish* device nodes — those are kernel
# driver artifacts a userspace module cannot remove (see README).
CLEAN=/data/local/tmp/cpuinfo_clean
sed -e 's/ hypervisor//g' -e 's/hypervisor//g' /proc/cpuinfo | grep -ivE 'qemu|virtual' > "$CLEAN"
mount --bind "$CLEAN" /proc/cpuinfo
