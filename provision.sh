#!/usr/bin/env bash
# provision.ru.sh -- настройка гостевого rootfs Arch Linux ARM.
# (Этот файл устанавливается под каноническим именем provision.sh; см. README.md в этой папке.)
#
# Выполняется ВНУТРИ гостя от root (через proot/chroot) при установке и
# идемпотентен: безопасно запускать повторно при каждой установке
# и после последующих обновлений.
#
# Что делает:
#   1. Инициализирует/заполняет связку ключей pacman (archlinuxarm).
#   2. Включает зеркала страны в /etc/pacman.d/mirrorlist, оставляя включённым geo-
#      редиректор и добавляя после него до 3 закомментированных серверов страны.
#   3. Отключает файловую песочницу Landlock в pacman (в ядрах телефонов нет
#      Landlock): drop-in в /etc/pacman.d/pacman.conf.d/ плюс тот же
#      ключ в главном pacman.conf [options] для старых версий pacman.
#   4. Маскирует хук pacman systemd-hwdb (-> /dev/null): сборка hwdb
#      бессмысленна и чревата ошибками без udev/хостового /dev в proot.
#   5. Создаёт пользователя "archbox" (заблокированный пароль) с правилом sudo без пароля.
#   6. Локаль C.UTF-8, /etc/hostname + /etc/hosts, заглушка resolv.conf.
#   7. /tmp (1777), домашние каталоги XDG и запасной вариант Wayland runtime-dir
#      (/run/user/<uid>, 0700). Лаунчер всё равно должен экспортировать настоящий
#      XDG_RUNTIME_DIR и WAYLAND_DISPLAY; см. README.md.
#   8. Каркас ArchBox (m3-rootfs-v2): статические stand-in заглушки
#      /usr/lib/archbox-standin/{proc,sys}/... для Tier-1 trap/pathshim,
#      симлинк /android/storage -> /storage/emulated/0, каталоги
#      /run/archbox/cgroup и /usr/local/lib. Все заглушки -- только fallback.
#
# Каждая строка журнала имеет префикс [provision].
set -euo pipefail

PROG_USER="${ARCHBOX_USER:-archbox}"
MIRRORLIST="/etc/pacman.d/mirrorlist"
PACMAN_CONF="/etc/pacman.conf"
PACMAN_CONF_D="/etc/pacman.d/pacman.conf.d"
# Проверенный поставляемый путь (systemd 263-1): /usr/share/libalpm/hooks/25-systemd-hwdb.hook
# (/etc/pacman.d/hooks — только каталог переопределения HookDir по умолчанию.)
PACMAN_HOOK="/usr/share/libalpm/hooks/25-systemd-hwdb.hook"
PROFILE_SNIPPET="/etc/profile.d/10-archbox-xdg.sh"
# Корень статических stand-in заглушек Tier-1 (см. provision_archbox_skeleton).
STANDIN_DIR="/usr/lib/archbox-standin"

log() { printf '[provision] %s\n' "$*"; }
warn() { printf '[provision] WARN: %s\n' "$*" >&2; }
die() { printf '[provision] ERROR: %s\n' "$*" >&2; exit 1; }

require_root() {
    [ "$(id -u)" -eq 0 ] || die "требуется запуск от root внутри гостевой системы (получен uid $(id -u))"
}

require_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "в гостевой системе не найдена обязательная команда: $1"
}

# write_file_if_changed <dest> <mode> -- читает содержимое файла из stdin.
write_file_if_changed() {
    local dest="$1" mode="$2"
    local tmp
    tmp="$(mktemp)"
    cat > "$tmp"
    if [ -f "$dest" ] && cmp -s "$tmp" "$dest"; then
        log "без изменений: $dest"
    else
        install -m "$mode" "$tmp" "$dest"
        log "записан: $dest (режим $mode)"
    fi
    rm -f "$tmp"
}

