#!/usr/bin/env bash
# build-rootfs.ru.sh -- сборка rootfs Arch Linux ARM aarch64 для archbox.
# (Этот файл устанавливается под каноническим именем build-rootfs.sh; см. README.md в этой папке.)
#
# Запускается на Linux-хосте одним из двух способов:
#   * родным способом (хост Arch/ALARM, от root): pacstrap + chroot-настройка.
#   * через Docker (любой Linux-хост с демоном Docker): повторно запускает этот
#     скрипт внутри контейнера archlinuxarm/aarch64, привилегированно,
#     с bind-mount выходного каталога. Используется автоматически, когда
#     запуск не от root, или принудительно с --docker.
#
# Результат: каталог rootfs (по умолчанию: <script-dir>/out/rootfs) плюс,
# если не указан --no-tar, <rootfs>.tar.xz с этим каталогом и
# фиксированным числовым владением (0:0). Tarball — артефакт, который
# устанавливает приложение Android; живой каталог нужен для осмотра/тестирования.
#
# ЭКСПЕРИМЕНТАЛЬНО (m3-rootfs-v2, по умолчанию ВЫКЛ.): флаг --with-kgal-mesa
# после pacstrap пересобирает Mesa внутри гостя из upstream-тарбола той же
# версии с -Dfreedreno-kmds=msm,kgsl. Без флага поведение не меняется.
#
# Защитные ограничения:
#   * Отказ запускаться не от root без Docker.
#   * Отказ перезаписывать непустой каталог rootfs или существующий
#     tarball без явного --force.
#   * Отказ от небезопасных путей --out (/, системные каталоги, каталог скрипта, $HOME).
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
PACKAGES_FILE="$SCRIPT_DIR/packages.txt"
PROVISION_FILE="$SCRIPT_DIR/provision.sh"
MESA_KGAL_PATCH_DIR="$SCRIPT_DIR/patches/mesa-kgsl"
KWIN_PATCH_DIR="$SCRIPT_DIR/patches/kwin"
DOCKER_IMAGE="${ARCHBOX_DOCKER_IMAGE:-archlinuxarm/aarch64:latest}"
DOCKER_PLATFORM="${ARCHBOX_DOCKER_PLATFORM:-linux/arm64}"

EDITION="lite"
FORCE=0
NO_TAR=0
WITH_KGAL_MESA=0
WITH_PATCHED_KWIN=0
FORCE_DOCKER=0
IN_DOCKER=0
MIRROR=""
OUT_DIR=""
ROOTFS=""
ARCHIVE=""
MODE=""
MIRROR_WORK=""
PACSTRAP_ARGS=(-G -M)
PACKAGES=()

