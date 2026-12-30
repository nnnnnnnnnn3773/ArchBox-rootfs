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
# Защитные ограничения:
#   * Отказ запускаться не от root без Docker.
#   * Отказ перезаписывать непустой каталог rootfs или существующий
#     tarball без явного --force.
#   * Отказ от небезопасных путей --out (/, системные каталоги, каталог скрипта, $HOME).
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
PACKAGES_FILE="$SCRIPT_DIR/packages.txt"
PROVISION_FILE="$SCRIPT_DIR/provision.sh"
DOCKER_IMAGE="${ARCHBOX_DOCKER_IMAGE:-archlinuxarm/aarch64:latest}"
DOCKER_PLATFORM="${ARCHBOX_DOCKER_PLATFORM:-linux/arm64}"

EDITION="lite"
FORCE=0
NO_TAR=0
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
                       [--docker] [--mirror URL]

Собирает rootfs Arch Linux ARM aarch64 из packages.txt с помощью pacstrap,
настраивает его через provision.sh и архивирует в <rootfs>.tar.xz
(фиксированный владелец 0:0).

Редакции (см. packages.txt):
  --lite   [base] + [wayland-desktop]                  (по умолчанию)
  --full   [base] + [wayland-desktop] + [x11-compat] + [full]

Параметры:
  --edition lite|full   То же, что --lite/--full.
  --out DIR             Каталог rootfs, создаваемый внутри.
                        По умолчанию: <script-dir>/out/rootfs
                        Архив: <DIR>.tar.xz рядом с ним.
  --force               Разрешить замену непустого каталога rootfs и/или
                        существующего tarball. Без него скрипт
                        отказывается перезаписывать и то, и другое.
  --no-tar              Оставить только каталог rootfs, без tar.xz.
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
            --full) EDITION="full" ;;
            --edition)
                shift
                [ "$#" -ge 1 ] || die "--edition требует значение (lite или full)"
                case "$1" in
                    lite | full) EDITION="$1" ;;
                    *) die "--edition должно быть lite или full (получено: $1)" ;;
                esac
                ;;
            --edition=*)
                case "${1#--edition=}" in
                    lite | full) EDITION="${1#--edition=}" ;;
                    *) die "--edition должно быть lite или full (получено: ${1#--edition=})" ;;
                esac
                ;;
            --force) FORCE=1 ;;
            --no-tar) NO_TAR=1 ;;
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
    for required in base pacman mesa wayland xwayland foot labwc; do
        if ! printf '%s\n' "${PACKAGES[@]}" | grep -qx -- "$required"; then
            die "в редакции '$EDITION' отсутствует обязательный пакет '$required' в $PACKAGES_FILE"
        fi
    done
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

build_on_host() {
    require_host_tools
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
    tar -C "$parent" -I 'xz -T0' --owner=0 --group=0 --numeric-owner -cf "$ARCHIVE" "$base"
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