validate_user_name() {
    case "$PROG_USER" in
        '' | *[!a-z0-9_-]*)
            die "небезопасное значение ARCHBOX_USER='$PROG_USER' (используйте строчные буквы, цифры, '-' и '_')"
            ;;
    esac
}

provision_keyring() {
    log "инициализация связки ключей pacman (archlinuxarm); первый запуск может занять много времени"
    pacman-key --init archlinuxarm
    pacman-key --populate archlinuxarm
    log "связка ключей инициализирована и заполнена"
}

provision_mirrorlist() {
    local tmp
    if [ ! -f "$MIRRORLIST" ]; then
        log "список зеркал не найден; записывается запасной вариант (сначала geo-редиректор)"
        mkdir -p -- "$(dirname -- "$MIRRORLIST")"
        write_file_if_changed "$MIRRORLIST" 0644 <<'EOF'
# archbox fallback mirrorlist: written by provision.sh because the
# image shipped without /etc/pacman.d/mirrorlist. Edit freely.
Server = https://geo.mirror.archlinuxarm.org/$arch/$repo
Server = https://de.mirror.archlinuxarm.org/$arch/$repo
Server = https://us.mirror.archlinuxarm.org/$arch/$repo
Server = https://fr.mirror.archlinuxarm.org/$arch/$repo
EOF
        return 0
    fi

    # Однократная резервная копия, никогда не перезаписывается при повторных запусках.
    if [ ! -e "${MIRRORLIST}.bak" ]; then
        cp -a -- "$MIRRORLIST" "${MIRRORLIST}.bak"
        log "резервная копия списка зеркал: ${MIRRORLIST}.bak"
    fi

    # Сохраняем все существующие строки Server и раскомментируем до 3 закомментированных
    # строк Server страны (в поставляемом mirrorlist ALARM они идут сразу
    # после включённого geo-редиректора). Уже включённые строки засчитываются
    # в общий итог, поэтому повторные запуски ничего не меняют.
    tmp="$(mktemp)"
    awk '
        BEGIN { enabled = 0 }
        /^Server[[:space:]]*=/ { enabled++; print; next }
        /^#[[:space:]]*Server[[:space:]]*=/ && enabled < 4 {
            sub(/^#[[:space:]]*/, ""); print; enabled++; next
        }
        { print }
    ' "$MIRRORLIST" > "$tmp"
    if cmp -s "$tmp" "$MIRRORLIST"; then
        log "без изменений: $MIRRORLIST (geo- и страновые зеркала уже включены)"
    else
        install -m 0644 "$tmp" "$MIRRORLIST"
        log "включены geo-редиректор и запасные страновые зеркала в $MIRRORLIST"
    fi
    rm -f "$tmp"
    if ! grep -q '^Server[[:space:]]*=' "$MIRRORLIST"; then
        warn "в $MIRRORLIST нет включённой строки Server; раскомментируйте зеркало вручную"
    fi
}