log() { printf '[build] %s\n' "$*"; }
warn() { printf '[build] WARN: %s\n' "$*" >&2; }
die() { printf '[build] ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
Использование: build-rootfs.sh [--lite|--full] [--out DIR] [--force] [--no-tar]
                       [--docker] [--mirror URL] [--with-kgal-mesa]

Собирает rootfs Arch Linux ARM aarch64 из packages.txt с помощью pacstrap,
настраивает его через provision.sh и архивирует в <rootfs>.tar.xz
(фиксированный владелец 0:0).

Редакции (см. packages.txt):
  --lite   [base] + [wayland-desktop]                  (по умолчанию)
  --full   [base] + [wayland-desktop] + [x11-compat] + [full]
  --kde    [base] + [wayland-desktop] + [kde]          (KDE Plasma поверх lite)

Параметры:
  --edition lite|full|kde   То же, что --lite/--full/--kde.
  --out DIR             Каталог rootfs, создаваемый внутри.
                        По умолчанию: <script-dir>/out/rootfs
                        Архив: <DIR>.tar.xz рядом с ним.
  --force               Разрешить замену непустого каталога rootfs и/или
                        существующего tarball. Без него скрипт
                        отказывается перезаписывать и то, и другое.
  --no-tar              Оставить только каталог rootfs, без tar.xz.
  --with-kgal-mesa      ЭКСПЕРИМЕНТАЛЬНО (по умолчанию выкл.): после pacstrap
                        пересобрать Mesa той же версии из upstream-тарбола с
                        -Dfreedreno-kmds=msm,kgsl внутри гостя. Патчи (необя-
                        зательно): patches/mesa-kgsl/*.patch рядом со скриптом.
  --docker              Принудительно собирать через Docker (автоматически,
                        когда запуск не от root).
  --mirror URL          Базовый URL зеркала ALARM, например
                        https://geo.mirror.archlinuxarm.org
                        По умолчанию: mirrorlist хоста/контейнера.
  -h, --help            Показать эту справку.

Требования к хосту: родная сборка требует root + pacstrap (arch-install-scripts)
на Arch/ALARM. Сборка через Docker требует демона Docker; на хосте x86_64
для образа aarch64 также нужны qemu/binfmt (см. README.md). Сборка в любом
случае выполняется от root, поэтому без Docker скрипт отказывается
запускаться не от root.

Примеры:
  ./build-rootfs.sh --lite
  ./build-rootfs.sh --docker --full --force
  sudo ./build-rootfs.sh --lite --out out/lite/rootfs
EOF
}

die_missing_file() {
    die "$1 не найден (ожидался рядом с build-rootfs.sh в $SCRIPT_DIR)"
}

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --lite) EDITION="lite" ;;
            --kde) EDITION="kde" ;;
            --full) EDITION="full" ;;
            --edition)
                shift
                [ "$#" -ge 1 ] || die "--edition требует значение (lite или full)"
                case "$1" in
                    lite | full | kde) EDITION="$1" ;;
                    *) die "--edition должно быть lite, full или kde (получено: $1)" ;;
                esac
                ;;
            --edition=*)
                case "${1#--edition=}" in
                    lite | full | kde) EDITION="${1#--edition=}" ;;
                    *) die "--edition должно быть lite, full или kde (получено: ${1#--edition=})" ;;
                esac
                ;;
            --force) FORCE=1 ;;
            --no-tar) NO_TAR=1 ;;
            --with-kgal-mesa) WITH_KGAL_MESA=1 ;;
            --with-patched-kwin) WITH_PATCHED_KWIN=1 ;;
            --docker) FORCE_DOCKER=1 ;;
            --in-docker) IN_DOCKER=1 ;;
            --out)
                shift
                [ "$#" -ge 1 ] || die "--out требует аргумент-каталог"
                OUT_DIR="$1"
                ;;
            --out=*) OUT_DIR="${1#--out=}" ;;
            --mirror)
                shift
                [ "$#" -ge 1 ] || die "--mirror требует аргумент URL"
                MIRROR="$1"
                ;;
            --mirror=*) MIRROR="${1#--mirror=}" ;;
            -h | --help)
                usage
                exit 0
                ;;
            *)
                die "неизвестный аргумент: $1 (см. --help)"
                ;;
        esac
        shift
    done
    [ -n "$OUT_DIR" ] || OUT_DIR="$SCRIPT_DIR/out/rootfs"
    case "$OUT_DIR" in
        /*) ROOTFS="$OUT_DIR" ;;
        *) ROOTFS="$PWD/$OUT_DIR" ;;
    esac
    # Нормализуем завершающий слэш (но никогда не превращаем "/" в "").
    if [ "$ROOTFS" != "/" ]; then
        ROOTFS="${ROOTFS%/}"
    fi
    ARCHIVE="${ROOTFS}.tar.xz"
}

assert_safe_rootfs_path() {
    local p="$ROOTFS"
    if [ -z "$p" ] || [ "$p" = "/" ]; then
        die "отказ: небезопасный путь --out: '${p:-<пусто>}'"
    fi
    case "$(basename -- "$p")" in
        . | .. | "") die "отказ: небезопасный путь --out: $p" ;;
    esac
    case "$p" in
        /etc | /usr | /bin | /sbin | /boot | /var | /home | /root)
            die "отказ: небезопасный путь --out (системный каталог): $p"
            ;;
    esac
    if [ "$p" = "$SCRIPT_DIR" ]; then
        die "отказ: --out равен каталогу скрипта: $p"
    fi
    case "${SCRIPT_DIR}/" in
        "$p"/*) die "отказ: --out содержит каталог скрипта: $p" ;;
    esac
    if [ -n "${HOME:-}" ] && [ "$p" = "$HOME" ]; then
        die "отказ: --out равен \$HOME: $p"
    fi
}

dir_nonempty() {
    [ -n "$(find "$1" -mindepth 1 -print -quit 2>/dev/null)" ]
}

guard_overwrite() {
    if [ -e "$ROOTFS" ] && [ ! -d "$ROOTFS" ]; then
        die "$ROOTFS существует и не является каталогом; удалите его или выберите другой --out"
    fi
    if [ -d "$ROOTFS" ] && dir_nonempty "$ROOTFS" && [ "$FORCE" -ne 1 ]; then
        die "отказ: непустой rootfs не будет перезаписан: $ROOTFS (передайте --force для замены)"
    fi
    if [ "$NO_TAR" -ne 1 ] && [ -e "$ARCHIVE" ] && [ "$FORCE" -ne 1 ]; then
        die "отказ: существующий архив не будет перезаписан: $ARCHIVE (передайте --force или --no-tar)"
    fi
}

# Удаляет предыдущую сборку. Вызывается только после assert_safe_rootfs_path.
remove_previous_build() {
    if [ -d "$ROOTFS" ] && dir_nonempty "$ROOTFS" && [ "$FORCE" -eq 1 ]; then
        log "--force: удаляется предыдущий rootfs $ROOTFS"
        rm -rf -- "$ROOTFS"
    fi
    if [ -f "$ARCHIVE" ] && [ "$FORCE" -eq 1 ]; then
        log "--force: удаляется предыдущий архив $ARCHIVE"
        rm -f -- "$ARCHIVE"
    fi
}

parse_packages() {
    local edition="$1"
    awk -v edition="$edition" '
        /^[[:space:]]*\[/ {
            section = $0
            gsub(/^[[:space:]]*\[|\][[:space:]]*$/, "", section)
            next
        }
        /^[[:space:]]*(#|$)/ { next }
        {
            if (section == "base" || section == "wayland-desktop") print $1
            else if (edition == "full" && (section == "x11-compat" || section == "full")) print $1
            else if (edition == "kde" && section == "kde") print $1
        }
    ' "$PACKAGES_FILE" | awk '!seen[$0]++'
}

load_packages() {
    local tmp required
    tmp="$(mktemp)"
    if ! parse_packages "$EDITION" > "$tmp"; then
        rm -f "$tmp"
        die "не удалось разобрать $PACKAGES_FILE"
    fi
    mapfile -t PACKAGES < "$tmp"
    rm -f "$tmp"
    [ "${#PACKAGES[@]}" -gt 0 ] || die "для редакции '$EDITION' не разобрано ни одного пакета из $PACKAGES_FILE"
    for required in base pacman mesa wayland xorg-xwayland foot labwc; do
        if ! printf '%s\n' "${PACKAGES[@]}" | grep -qx -- "$required"; then
            die "в редакции '$EDITION' отсутствует обязательный пакет '$required' в $PACKAGES_FILE"
        fi
    done
    if [ "$EDITION" = "kde" ]; then
        for required in kwin plasma-workspace; do
            if ! printf '%s\n' "${PACKAGES[@]}" | grep -qx -- "$required"; then
                die "в редакции 'kde' отсутствует обязательный пакет '$required' в $PACKAGES_FILE"
            fi
        done
    fi
    if [ "$EDITION" = "full" ]; then
        for required in xterm git; do
            if ! printf '%s\n' "${PACKAGES[@]}" | grep -qx -- "$required"; then
                die "в редакции 'full' отсутствует обязательный пакет '$required' в $PACKAGES_FILE"
            fi
        done
    fi
    log "редакция $EDITION: пакетов ${#PACKAGES[@]}: ${PACKAGES[*]}"
}

docker_available() {
    command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1
}

resolve_mode() {
    if [ "$IN_DOCKER" -eq 1 ]; then
        MODE="host"
        return 0
    fi
    if [ "$FORCE_DOCKER" -eq 1 ]; then
        docker_available || die "указан --docker, но Docker недоступен (демон остановлен или пользователю запрещён доступ к нему)"
        MODE="docker"
        return 0
    fi
    if [ "$(id -u)" -eq 0 ]; then
        MODE="host"
        return 0
    fi
    if docker_available; then
        MODE="docker"
        return 0
    fi
    die "отказ: запуск не от root без Docker запрещён: pacstrap/chroot требуют root. Запустите повторно с sudo на хосте Arch/ALARM либо установите/запустите Docker (или передайте --docker при работающем демоне)."
}

run_in_docker() {
    local out_parent inner_out
    local -a inner_args=()
    out_parent="$(dirname -- "$ROOTFS")"
    inner_out="/out/$(basename -- "$ROOTFS")"
    mkdir -p -- "$out_parent"

    inner_args=(--in-docker --edition "$EDITION" --out "$inner_out")
    if [ "$FORCE" -eq 1 ]; then inner_args+=(--force); fi
    if [ "$NO_TAR" -eq 1 ]; then inner_args+=(--no-tar); fi
    if [ "$WITH_KGAL_MESA" -eq 1 ]; then inner_args+=(--with-kgal-mesa); fi
    if [ "$WITH_PATCHED_KWIN" -eq 1 ]; then inner_args+=(--with-patched-kwin); fi
    if [ -n "$MIRROR" ]; then inner_args+=(--mirror "$MIRROR"); fi

    log "сборка в Docker-образе $DOCKER_IMAGE (платформа $DOCKER_PLATFORM, privileged)"
    case "$(uname -m)" in
        aarch64 | arm64) ;;
        *)
            warn "архитектура хоста — $(uname -m), а не arm64: образу aarch64 нужны qemu/binfmt на хосте,"
            warn "например: docker run --privileged --rm tonistiigi/binfmt --install arm64"
            ;;
    esac
    log "rootfs будет записан на хосте по пути $ROOTFS"
    docker run --rm --privileged --platform "$DOCKER_PLATFORM" \
        -v "$SCRIPT_DIR:/work:ro" \
        -v "$out_parent:/out" \
        "$DOCKER_IMAGE" /bin/bash /work/build-rootfs.sh "${inner_args[@]}"
}

cleanup_mirror_work() {
    if [ -n "${MIRROR_WORK:-}" ] && [ -d "$MIRROR_WORK" ]; then
        rm -rf -- "$MIRROR_WORK"
    fi
}
trap cleanup_mirror_work EXIT

prepare_mirror_conf() {
    [ -n "$MIRROR" ] || return 0
    [ -f /etc/pacman.conf ] || die "--mirror требует хостовый /etc/pacman.conf, из которого строится конфигурация"
    MIRROR_WORK="$(mktemp -d)"
    printf 'Server = %s/$arch/$repo\n' "${MIRROR%/}" > "$MIRROR_WORK/mirrorlist"
    cp -- /etc/pacman.conf "$MIRROR_WORK/pacman.conf"
    sed -i "s|^[[:space:]]*Include[[:space:]]*=.*pacman\.d/mirrorlist.*|Include = $MIRROR_WORK/mirrorlist|" "$MIRROR_WORK/pacman.conf"
    if ! grep -qF "Include = $MIRROR_WORK/mirrorlist" "$MIRROR_WORK/pacman.conf"; then
        die "указан --mirror, но в хостовом /etc/pacman.conf нет строки Include для mirrorlist, которую можно переписать"
    fi
    PACSTRAP_ARGS=(-G -M -C "$MIRROR_WORK/pacman.conf")
    log "переопределение зеркала: $MIRROR (целевой mirrorlist также переписывается после pacstrap)"
}

# Builder-side pacman needs the download sandbox off too: pacstrap runs
# the HOST pacman (config /etc/pacman.conf) to download into the target
# root. In containers on GitHub-hosted runners Landlock is unusable
# (kernel/seccomp), and pacman's sandbox then aborts every sync with
# "restricting filesystem access failed because Landlock is not
# supported by the kernel!" (CI run 52814440718). The guest side is
# handled by provision.sh; this covers the builder side. Keys match
# provision.sh (pacman >= 7.1 fine-grained pair).
disable_builder_pacman_sandbox() {
    [ -f /etc/pacman.conf ] || return 0
    grep -q '^\[options\]' /etc/pacman.conf || return 0
    # Plain DisableSandbox works on pacman >= 7.0 (alias for both
    # fine-grained keys on >= 7.1); the ALARM container pacman predates
    # the fine-grained keys and warns "not recognized" for them, so set
    # all three keys.
    if ! grep -Eq '^[[:space:]]*DisableSandbox[[:space:]]*=' /etc/pacman.conf; then
        sed -i '/^\[options\][[:space:]]*$/a DisableSandbox = yes' /etc/pacman.conf \
            || warn "не удалось добавить DisableSandbox в /etc/pacman.conf сборщика"
    fi
    if ! grep -Eq '^[[:space:]]*DisableSandboxFilesystem[[:space:]]*=' /etc/pacman.conf; then
        sed -i '/^\[options\][[:space:]]*$/a DisableSandboxFilesystem = yes' /etc/pacman.conf \
            || warn "не удалось добавить DisableSandboxFilesystem в /etc/pacman.conf сборщика"
    fi
    if ! grep -Eq '^[[:space:]]*DisableSandboxSyscalls[[:space:]]*=' /etc/pacman.conf; then
        sed -i '/^\[options\][[:space:]]*$/a DisableSandboxSyscalls = yes' /etc/pacman.conf \
            || warn "не удалось добавить DisableSandboxSyscalls в /etc/pacman.conf сборщика"
    fi
}

require_host_tools() {
    local cmd
    if [ "$(id -u)" -ne 0 ]; then
        die "отказ: запуск не от root без Docker запрещён (uid $(id -u)); используйте sudo на хосте Arch/ALARM или --docker"
    fi
    for cmd in pacstrap tar xz awk sed grep find install chroot; do
        command -v "$cmd" >/dev/null 2>&1 || die "не найдена обязательная команда хоста: $cmd (для родной сборки на Arch/ALARM нужны arch-install-scripts; иначе используйте --docker)"
    done
    [ -f "$PACKAGES_FILE" ] || die_missing_file "$PACKAGES_FILE"
    [ -f "$PROVISION_FILE" ] || die_missing_file "$PROVISION_FILE"
}

run_provision_in_rootfs() {
    # Намеренно остаётся внутри образа: приложение/лаунчер может повторно запустить его
    # при первой загрузке (он идемпотентен).
    mkdir -p -- "$ROOTFS/usr/local/share/archbox"
    install -m 0755 "$PROVISION_FILE" "$ROOTFS/usr/local/share/archbox/provision.sh"
    log "гость настраивается через chroot (его строки вывода имеют префикс [provision])"
    if command -v arch-chroot >/dev/null 2>&1; then
        arch-chroot "$ROOTFS" /bin/bash /usr/local/share/archbox/provision.sh
    else
        chroot "$ROOTFS" /bin/bash /usr/local/share/archbox/provision.sh
    fi
}

# ================================= EXPERIMENTAL ================================
# build_kgal_mesa_in_rootfs -- OPTIONAL (default off, --with-kgal-mesa):
# rebuilds Mesa *inside the guest* from the upstream tarball of the exact
# version pacstrap just installed (queried via `pacman -Q mesa` in the guest
# chroot BEFORE any sync), with -Dfreedreno-kmds=msm,kgsl, and installs it
# over the guest /usr. Stock `mesa` stays in packages.txt and the default
# path is untouched: with the flag off this function returns immediately.
#
# Explicit download+meson is used instead of makepkg/PKGBUILD (asp/abs):
# makepkg refuses to run as root (the guest chroot is root), and ALARM's
# aarch64 PKGBUILD meson flags are deliberately NOT reproduced here -- only
# the KGAL delta is added on top of Meson's defaults (see DIFF-NOTES.md).
#
# Patches: *.patch files in $MESA_KGAL_PATCH_DIR ($SCRIPT_DIR/patches/
# mesa-kgsl/) are copied to /archbox-build/mesa-patches in the guest and
# applied with `patch -p1` before meson setup. An empty/absent patch dir
# is fine (pure -D flag rebuild). TODO: port patches from m3-mesa-kgsl.
#
# Risks (accepted for EXPERIMENTAL): the tarball .sig is NOT verified;
# `pacman -Sy` inside the guest is a partial sync; build deps (base-devel,
# meson, ...) stay installed in the image; a later guest `pacman -Syu mesa`
# overwrites this build with stock Mesa (pacman db entry is unchanged).
# ==============================================================================
build_kgal_mesa_in_rootfs() {
    [ "$WITH_KGAL_MESA" -eq 1 ] || return 0
    local -a chroot_cmd=()
    log "EXPERIMENTAL (--with-kgal-mesa): rebuilding Mesa with -Dfreedreno-kmds=msm,kgsl inside the guest"
    if [ -d "$MESA_KGAL_PATCH_DIR" ]; then
        log "mesa-kgsl patches taken from $MESA_KGAL_PATCH_DIR"
    else
        warn "no patch dir $MESA_KGAL_PATCH_DIR; building with the -Dfreedreno-kmds flag only (TODO: port patches from m3-mesa-kgsl)"
    fi
    mkdir -p -- "$ROOTFS/archbox-build/mesa-patches"
    if [ -d "$MESA_KGAL_PATCH_DIR" ]; then
        cp -a -- "$MESA_KGAL_PATCH_DIR"/. "$ROOTFS/archbox-build/mesa-patches/"
    fi
    if command -v arch-chroot >/dev/null 2>&1; then
        chroot_cmd=(arch-chroot "$ROOTFS")
    else
        chroot_cmd=(chroot "$ROOTFS")
    fi
    if ! "${chroot_cmd[@]}" /bin/bash -s <<'MESA_EOF'
set -euo pipefail
# --- EXPERIMENTAL KGAL Mesa build (runs INSIDE the guest, as root) ---
log_guest() { printf '[mesa-kgal] %s\n' "$*"; }
# 1) Pin: exact version pacstrap installed, queried BEFORE any -Sy
#    (epoch and pkgrel stripped: e.g. "1:25.1.2-1" -> tarball "25.1.2").
mesa_full="$(pacman -Q mesa | awk '{print $2}')"
mesa_ver="${mesa_full%%-*}"
mesa_ver="${mesa_ver#*:}"
if [ -z "$mesa_ver" ]; then
    printf '[mesa-kgal] ERROR: cannot determine installed mesa version\n' >&2
    exit 1
fi
log_guest "installed mesa version=$mesa_full (upstream tarball version=$mesa_ver)"
mkdir -p /var/cache/pacman/pkg
mount -t proc proc /proc 2>/dev/null || true
sed -i 's/^CheckSpace/#CheckSpace/' /etc/pacman.conf 2>/dev/null || true
pacman-key --init >/dev/null 2>&1 || true
pacman-key --populate archlinuxarm >/dev/null 2>&1 || true
df -h / /var/cache/pacman/pkg /tmp 2>/dev/null | head -n 6 || true
# 2) Build toolchain inside the guest (stays installed; see notes above).
#    python/python-mako are Mesa's meson-time prerequisites, not in lite.
pacman -Sy --noconfirm --disable-sandbox --needed base-devel meson ninja python python-mako python-packaging python-yaml python-pycparser cython spirv-tools spirv-llvm-translator libclc clang llvm patch curl xz tar
# 3) Upstream tarball for the pinned version (not the Arch PKGBUILD; the
#    .tar.xz.sig is NOT verified -- flagged risk, keys are not provisioned).
work=/tmp/mesa-build
rm -rf -- "$work"
mkdir -p -- "$work"
cd "$work"
curl -fLO "https://mesa.freedesktop.org/archive/mesa-${mesa_ver}.tar.xz"
tar -xf "mesa-${mesa_ver}.tar.xz"
cd "mesa-${mesa_ver}"
# 4) Optional patches from the staging patch dir (empty dir = none).
shopt -s nullglob
for p in /archbox-build/mesa-patches/*.patch; do
    log_guest "applying patch: $p"
    patch -p1 -i "$p"
done
shopt -u nullglob
# 5) Meson: Meson defaults + ONLY the KGAL delta vs. pacstrap Mesa.
#    Full Arch PKGBUILD flag parity is intentionally NOT claimed (TODO).
meson setup build \
    --prefix=/usr \
    --buildtype=plain \
    -Dfreedreno-kmds=msm,kgsl \
    -Dvulkan-drivers=freedreno
meson compile -C build
meson install -C build
log_guest "KGAL Mesa installed over /usr in guest (pacman db entry unchanged; pacman -Syu mesa will overwrite)"
umount /proc 2>/dev/null || true
rm -rf -- "$work" /archbox-build/mesa-patches
MESA_EOF
    then
        rm -rf -- "$ROOTFS/archbox-build/mesa-patches"
        die "EXPERIMENTAL KGAL Mesa build failed (see [mesa-kgal] output above); rebuild without --with-kgal-mesa for the stock image"
    fi
    rm -rf -- "$ROOTFS/archbox-build/mesa-patches"
    log "EXPERIMENTAL KGAL Mesa build installed in guest (build toolchain remains in image)"
}

# build_kwin_in_rootfs -- OPTIONAL (default off, --with-patched-kwin, kde
# edition only): rebuilds KWin from the upstream tarball of the exact
# version pacstrap installed, with the nested-desktop patches from
# patches/kwin/ (copied from DroidDeck: nested scale respect, explicit
# nested render-node selection, nested scroll-source forwarding), and
# installs kwin_wayland + libkwin.so over the guest /usr. Modeled on
# DroidDeck's tools/desktop-kde/build-kwin.sh. The tarball signature is
# NOT verified (same accepted risk as the KGAL Mesa rebuild).
build_kwin_in_rootfs() {
    [ "$WITH_PATCHED_KWIN" -eq 1 ] || return 0
    [ "$EDITION" = "kde" ] || return 0
    log "building patched KWin inside the guest (patches/kwin)"
    [ -d "$KWIN_PATCH_DIR" ] || die "patch dir $KWIN_PATCH_DIR missing"
    mkdir -p -- "$ROOTFS/archbox-build/kwin-patches"
    cp -a -- "$KWIN_PATCH_DIR"/. "$ROOTFS/archbox-build/kwin-patches/"
    local -a chroot_cmd=()
    if command -v arch-chroot >/dev/null 2>&1; then
        chroot_cmd=(arch-chroot "$ROOTFS")
    else
        chroot_cmd=(chroot "$ROOTFS")
    fi
    if ! "${chroot_cmd[@]}" /bin/bash -s <<'KWIN_EOF'
set -euo pipefail
log_guest() { printf '[kwin-patched] %s\n' "$*"; }
kwin_full="$(pacman -Q kwin | awk '{print $2}')"
kwin_ver="${kwin_full%%-*}"
kwin_ver="${kwin_ver#*:}"
if [ -z "$kwin_ver" ]; then
    log_guest "ERROR: cannot determine installed kwin version"
    exit 1
fi
log_guest "installed kwin version=$kwin_full (upstream tarball version=$kwin_ver)"
mkdir -p /var/cache/pacman/pkg
mount -t proc proc /proc 2>/dev/null || true
sed -i 's/^CheckSpace/#CheckSpace/' /etc/pacman.conf 2>/dev/null || true
pacman-key --init >/dev/null 2>&1 || true
pacman-key --populate archlinuxarm >/dev/null 2>&1 || true
df -h / /var/cache/pacman/pkg /tmp 2>/dev/null | head -n 6 || true
pacman -Sy --noconfirm --disable-sandbox --needed base-devel cmake ninja extra-cmake-modules vulkan-headers plasma-wayland-protocols curl xz tar patch
work=/tmp/kwin-build
rm -rf -- "$work"
mkdir -p -- "$work"
cd "$work"
curl -fLO "https://download.kde.org/stable/plasma/${kwin_ver}/kwin-${kwin_ver}.tar.xz"
tar -xf "kwin-${kwin_ver}.tar.xz"
cd "kwin-${kwin_ver}"
shopt -s nullglob
for p in /archbox-build/kwin-patches/*.patch; do
    log_guest "applying patch: $p"
    patch -p1 -i "$p"
done
shopt -u nullglob
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr \
    -DCMAKE_INSTALL_LIBEXECDIR=lib -DCMAKE_SKIP_RPATH=ON -DBUILD_TESTING=OFF
cmake --build build --target kwin_wayland --parallel "$(nproc)"
install -m 0755 build/bin/kwin_wayland /usr/bin/kwin_wayland
lib="$(find build -name "libkwin.so.${kwin_ver}" | head -n 1)"
if [ -z "$lib" ]; then
    log_guest "ERROR: libkwin.so.${kwin_ver} not found in build output"
    exit 1
fi
install -m 0755 "$lib" "/usr/lib/libkwin.so.${kwin_ver}"
grep -aq DROIDDECK_NESTED_SCALE "/usr/lib/libkwin.so.${kwin_ver}" \
    || { log_guest "ERROR: patched marker missing in libkwin"; exit 1; }
log_guest "patched KWin installed (/usr/bin/kwin_wayland + libkwin.so.${kwin_ver})"
umount /proc 2>/dev/null || true
rm -rf -- "$work" /archbox-build/kwin-patches
KWIN_EOF
    then
        rm -rf -- "$ROOTFS/archbox-build/kwin-patches"
        die "patched KWin build failed (see [kwin-patched] output above); rebuild without --with-patched-kwin for the stock image"
    fi
    rm -rf -- "$ROOTFS/archbox-build/kwin-patches"
    log "patched KWin installed in guest"
}

build_on_host() {
    require_host_tools
    disable_builder_pacman_sandbox
    prepare_mirror_conf
    remove_previous_build
    mkdir -p -- "$ROOTFS"

    log "pacstrap (${EDITION}) в $ROOTFS — скачиваются все пакеты, это может занять время"
    pacstrap "${PACSTRAP_ARGS[@]}" "$ROOTFS" "${PACKAGES[@]}"

    if [ -n "$MIRROR" ]; then
        mkdir -p -- "$ROOTFS/etc/pacman.d"
        printf 'Server = %s/$arch/$repo\n' "${MIRROR%/}" > "$ROOTFS/etc/pacman.d/mirrorlist"
        log "записан целевой mirrorlist для $MIRROR (provision.sh оставляет его включённым)"
    fi

    # EXPERIMENTAL (default off): optional KGAL Mesa rebuild right after
    # pacstrap; returns immediately unless --with-kgal-mesa was passed.
    build_kgal_mesa_in_rootfs

    # Optional (kde edition): patched KWin rebuild (nested scale/render
    # node/scroll patches); returns unless --with-patched-kwin was passed.
    build_kwin_in_rootfs

    # Гигиена образа перед настройкой:
    #   resolv.conf: удаляем любую копию с хоста, оставленную pacstrap/arch-chroot;
    #     заглушку записывает provision.sh.
    #   machine-id: никогда не поставляем общий ID; он пересоздаётся при первой загрузке.
    rm -f -- "$ROOTFS/etc/resolv.conf"
    if [ -e "$ROOTFS/etc/machine-id" ]; then
        rm -f -- "$ROOTFS/etc/machine-id"
        log "удалён поставляемый /etc/machine-id (пересоздаётся при первой загрузке)"
    fi
    if [ -e "$ROOTFS/var/lib/dbus/machine-id" ]; then
        rm -f -- "$ROOTFS/var/lib/dbus/machine-id"
    fi

    run_provision_in_rootfs

    # Desktop device skeleton, written HOST-side on purpose: arch-chroot
    # bind-mounts the host /dev and tmpfs-mounts /tmp inside the guest, so
    # anything provision.sh creates under /dev or /tmp lands on those
    # ephemeral mounts and never reaches the image. These plain entries
    # (shm dir, dri/kgsl symlinks to the host nodes) must be created here.
    mkdir -p -- "$ROOTFS/dev/shm" "$ROOTFS/dev/dri" \
        "$ROOTFS/tmp/.X11-unix" "$ROOTFS/tmp/.ICE-unix"
    chmod 1777 "$ROOTFS/dev/shm" "$ROOTFS/tmp/.X11-unix" "$ROOTFS/tmp/.ICE-unix"
    ln -sfn /dev/dri/renderD128 "$ROOTFS/dev/dri/renderD128"
    ln -sfn /dev/dri/card0 "$ROOTFS/dev/dri/card0"
    ln -sfn /dev/kgsl-3d0 "$ROOTFS/dev/kgsl-3d0"
    log "desktop dev skeleton written host-side (dev/shm, dev/dri symlinks, tmp/.X11-unix, tmp/.ICE-unix)"

    # Overlay files shipped in the image (session launcher scripts).
    if [ -d "$SCRIPT_DIR/overlay" ]; then
        cp -a -- "$SCRIPT_DIR/overlay"/. "$ROOTFS"/
        chmod 0755 "$ROOTFS/usr/local/bin/archbox-session-bus" \
            "$ROOTFS/usr/local/bin/archbox-desktop" \
            "$ROOTFS/usr/local/bin/kwin_wayland_wrapper" 2>/dev/null || true
        log "overlay установлен в образ (archbox-session-bus, archbox-desktop, kwin_wayland_wrapper)"
    fi

    # arch-chroot копирует resolv.conf хоста в гостя перед
    # запуском provision.sh, а provision.sh сохраняет существующий
    # resolv.conf. Сбрасываем к заглушке, чтобы в поставляемом образе не
    # зашивался DNS build-хоста; во время работы лаунчер всё равно монтирует настоящий
    # resolv.conf хоста поверх этого файла.
    cat > "$ROOTFS/etc/resolv.conf" <<'EOF'
# archbox placeholder DNS. The launcher bind-mounts the host
# resolv.conf over this file at runtime; that version takes
# precedence. Edit only if you run the guest without the launcher.
nameserver 1.1.1.1
nameserver 8.8.8.8
EOF
    chmod 0644 "$ROOTFS/etc/resolv.conf"

    # pacstrap оставляет скачанные пакеты в кеше целевого каталога; это
    # сотни мегабайт, которые приложение только распаковало бы и выбросило.
    rm -rf -- "$ROOTFS/var/cache/pacman/pkg"
    log "очищен кеш пакетов гостя ($ROOTFS/var/cache/pacman/pkg)"
}

build_archive() {
    local parent base
    parent="$(dirname -- "$ROOTFS")"
    base="$(basename -- "$ROOTFS")"
    # Фиксированное числовое владение: ни uid/gid хоста, ни root из Docker не должны попадать
    # в артефакт. Установщик приложения в любом случае распаковывает от своего пользователя,
    # но стабильный архив 0:0 делает листинги предсказуемыми.
    # Учтите: mtimes при каждой сборке различаются, поэтому архивы не воспроизводятся
    # байт в байт.
    log "создаётся $ARCHIVE (владелец 0:0, --numeric-owner, xz со всеми ядрами)"
    # Volatile dirs excluded: in-guest builds mount /proc (and arch-chroot
    # mounts proc/sys/run), and tar reading live mounts is slow/blocking.
    # The installed image also re-creates these at runtime/provision.
    tar -C "$parent" -I 'xz -T0' --owner=0 --group=0 --numeric-owner --ignore-failed-read \
        --exclude="$base/proc/*" --exclude="$base/sys/*" \
        --exclude="$base/run/*" --exclude="$base/tmp/*" \
        -cf "$ARCHIVE" "$base"
}

log_summary() {
    local rootfs_size
    rootfs_size="$(du -sh -- "$ROOTFS" | awk '{print $1}')"
    log "сборка завершена: edition=$EDITION rootfs=$ROOTFS (установленный размер $rootfs_size)"
    if [ "$NO_TAR" -eq 1 ]; then
        log "архив пропущен (--no-tar)"
    else
        log "архив: $ARCHIVE ($(du -h -- "$ARCHIVE" | awk '{print $1}'))"
    fi
    if [ "$WITH_KGAL_MESA" -eq 1 ]; then
        log "ЭКСПЕРИМЕНТАЛЬНО: собран Mesa KGAL (-Dfreedreno-kmds=msm,kgsl); pacman -Syu mesa в госте перезапишет его стоковым"
    fi
    if [ "$WITH_PATCHED_KWIN" -eq 1 ] && [ "$EDITION" = "kde" ]; then
        log "установлен патченый KWin (patches/kwin: nested scale/render node/scroll)"
    fi
    log "гость-пользователь 'archbox' готов; при первой загрузке нужна сеть для: pacman -Syu"
}

main() {
    parse_args "$@"
    assert_safe_rootfs_path
    guard_overwrite
    load_packages
    resolve_mode

    if [ "$MODE" = "docker" ]; then
        run_in_docker
        log_summary
        return 0
    fi

    build_on_host
    if [ "$NO_TAR" -ne 1 ]; then
        build_archive
    fi
    log_summary
}

main "$@"
