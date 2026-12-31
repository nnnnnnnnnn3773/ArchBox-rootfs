# ArchBox-rootfs

Сборка образа **Arch Linux ARM aarch64** (rootfs, без ядра) для приложения
[ArchBox](https://github.com/nnnnnnnnnn3773/ArchBox) — запуска Linux внутри
Android-приложения.

Образ собирается на GitHub Actions на нативном ARM-раннере
(`ubuntu-24.04-arm`, без эмуляции): workflow запускает
`build-rootfs.sh` в привилегированном контейнере Arch Linux ARM и публикует
`rootfs-<edition>.tar.xz` + `SHA256SUMS.txt` как ассеты GitHub Release.

## Файлы

- `build-rootfs.sh` — сборка образа pacstrap'ом из пакетов Arch Linux ARM,
  настройка через `provision.sh`, упаковка в `<rootfs>.tar.xz`.
- `provision.sh` — настройка внутри гостя: ключ pacman, зеркала,
  `DisableSandboxFilesystem/Syscalls = yes` (ядро телефона без Landlock),
  маскировка hwdb-хука, пользователь `archbox`, locale, XDG-окружение.
- `packages.txt` — состав пакетов по секциям: `[base]`, `[wayland-desktop]`,
  `[x11-compat]`, `[full]` (первый токен строки — имя пакета).

## Издания

- `--lite` (по умолчанию): `[base] + [wayland-desktop]` — терминал,
  Wayland-стол (labwc/weston), звук (pipewire-pulse), xorg-xwayland.
- `--full`: плюс `[x11-compat]` и `[full]` (git, python, man и т.д.).

## Как собрать

На GitHub: вкладка **Actions → Build ArchBox rootfs → Run workflow**,
выбрать издание. Готовый ассет появится в **Releases** этого репозитория
вместе с `SHA256SUMS.txt`.

Локально (нужен Linux с root или Docker):
`./build-rootfs.sh --lite --force` / `./build-rootfs.sh --docker --full`.

## Запинивание в приложении

После каждого релиза здесь обновить в репозитории ArchBox
(`RootfsInstaller.kt`) одним коммитом три константы:
`DEFAULT_ROOTFS_URL` (URL ассета этого релиза), `PINNED_ROOTFS_SHA256_HEX`
(из `SHA256SUMS.txt` / digest ассета), `PINNED_ROOTFS_SIZE_BYTES`.
Приложение отказывается ставить образ при несовпадении хеша.