provision_pacman_conf() {
    mkdir -p -- "$PACMAN_CONF_D"
    # Каноничный drop-in. В ядре телефона/Android нет Landlock (а proot не может
    # создавать пространства имён, нужные pacman), поэтому без этого
    # файловая песочница pacman отклоняла бы каждую транзакцию.
    write_file_if_changed "${PACMAN_CONF_D}/99-archbox-no-sandbox.conf" 0644 <<'EOF'
# archbox: phone kernels have no Landlock, so pacman's sandbox
# filesystem cannot work under proot. Disable it explicitly.
[options]
DisableSandbox = yes
DisableSandboxFilesystem = yes
DisableSandboxSyscalls = yes
EOF

    [ -f "$PACMAN_CONF" ] || die "$PACMAN_CONF не найден; дальнейшая работа прервана"
    grep -q '^\[options\]' "$PACMAN_CONF" || die "в $PACMAN_CONF нет секции [options]"

    # Гарантируем, что drop-in действительно читается, и дублируем тот же ключ в
    # главном файле, чтобы старые версии pacman без поддержки pacman.conf.d
    # всё равно его учитывали. Обе правки идемпотентны (сначала grep).
    if ! grep -qF 'Include = /etc/pacman.d/pacman.conf.d/*.conf' "$PACMAN_CONF"; then
        sed -i '/^\[options\][[:space:]]*$/a Include = /etc/pacman.d/pacman.conf.d/*.conf' "$PACMAN_CONF"
        log "в $PACMAN_CONF добавлена строка Include для pacman.conf.d"
    fi
    if ! grep -Eq '^[[:space:]]*DisableSandboxFilesystem[[:space:]]*=' "$PACMAN_CONF"; then
        sed -i '/^\[options\][[:space:]]*$/a DisableSandboxFilesystem = yes' "$PACMAN_CONF"
        log "в $PACMAN_CONF [options] добавлено DisableSandboxFilesystem = yes (на ядрах телефонов нет Landlock)"
    fi
    if ! grep -Eq '^[[:space:]]*DisableSandboxSyscalls[[:space:]]*=' "$PACMAN_CONF"; then
        sed -i '/^\[options\][[:space:]]*$/a DisableSandboxSyscalls = yes' "$PACMAN_CONF"
        log "в $PACMAN_CONF [options] добавлено DisableSandboxSyscalls = yes (парный ключ pacman 7.1)"
    fi
    # Plain DisableSandbox: recognized by pacman >= 7.0 (alias of the
    # pair on >= 7.1). ALARM's current pacman predates the fine-grained
    # keys (warns "not recognized"), so set it as well.
    if ! grep -Eq '^[[:space:]]*DisableSandbox[[:space:]]*=' "$PACMAN_CONF"; then
        sed -i '/^\[options\][[:space:]]*$/a DisableSandbox = yes' "$PACMAN_CONF"
        log "в $PACMAN_CONF [options] добавлено DisableSandbox = yes (универсальный ключ pacman >= 7.0)"
    fi
}

provision_hwdb_hook() {
    if [ -L "$PACMAN_HOOK" ] && [ "$(readlink "$PACMAN_HOOK")" = "/dev/null" ]; then
        log "без изменений: $PACMAN_HOOK уже замаскирован -> /dev/null"
        return 0
    fi
    if [ -e "$PACMAN_HOOK" ] || [ -L "$PACMAN_HOOK" ]; then
        if [ -d "$PACMAN_HOOK" ] && [ ! -L "$PACMAN_HOOK" ]; then
            warn "$PACMAN_HOOK является каталогом; оставляем как есть"
            return 0
        fi
        ln -sf /dev/null "$PACMAN_HOOK"
        log "замаскирован: $PACMAN_HOOK -> /dev/null (без udev в proot сборка hwdb не нужна)"
    else
        log "хука hwdb пока нет; он будет замаскирован при повторном запуске, если обновление systemd его восстановит"
    fi
}

provision_user() {
    local tmp cur_shell
    if id "$PROG_USER" >/dev/null 2>&1; then
        log "пользователь $PROG_USER уже существует"
    else
        # Пароль остаётся заблокированным ('!'): доступ — через лаунчер приложения,
        # работающий от имени этого пользователя, плюс правило sudo ниже. Настоящий
        # пароль позже задаётся командой: passwd $PROG_USER
        useradd --create-home --shell /bin/bash "$PROG_USER"
        log "создан пользователь $PROG_USER (заблокированный пароль, домашний каталог /home/$PROG_USER)"
    fi

    cur_shell="$(getent passwd "$PROG_USER" | cut -d: -f7)"
    if [ "$cur_shell" != "/bin/bash" ]; then
        usermod --shell /bin/bash "$PROG_USER"
        log "оболочка пользователя $PROG_USER установлена в /bin/bash (была: ${cur_shell:-неизвестна})"
    fi
    mkdir -p -- "/home/$PROG_USER"
    # Безвредно в proot, полезно, если когда-нибудь появятся настоящие устройства.
    usermod -aG audio,video,input "$PROG_USER" || warn "не удалось добавить $PROG_USER в группы audio/video/input (некритично)"

    # Sudo без пароля для этого одноцелевого гостевого пользователя. Перед установкой
    # проверяется visudo; устанавливается с режимом 0440 в sudoers.d.
    mkdir -p -- /etc/sudoers.d
    tmp="$(mktemp)"
    printf '%s ALL=(ALL) NOPASSWD: ALL\n' "$PROG_USER" > "$tmp"
    if command -v visudo >/dev/null 2>&1; then
        if ! visudo -cf "$tmp" >/dev/null; then
            rm -f "$tmp"
            die "сгенерированное правило sudoers для $PROG_USER не прошло проверку visudo"
        fi
    else
        warn "visudo не найден; правило sudoers устанавливается без проверки"
    fi
    install -m 0440 "$tmp" "/etc/sudoers.d/$PROG_USER"
    rm -f "$tmp"
    log "правило sudo без пароля: /etc/sudoers.d/$PROG_USER (режим 0440)"
}

