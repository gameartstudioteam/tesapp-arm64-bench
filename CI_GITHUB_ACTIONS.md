Актуализировано: 2026-12-05

# ARM64-стенд через GitHub Actions (macOS, Apple Silicon = arm64)

Бесплатная замена Oracle A1: раннер `macos-latest` — это Apple Silicon (ARM64),
поэтому arm64-v8a эмулятор идёт нативно (HVF-ускорение). Для **публичного** репо
минуты не тарифицируются. Нужен только GitHub-аккаунт (без карты).

## Что делает CI (`.github/workflows/arm64-bench.yml` → `ci_bench.sh`)
1. Ставит arm64 образ `system-images;android-33;google_apis;arm64-v8a` + emulator.
2. Создаёт AVD (xxhdpi/480), грузит headless (`-writable-system`).
3. `rootAVD` → Magisk в ramdisk, cold-boot.
4. Headless additional-setup: populate `/data/adb/magisk` из arm64-библиотек Magisk.
5. Включает Zygisk, ставит модуль `tesapp_prop_spoof` (+`zygisk/arm64-v8a.so`) и `TesApp.apk`.
6. Ребут → печатает спуф-состояние, инъекцию Zygisk и список сигналов детектора в лог.

Логи — в Actions → run → job `bench`. `emulator.log` — отдельным артефактом.

## Как запустить
1. Создать репо (лучше **public** — тогда лимита минут нет). Залить **содержимое
   этой папки `arm64-stand/`** в корень репо (чтобы `ci_bench.sh`, `magisk-module/`,
   `TesApp.apk`, `.github/` лежали в корне).
2. GitHub → вкладка **Actions** → включить workflows (если спросит).
3. Run workflow **arm64-bench** вручную (`workflow_dispatch`) или сделать push.

Я могу создать репо и запушить за вас через `gh` (нужно ваше «да»; public = код
теста станет публичным — секретов там нет). Либо дайте имя приватного репо.

## Ограничения (честно)
- Каждый прогон — свежая эфемерная VM (ничего не сохраняется между запусками).
- «Из коробки» — глубокий частичный обход (та же логика, что проверена на x86_64
  API 33: 10→7 сигналов). Полный **0** требует per-app спуфа `Build.HARDWARE`/
  `ro.hardware` (TA-10, патч `module.cpp` — ещё не реализован) и реально поднятой
  Zygisk-инъекции (headless может не подняться — см. README.md, п.5).
- Таймаут 75 мин: на HVF хватает с запасом.
