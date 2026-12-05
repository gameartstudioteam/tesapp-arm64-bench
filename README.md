Актуализировано: 2026-12-05 20:05

# TesApp ARM64-стенд на Oracle Cloud «Always Free» (Ampere A1)

Запуск рутуемого **arm64-v8a** Android-эмулятора там, где он реально работает —
на **ARM-хосте**. На x86_64-ПК это невозможно: эмулятор (любой версии, проверены
36.1.9 и 31.3.11) выдаёт `PANIC: arm64 is not supported by the QEMU2 emulator on
x86_64 host`. Oracle A1 — ARM64-хост, поэтому arm64-образ идёт нативно.

## 0. Что в комплекте
```
arm64-stand/
  setup_oracle_a1.sh     # провижининг инстанса (1 раз)
  root_and_test.sh       # boot + root(Magisk) + модуль + приложение + замер
  TesApp.apk             # тестовое приложение (Java, архитектуронезависимо)
  magisk-module/         # модуль tesapp_prop_spoof
    module.prop
    system.prop          # БЕЗ ro.hardware (иначе креш графич. HAL -> boot loop)
    service.sh           # del ro.kernel.qemu*, чистка /proc/cpuinfo
    zygisk/
      arm64-v8a.so        # нативный file-hider goldfish/qemu (для этого стенда)
      x86_64.so           # он же для x86-стенда (Magisk сам берёт нужный ABI)
```
(TesApp.apk и magisk-module берутся из `D:\ProjSVN\TesApp`.)

## 1. Создать инстанс Oracle A1 (бесплатно навсегда)
1. cloud.oracle.com → Compute → Instances → Create.
2. Image: **Ubuntu 22.04**. Shape: **VM.Standard.A1.Flex** (Ampere ARM).
   Always Free сейчас даёт ~2 OCPU / 12 GB — хватает (медленно, см. п.4).
3. Сохранить SSH-ключ, дождаться RUNNING, записать публичный IP.

## 2. Залить комплект и запустить провижининг
```bash
scp -r arm64-stand ubuntu@<IP>:~/tesapp
ssh ubuntu@<IP>
cd ~/tesapp && chmod +x *.sh
./setup_oracle_a1.sh          # ставит JDK/adb/SDK/эмулятор/arm64-образ/AVD
# если скрипт только что добавил вас в группу kvm — пере-залогиниться (exit; ssh ...)
```

## 3. Рут + модуль + тест
```bash
cd ~/tesapp && ./root_and_test.sh
```
Скрипт: грузит эмулятор headless → `rootAVD` ставит Magisk в ramdisk → headless
«additional setup» (populate `/data/adb/magisk` из arm64-библиотек приложения
Magisk) → включает Zygisk → ставит модуль (+`zygisk/arm64-v8a.so`) и `TesApp.apk`
→ ребут → запускает приложение и печатает список сигналов детектора.

## 4. Производительность (важно)
- Есть `/dev/kvm` (проверит setup): аппаратное ускорение, терпимо.
- Нет `/dev/kvm` (на A1 вероятно): эмулятор идёт через TCG — **очень медленно**
  (загрузка — минуты). Работает, но запаситесь терпением; скрипты ждут до 15 мин.
- adb — локально на инстансе. Смотреть экран не обязательно; если нужно — VNC +
  убрать `-no-window` в `root_and_test.sh` (`boot_emu`).

## 5. Чего ожидать от замера (честно)
На этом стенде уже закрыто (проверено на x86_64 API 33, логика та же):
- Build.FINGERPRINT/MODEL/PRODUCT/BRAND/MANUFACTURER/BOARD → Pixel 8 (system.prop).
- `ro.kernel.qemu*` удалены; `/proc/cpuinfo` очищен от hypervisor/qemu/virtual.
- На arm64 сигнал **«Unexpected CPU variant for x86»** НЕ возникает (abi = arm64).

Остаётся довести до **0 сигналов** (одинаково для x86_64 и arm64):
1. **Zygisk-инъекция** должна реально подняться: признак — `zygote64 zygisk
   injected = 1` в выводе и строки `goldfishhide: hide …`. Если headless-setup не
   поднял инъекцию (`ro.dalvik.vm.native.bridge=0`), один раз открыть приложение
   **Magisk** по VNC (оно до-настроит Zygisk), затем ребут. Тогда file-hider
   скроет `/dev/goldfish_sync|_pipe`, `/dev/qemu_pipe`.
2. **Per-app спуф `Build.HARDWARE` / `ro.hardware`** (= ranchu) — ГЛОБАЛЬНО
   спуфить нельзя (креш HAL). Нужен in-process спуф в Zygisk-модуле (JNI-перезапись
   `android.os.Build.HARDWARE` + хук `__system_property_get` для `ro.hardware`/
   `ro.boot.hardware`) — **ещё не реализован** в `module.cpp`. Это оставшиеся
   3 сигнала (HARDWARE, ro.hardware, ro.boot.hardware).

То есть «из коробки» скрипт даёт глубокий частичный обход (Build-идентичность,
qemu-пропы, cpuinfo, и — при поднятой Zygisk-инъекции — goldfish-файлы). Полный 0
на arm64 = + доработать per-app hardware-спуф (небольшой патч module.cpp).

Базовый обход доказан независимо: Frida-хук `isEmulator()` и нативный file-hider
через LD_PRELOAD дают 0 сигналов (см. корневой `D:\ProjSVN\TesApp\README.md`).