provision_locale() {
    write_file_if_changed /etc/locale.conf 0644 <<'EOF'
LANG=C.UTF-8
EOF
    if [ -f /etc/locale.gen ]; then
        if grep -qE '^#?[[:space:]]*C\.UTF-8[[:space:]]+UTF-8' /etc/locale.gen; then
            sed -i -E 's/^#?[[:space:]]*(C\.UTF-8[[:space:]]+UTF-8)/\1/' /etc/locale.gen
            log "locale.gen: включена локаль C.UTF-8"
        else
            printf 'C.UTF-8 UTF-8\n' >> /etc/locale.gen
            log "locale.gen: добавлена строка C.UTF-8 UTF-8"
        fi
    else
        log "нет файла /etc/locale.gen; используется встроенная в glibc локаль C.UTF-8 и /etc/locale.conf"
    fi
    if command -v locale-gen >/dev/null 2>&1; then
        # Некритично: C.UTF-8 встроена в современные glibc, даже если
        # locale-gen не сможет собрать её внутри proot.
        locale-gen C.UTF-8 >/dev/null 2>&1 || warn "locale-gen C.UTF-8 завершился с ошибкой; /etc/locale.conf по-прежнему выбирает C.UTF-8"
    fi
}

provision_network_files() {
    write_file_if_changed /etc/hostname 0644 <<EOF
$PROG_USER
EOF

    touch /etc/hosts
    if grep -Eq "(^|[[:space:]])${PROG_USER}([[:space:]]|$)" /etc/hosts; then
        log "без изменений: в /etc/hosts уже есть сопоставление для $PROG_USER"
    elif grep -Eq '^127\.0\.0\.1[[:space:]]+localhost([[:space:]]|$)' /etc/hosts; then
        sed -i -E "s/^127\.0\.0\.1([[:space:]]+localhost.*)$/127.0.0.1\\1 ${PROG_USER}/" /etc/hosts
        log "в /etc/hosts $PROG_USER добавлен в строку 127.0.0.1 localhost"
    else
        printf '127.0.0.1 localhost %s\n' "$PROG_USER" >> /etc/hosts
        log "в /etc/hosts добавлена строка 127.0.0.1 localhost $PROG_USER"
    fi
    if ! grep -Eq '^127\.0\.0\.1[[:space:]]' /etc/hosts; then
        printf '127.0.0.1 localhost\n' >> /etc/hosts
    fi
    if ! grep -Eq '^::1[[:space:]]' /etc/hosts; then
        printf '::1 localhost ip6-localhost ip6-loopback\n' >> /etc/hosts
        log "в /etc/hosts добавлена строка ::1 localhost"
    fi

    # Только заглушка: во время работы лаунчер Android монтирует настоящий
    # resolv.conf хоста поверх этого файла (эта копия побеждает). Этот
    # вариант нужен, чтобы при первой загрузке и ручных запусках вообще работал DNS.
    if [ -s /etc/resolv.conf ]; then
        log "сохранён существующий /etc/resolv.conf (bind-mount лаунчера или скопированный файл)"
    else
        write_file_if_changed /etc/resolv.conf 0644 <<'EOF'
# archbox placeholder DNS. The launcher bind-mounts the host
# resolv.conf over this file at runtime; that version takes
# precedence. Edit only if you run the guest without the launcher.
nameserver 1.1.1.1
nameserver 8.8.8.8
EOF
    fi
}

provision_dirs() {
    local uid grp d
    uid="$(id -u "$PROG_USER")"
    grp="$(id -gn "$PROG_USER")"

    mkdir -p -- /tmp
    chmod 1777 /tmp || warn "не удалось выполнить chmod 1777 для /tmp (продолжаем)"
    log "проверен /tmp (режим 1777)"

    for d in Desktop Documents Downloads Music Pictures Videos; do
        install -d -o "$PROG_USER" -g "$grp" -m 0755 "/home/$PROG_USER/$d"
    done
    log "проверены домашние каталоги XDG в /home/$PROG_USER"

    # Запасной Wayland runtime dir внутри образа. Wayland требует, чтобы
    # XDG_RUNTIME_DIR был каталогом 0700, принадлежащим запущенному пользователю.
    # Лаунчер должен предоставлять вариант на хосте и экспортировать его; эта
    # копия внутри образа (/run/user/<uid>) — только запасной вариант. Учтите: /run
    # в proot-rootfs — обычный каталог (без очистки tmpfs/systemd-tmpfiles),
    # поэтому он сохраняется в образе.
    mkdir -p -- "/run/user/$uid"
    chown "$PROG_USER:$grp" "/run/user/$uid"
    chmod 0700 "/run/user/$uid"

    # Запасной вариант только для интерактивных/login-оболочек (SSH, foot из
    # login-оболочки). Процессам, порождённым приложением, XDG_RUNTIME_DIR
    # должен дать лаунчер через окружение; profile.d не подключается
    # оболочками без login.
    write_file_if_changed "$PROFILE_SNIPPET" 0644 <<'EOF'
# archbox fallback (written by provision.sh): only used when the
# launcher did not already export XDG_RUNTIME_DIR.
if [ -z "${XDG_RUNTIME_DIR:-}" ]; then
    _archbox_uid=$(id -u 2>/dev/null || printf '%s' 1000)
    if [ -d "/run/user/$_archbox_uid" ]; then
        XDG_RUNTIME_DIR="/run/user/$_archbox_uid"
        export XDG_RUNTIME_DIR
    fi
    unset _archbox_uid
fi
EOF

    log "запасной каталог Wayland runtime готов: /run/user/$uid (0700, владелец $PROG_USER)"
    log "ПРИМЕЧАНИЕ: лаунчер ОБЯЗАН экспортировать XDG_RUNTIME_DIR (0700, uid $uid) и WAYLAND_DISPLAY (сокет хоста/приложения) перед запуском dbus/labwc/weston/foot"
    log "ПРИМЕЧАНИЕ: без systemd-logind/seatd композитар работает вложенно/без дисплея через сокет хоста; эта проводка относится к этапу лаунчера и здесь не выполняется"
}

provision_archbox_skeleton() {
    # Каркас заглушек ArchBox (m3-rootfs-v2). Идемпотентно.
    #
    # $STANDIN_DIR -- статический fallback для Tier-1 identity-trap/pathshim
    # (modules/m2-trap-tier1): shim повторяет запрос ТОЛЬКО при ENOENT/EACCES
    # на абсолютном /proc/... или /sys/... пути гостя, подставив префикс
    # $STANDIN_DIR. Читаемые хостовые /proc и /sys всегда побеждают, поэтому
    # эти файлы -- запасной вариант на случай отсутствующего на хосте пути,
    # а НЕ живые данные ядра и не источник правды.
    local standin="$STANDIN_DIR"
    log "создаётся каркас archbox-standin в $standin (статические заглушки, не живые данные ядра)"
    mkdir -p -- "$standin/proc" "$standin/sys/kernel" "$standin/sys/devices/system/cpu"

    write_file_if_changed "$standin/proc/version" 0644 <<'EOF'
# archbox-standin: static placeholder, not live host kernel data (see README.archbox-standin)
Linux version 6.6.0-archbox-standin (ArchBox stand-in; not the host kernel version)
EOF
    write_file_if_changed "$standin/proc/stat" 0644 <<'EOF'
# archbox-standin: static placeholder, not live host kernel data (see README.archbox-standin)
cpu  0 0 0 0 0 0 0 0 0 0
btime 0
processes 0
procs_running 0
procs_blocked 0
EOF
    write_file_if_changed "$standin/proc/uptime" 0644 <<'EOF'
# archbox-standin: static placeholder, not live host kernel data (see README.archbox-standin)
0.00 0.00
EOF
    write_file_if_changed "$standin/proc/loadavg" 0644 <<'EOF'
# archbox-standin: static placeholder, not live host kernel data (see README.archbox-standin)
0.00 0.00 0.00 1/1 1
EOF
    write_file_if_changed "$standin/proc/swaps" 0644 <<'EOF'
# archbox-standin: static placeholder, not live host kernel data (see README.archbox-standin)
Filename                                Type            Size            Used            Priority
EOF
    # Однозначные однострочные файлы без комментария: комментарий стал бы
    # самим значением для парсера. Их содержимое совпадает с остальной
    # настройкой гостя (/etc/hostname пишет provision_network_files выше).
    write_file_if_changed "$standin/sys/kernel/hostname" 0644 <<EOF
$PROG_USER
EOF
    write_file_if_changed "$standin/sys/devices/system/cpu/online" 0644 <<'EOF'
0
EOF
    write_file_if_changed "$standin/README.archbox-standin" 0644 <<'EOF'
# ArchBox stand-in skeleton (written by provision.sh; regenerated on re-run)
#
# Static placeholder files under usr/lib/archbox-standin/, mirroring guest
# /proc and /sys paths. The Tier-1 loader trap/pathshim retries a guest
# /proc/... or /sys/... lookup here ONLY after a host ENOENT/EACCES, so a
# readable host entry always shadows these files. Contents are NOT live
# kernel data: formats are minimal (zeroed counters, "0.00" load/uptime,
# no swap areas, hostname = the guest user name, cpu/online = "0").
# The leading "# archbox-standin:" comment line marks each proc/* file;
# sys/kernel/hostname and sys/devices/system/cpu/online stay bare because
# a comment there would become the value itself. Safe to delete this tree;
# re-running provision.sh recreates it.
EOF
    log "каркас archbox-standin готов: $standin/{proc/{version,stat,uptime,loadavg,swaps},sys/kernel/hostname,sys/devices/system/cpu/online}"

    # /android/storage -> /storage/emulated/0 (absolute target stored
    # verbatim). At runtime the loader trap translates the /android/storage
    # prefix; a plain guest-side resolution of this link depends on the
    # launcher mounting Android storage at /storage/emulated/0 in the guest
    # view. The link in the image is the documented fallback, not the
    # mechanism -- do not rely on it without the launcher/trap.
    mkdir -p -- /android
    if [ -L /android/storage ]; then
        if [ "$(readlink /android/storage)" = "/storage/emulated/0" ]; then
            log "без изменений: /android/storage -> /storage/emulated/0"
        else
            ln -sfn -- /storage/emulated/0 /android/storage
            log "обновлён: /android/storage -> /storage/emulated/0"
        fi
    elif [ -e /android/storage ]; then
        warn "/android/storage существует и не является симлинком; оставляем как есть"
    else
        ln -s -- /storage/emulated/0 /android/storage
        log "создан: /android/storage -> /storage/emulated/0 (fallback; основной путь -- трансляция префикса в trap)"
    fi

    # Скелет каталогов для лаунчера/shim. /run в образе -- обычный каталог
    # (см. provision_dirs), поэтому этот каркас сохраняется в tarball и
    # является только fallback-вариантом, а не runtime tmpfs.
    mkdir -p -- /run/archbox/cgroup
    log "создан каркас /run/archbox/cgroup"
    mkdir -p -- /usr/local/lib
    log "проверен /usr/local/lib (каталог для shim-библиотек)"
}

provision_desktop() {
    # Каркас рабочего стола (Wayland/KDE): /dev/shm для POSIX shm (wlroots
    # keymaps, wayland-клиенты: shm_open -> /dev/shm/...), каталоги X11/ICE
    # для Xwayland, симлинки DRM/KGSL-устройств телефона (абсолютные цели
    # разрешаются ядром хоста при открытии из гостя; в образе это просто
    # симлинки), генерация кешей шрифтов и иконок (первый запуск оболочки
    # иначе тормозит на их построении).
    mkdir -p -- /dev/shm /dev/dri /tmp/.X11-unix /tmp/.ICE-unix
    chmod 1777 /dev/shm /tmp/.X11-unix /tmp/.ICE-unix 2>/dev/null \
        || warn "chmod 1777 для /dev/shm, /tmp/.X11-unix, /tmp/.ICE-unix не удался (продолжаем)"
    log "созданы /dev/shm, /tmp/.X11-unix, /tmp/.ICE-unix (1777)"

    # /dev в образе -- обычный каталог без devtmpfs; симлинки на хостовые
    # устройства нужны вложенному KWin (render node для GBM) и mesa
    # freedreno Vulkan (KGSL). Существующие не-симлинки не трогаем.
    local node
    for node in renderD128 card0; do
        if [ ! -e "/dev/dri/$node" ] && [ ! -L "/dev/dri/$node" ]; then
            ln -s -- "/dev/dri/$node" "/dev/dri/$node" \
                && log "создан симлинк /dev/dri/$node -> /dev/dri/$node (хостовое устройство)" \
                || warn "не удалось создать симлинк /dev/dri/$node"
        fi
    done
    if [ ! -e /dev/kgsl-3d0 ] && [ ! -L /dev/kgsl-3d0 ]; then
        ln -s -- /dev/kgsl-3d0 /dev/kgsl-3d0 \
            && log "создан симлинк /dev/kgsl-3d0 -> /dev/kgsl-3d0 (хостовое устройство KGSL)" \
            || warn "не удалось создать симлинк /dev/kgsl-3d0"
    fi

    if command -v fc-cache >/dev/null 2>&1; then
        fc-cache -f >/dev/null 2>&1 \
            && log "кеш шрифтов fontconfig построен" \
            || warn "fc-cache завершился с ошибкой (некритично: построится при первом запуске)"
    fi
    if command -v gtk-update-icon-cache >/dev/null 2>&1; then
        local icon_dir
        for icon_dir in /usr/share/icons/hicolor /usr/share/icons/breeze /usr/share/icons/breeze-dark; do
            [ -d "$icon_dir" ] || continue
            gtk-update-icon-cache -f -t "$icon_dir" >/dev/null 2>&1 \
                || warn "gtk-update-icon-cache для $icon_dir завершился с ошибкой (некритично)"
        done
        log "кеши иконок обновлены, где присутствовали"
    fi
}

main() {
    validate_user_name
    require_root
    require_cmd pacman
    require_cmd pacman-key
    require_cmd useradd
    require_cmd install
    # visudo здесь необязателен: provision_user предупреждает и продолжает без него.

    log "запуск (пользователь=$PROG_USER, архитектура гостя=$(uname -m))"
    provision_keyring
    provision_mirrorlist
    provision_pacman_conf
    provision_hwdb_hook
    provision_user
    provision_locale
    provision_network_files
    provision_dirs
    provision_archbox_skeleton
    provision_desktop
    log "готово. Следующий шаг внутри гостя (нужна сеть): pacman -Syu"
    log "запустите этот скрипт повторно после обновлений systemd, восстанавливающих 25-systemd-hwdb.hook"
}

main "$@"
