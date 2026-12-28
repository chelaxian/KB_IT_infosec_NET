#!/usr/bin/env bash
# Серверная часть установщика МК «Континент» 4.2.1 на Astra Linux SE 1.7.3.
# Запускается install.py от root:  server.sh probe|check|install <пользователь>
# Каждый шаг сначала проверяет, не сделан ли он уже, поэтому повторный запуск безопасен.
# Код выхода 10 — нужна перезагрузка и повторный запуск.
set -Eeuo pipefail
export LANG=C.UTF-8 LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
umask 022

WINE_VER=8.0.1
WINE=/opt/wine-$WINE_VER
STATE=/var/lib/k421
CSP_LOG=/var/log/csp.log
REPO=https://dl.astralinux.ru/astra/frozen/1.7_x86-64/1.7.3
DEBIAN=http://archive.debian.org/debian/pool/main
# переопределения DLL — список из WineDllOverrides.bat установщика вендора
OVERRIDES="concrt140 msvcp140 msvcp140_1 msvcp140_2 msvcp140_atomic_wait msvcp140_codecvt_ids
    vcamp140 vccorlib140 vcomp140 vcruntime140 vcruntime140_1"
PKGS_RUN="wget xvfb xauth unixodbc unixodbc-dev odbcinst cabextract p7zip-full imagemagick"
PKGS_BUILD="gcc g++ make flex bison mingw-w64 libfreetype6-dev libx11-dev libxrandr-dev libxi-dev
    libxcursor-dev libxrender-dev libxfixes-dev libxcomposite-dev libxxf86vm-dev libgnutls28-dev
    libasound2-dev libpulse-dev libudev-dev libcups2-dev libsdl2-dev libkrb5-dev libfontconfig1-dev
    libosmesa6-dev libvulkan-dev libxml2-dev libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev
    libvkd3d-dev libusb-1.0-0-dev"

log()  { printf '%s  %s\n' "$(date +%T)" "$*"; }
step() { printf '\n== %s\n' "$*"; }
die()  { log "ОШИБКА: $*"; exit 1; }

init() {
    U=$1
    P=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)    # каталог с дистрибутивами
    H=$(getent passwd "$U" | cut -d: -f6) || die "нет пользователя $U"
    WPFX=$H/.wine
    MKDIR="$WPFX/drive_c/Program Files/Security Code/Continent"
    SYS32=$WPFX/drive_c/windows/system32
    WITH_RDP=1 RDP_UNLOCK=0 CUS='' FORCE=0 NEED_REBOOT=0 BAD=0
    [ ! -f "$P/settings.env" ] || . "$P/settings.env"
}

as_user() {
    runuser -u "$U" -- env HOME="$H" USER="$U" LOGNAME="$U" LANG=ru_RU.UTF-8 LC_ALL=ru_RU.UTF-8 \
        WINEPREFIX="$WPFX" WINEDEBUG=-all "$@"
}
in_x()      { as_user xvfb-run -a "$@"; }
wine_wait() { as_user timeout 300 "$WINE/bin/wineserver" -w || true; }

installed() { [ "$(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null)" = installed ]; }
csp_ready() { installed csp && installed se-wrapper && installed csum2020; }
wine_ready() {
    [ -x "$WINE/bin/wine" ] && [ "$("$WINE/bin/wine" --version 2>/dev/null)" = "wine-$WINE_VER" ] &&
        [ -d "$WINE/lib/wine/i386-windows" ]
}

fetch() {  # url sha256 файл
    if [ -f "$3" ] && [[ $(sha256sum "$3") == "$2 "* ]]; then return 0; fi
    wget -q -O "$3" "$1" || die "не скачался $1"
    [[ $(sha256sum "$3") == "$2 "* ]] || die "контрольная сумма не совпала: $1"
}

# изменения системных файлов после установки CSP устаревают его эталон целостности
mark_changed() { if csp_ready; then touch "$STATE/changed"; fi; }

apt_run() {
    local sim
    sim=$(apt-get install -s "$@" 2>&1) || { echo "$sim" | tail -8; die "apt не может установить: $*"; }
    if grep -q '^Remv ' <<<"$sim"; then
        grep '^Remv ' <<<"$sim"
        die "apt собирается удалить пакеты — разберитесь вручную"
    fi
    grep -q '^Inst ' <<<"$sim" || return 0
    mark_changed
    log "apt: устанавливаю пакетов: $(grep -c '^Inst ' <<<"$sim")"
    apt-get install -y "$@" >>"$STATE/apt.log" 2>&1 || { tail -15 "$STATE/apt.log"; die "apt-get завершился с ошибкой"; }
}
apt_need() {  # только отсутствующие пакеты: уже стоящие не обновляются
    local p miss=()
    for p in "$@"; do installed "$p" || miss+=("$p"); done
    [ ${#miss[@]} -eq 0 ] || apt_run "${miss[@]}"
}

csp_verdict() {  # ok | broken | unknown (проверка ещё идёт или записей нет)
    local last
    last=$(grep -aE 'Началась проверка целостности|Началось вычисление целостности|Нарушена целостность системных файлов|Проверка целостности успешно выполнена|Целостность системных файлов успешно вычислена' "$CSP_LOG" 2>/dev/null | tail -1) || true
    case $last in
        *Нарушена*) echo broken ;;
        *успешно*) echo ok ;;
        *) echo unknown ;;
    esac
}

csp_wait() {  # дождаться конца идущей проверки, не дольше 3 минут
    local _
    for _ in $(seq 36); do
        [ "$(csp_verdict)" = unknown ] || return 0
        sleep 5
    done
}

sobol_board() { [ -n "$(lspci -n -d 10ee:2014 2>/dev/null)" ]; }
sobol_deb()   { local f; for f in "$P"/sobol_*.deb; do if [ -f "$f" ]; then echo "$f"; return; fi; done; }

# ---------------------------------------------------------------- ядро и GRUB
grub_entry() {
    local e
    e=$(grep -o "gnulinux-$1-advanced-[0-9a-f-]*" /boot/grub/grub.cfg | head -1) || true
    echo "$e"
}

install_bootguard() {  # если новое ядро не подтверждено за 30 минут — вернуться на прежнее
    cat >"$STATE/bootguard.sh" <<EOF
#!/bin/sh
sleep 1800
[ "\$(uname -r)" = "$1" ] && [ -f $STATE/pending-kernel ] || exit 0
systemctl disable k421-bootguard
systemctl reboot
EOF
    cat >/etc/systemd/system/k421-bootguard.service <<EOF
[Unit]
Description=k421: rollback to the previous kernel unless confirmed

[Service]
ExecStart=/bin/sh $STATE/bootguard.sh

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable k421-bootguard >/dev/null 2>&1
}

grub_set() {  # переменная значение — заменяет строку в /etc/default/grub или добавляет её
    local f=${GRUB_FILE:-/etc/default/grub}
    if grep -q "^$1=" "$f"; then sed -i "s|^$1=.*|$1=$2|" "$f"; else printf '\n%s=%s\n' "$1" "$2" >>"$f"; fi
}
grub_panic() {  # перезагрузка после паники ядра, чтобы сработал разовый выбор ядра
    local f=${GRUB_FILE:-/etc/default/grub}
    if grep -q '^GRUB_CMDLINE_LINUX=.*panic=' "$f"; then return 0; fi
    if grep -q '^GRUB_CMDLINE_LINUX="' "$f"; then
        sed -i -E 's/^GRUB_CMDLINE_LINUX="(.*)"/GRUB_CMDLINE_LINUX="\1 panic=30"/; s/^GRUB_CMDLINE_LINUX=" /GRUB_CMDLINE_LINUX="/' "$f"
    else
        grub_set GRUB_CMDLINE_LINUX '"panic=30"'
    fi
}

switch_kernel() {
    local t=$1 new old
    step "Ядро $t для драйвера «Соболя» (сейчас $(uname -r))"
    apt_need "linux-image-$t" "linux-astra-modules-$t"
    [ -f "/boot/vmlinuz-$t" ] || die "нет /boot/vmlinuz-$t (файл переименован или пакет повреждён)"
    [ -f /etc/default/grub.bak-k421 ] || cp -p /etc/default/grub /etc/default/grub.bak-k421
    grub_set GRUB_DEFAULT saved
    grub_set GRUB_DISABLE_SUBMENU y    # иначе пункт из подменю не выбрать по одному ID
    grub_panic
    mark_changed
    update-grub >/dev/null 2>&1 || die "update-grub завершился с ошибкой"
    new=$(grub_entry "$t")
    old=$(grub_entry "$(uname -r)")
    [ -n "$new" ] && [ -n "$old" ] || die "в grub.cfg не нашлись пункты для $t и $(uname -r)"
    grub-set-default "$old"
    grub-reboot "$new"        # разовая загрузка: при сбое следующая перезагрузка вернёт прежнее ядро
    echo "$t" >"$STATE/pending-kernel"
    install_bootguard "$t"
    log "нужна перезагрузка в новое ядро"
    exit 10
}

confirm_kernel() {
    [ -f "$STATE/pending-kernel" ] || return 0
    local t new
    t=$(cat "$STATE/pending-kernel")
    systemctl disable --now k421-bootguard >/dev/null 2>&1 || true
    if [ "$(uname -r)" != "$t" ]; then
        rm -f "$STATE/pending-kernel"
        cp -p /etc/default/grub.bak-k421 /etc/default/grub
        update-grub >/dev/null 2>&1
        die "ядро $t не загрузилось или не подтверждено за 30 минут (работает $(uname -r)); GRUB возвращён"
    fi
    new=$(grub_entry "$t")
    [ -n "$new" ] || die "в grub.cfg нет пункта для $t"
    cp -p /etc/default/grub.bak-k421 /etc/default/grub
    grub_set GRUB_DISABLE_SUBMENU y
    grub_set GRUB_DEFAULT "$new"
    mark_changed
    update-grub >/dev/null 2>&1 || die "update-grub завершился с ошибкой"
    rm -f "$STATE/pending-kernel"
    log "ядро $t закреплено в GRUB"
}

# ---------------------------------------------------------------- шаги
preflight() {
    step "Проверка сервера"
    grep -q '^1\.7\.3' /etc/astra_version 2>/dev/null || [ "$FORCE" = 1 ] || die "это не Astra Linux 1.7.3 (--force, если уверены)"
    [ "$(uname -m)" = x86_64 ] || die "нужна архитектура x86_64"
    [ "$U" != root ] || die "нужен обычный пользователь с sudo, не root"
    ! grep -qs '^DIGSIG_ELF_MODE=1' /etc/digsig/digsig_initramfs.conf ||
        die "включена замкнутая программная среда: самособранный Wine не запустится"
    if ! wine_ready; then
        [ "$(df --output=avail -BG "$H" | tail -1 | tr -dc 0-9)" -ge 10 ] || die "для сборки Wine нужно не меньше 10 ГБ в $H"
    fi
    if csp_ready && [ ! -f "$STATE/changed" ] && [ "$(csp_verdict)" = broken ]; then
        die "целостность CSP нарушена ещё до запуска скрипта — выясните причину (README, раздел 13)"
    fi
    log "Astra $(cat /etc/astra_version), ядро $(uname -r), пользователь $U"
}

repos_step() {
    step "Репозитории Astra 1.7.3"
    local f r list=/etc/apt/sources.list.d/astra-1.7.3-frozen.list
    local newer='^[[:space:]]*deb(-src)?[[:space:]].*(cdrom:|dl\.astralinux\.ru/astra/(stable|testing|unstable)/)'
    mkdir -p "$STATE/sources"
    for f in /etc/apt/sources.list /etc/apt/sources.list.d/*.list; do
        [ -f "$f" ] || continue
        if grep -qE "$newer" "$f"; then
            cp -n "$f" "$STATE/sources/" || true
            sed -i -E "s@$newer@# k421: &@" "$f"
            log "отключены источники stable/cdrom в $f (копия в $STATE/sources)"
        fi
    done
    for r in base update main extended; do
        { cat /etc/apt/sources.list /etc/apt/sources.list.d/*.list 2>/dev/null || true; } |
            grep -v '^[[:space:]]*#' | grep -F "$REPO/repository-$r/" >/dev/null ||
            echo "deb $REPO/repository-$r/ 1.7_x86-64 main contrib non-free" >>"$list"
    done
    apt-get update >>"$STATE/apt.log" 2>&1 || { tail -10 "$STATE/apt.log"; die "apt-get update не прошёл"; }
    log "готово"
}

sobol_step() {
    step "ПАК «Соболь»"
    if [ -e /dev/sobol ]; then log "драйвер уже работает"; return 0; fi
    local deb kernels target
    deb=$(sobol_deb)
    if [ -z "$deb" ]; then
        ! sobol_board || die "плата «Соболь» есть, а пакета драйвера нет — передайте --sobol"
        log "ВНИМАНИЕ: плата «Соболь» не найдена; без неё в проверенной конфигурации вход в ЦУС не работает"
        return 0
    fi
    kernels=$(dpkg-deb -c "$deb" | sed -n 's|.*lib/modules/\([^/]*\)/.*sobol\.ko.*|\1|p')
    [ -n "$kernels" ] || die "в $(basename "$deb") нет модуля ядра"
    if ! grep -qxF "$(uname -r)" <<<"$kernels"; then
        target=$(grep -- '-generic$' <<<"$kernels" | sort -V | tail -1) || die "в пакете нет модуля под generic-ядро"
        switch_kernel "$target"
    fi
    apt_run "$deb"
    [ -e /dev/sobol ] || /etc/init.d/sobol start || true
    [ -e /dev/sobol ] || die "после установки драйвера нет /dev/sobol — смотрите dmesg"
    log "/dev/sobol на месте"
}

wine_msi() {  # тип версия файл sha256
    mkdir -p "$WINE/share/wine/$1"
    fetch "https://dl.winehq.org/wine/wine-$1/$2/$3" "$4" "$WINE/share/wine/$1/$3"
}

wine_step() {
    step "Wine $WINE_VER"
    if wine_ready; then
        log "уже собран"
    else
        apt_need $PKGS_BUILD
        local b=$P/build
        fetch "https://dl.winehq.org/wine/source/8.0/wine-$WINE_VER.tar.xz" \
            22035f3836b4f9c3b1940ad90f9b9e3c1be09234236d2a80d893180535c75b7d "$P/wine-$WINE_VER.tar.xz"
        as_user mkdir -p "$b/obj"
        [ -d "$b/wine-$WINE_VER" ] || as_user tar -C "$b" -xf "$P/wine-$WINE_VER.tar.xz"
        log "configure"
        (cd "$b/obj" && as_user "../wine-$WINE_VER/configure" --prefix="$WINE" --enable-archs=i386,x86_64) \
            >"$b/configure.log" 2>&1 || { tail -20 "$b/configure.log"; die "configure не прошёл"; }
        log "сборка на $(nproc) потоках — самый долгий шаг, долго без новых строк это нормально"
        as_user make -C "$b/obj" -j"$(nproc)" >"$b/make.log" 2>&1 || { tail -20 "$b/make.log"; die "сборка Wine не прошла"; }
        make -C "$b/obj" install >"$b/install.log" 2>&1 || { tail -20 "$b/install.log"; die "make install не прошёл"; }
        wine_ready || die "собранный Wine не отвечает"
        rm -rf "$b/obj"
        log "собран"
    fi
    local x
    for x in wine wineboot winecfg wineserver; do ln -sfn "$WINE/bin/$x" "/usr/local/bin/$x"; done
    ln -sfn "$WINE/bin/wine" /usr/local/bin/wine64
    wine_msi gecko 2.47.3 wine-gecko-2.47.3-x86.msi e5b9b06d3ce355646a8d2e72e044e37e1e0c8d18464eb1985adcd187a7f48e01
    wine_msi gecko 2.47.3 wine-gecko-2.47.3-x86_64.msi a53ee954392b6d1fe3d68545f6e4e2a97afbc8dc8b03a8b443349545ce139675
    wine_msi mono 7.4.0 wine-mono-7.4.0-x86.msi 6413ff328ebbf7ec7689c648feb3546d8102ded865079d1fbf0331b14b3ab0ec
}

rdp_step() {
    [ "$WITH_RDP" = 1 ] || return 0
    step "RDP (xrdp)"
    if ! installed xrdp; then
        apt_need xrdp xorgxrdp
        adduser xrdp ssl-cert >/dev/null    # ключ TLS
        systemctl restart xrdp
    else
        apt_need xorgxrdp
        log "xrdp уже стоит — не перезапускаю, чтобы не оборвать сеансы"
    fi
    systemctl enable xrdp >/dev/null 2>&1 || true
    if [ "$RDP_UNLOCK" = 1 ] && ! grep -qs 'loginctl unlock-session' /etc/xrdp/reconnectwm.sh; then
        cp -n /etc/xrdp/reconnectwm.sh "$STATE/reconnectwm.sh.orig" || true
        cat >>/etc/xrdp/reconnectwm.sh <<'EOF'

# k421: xrdp has already authenticated the user, so unlock FLY on this RDP session only
for s in $(loginctl show-user "$(id -u)" -p Sessions --value); do
    if [ "$(loginctl show-session "$s" -p Display --value)" = "${DISPLAY%.*}" ]; then
        loginctl unlock-session "$s"
    fi
done
xset s reset
EOF
        log "включено снятие блокировки экрана при переподключении"
    fi
}

csp_step() {
    step "CSP, SE-Wrapper, csum2020"
    if csp_ready; then
        log "уже установлены"
    else
        ls "$P"/debs/*.deb >/dev/null 2>&1 || die "нет пакетов вендора в $P/debs"
        fetch "$DEBIAN/libl/liblnk/liblnk1_20181227-1_amd64.deb" \
            8ad16ad13562ef608a3eea16aff2b44b0d0a5163e1f08d4a469c1251813b8925 "$P/debs/liblnk1_20181227-1_amd64.deb"
        fetch "$DEBIAN/libl/liblnk/liblnk-utils_20181227-1_amd64.deb" \
            c8bf4821362181c0fb59127cddc38adf57e5938b6ddfb05a0a3a4443020af2d7 "$P/debs/liblnk-utils_20181227-1_amd64.deb"
        apt_run "$P"/debs/*.deb       # одной транзакцией, иначе apt потом удалит se-wrapper
        csp_ready || die "пакеты вендора не установились"
        NEED_REBOOT=1
    fi
    if [ -e /dev/sobol ] && [ ! -f /etc/systemd/system/csp.service.d/sobol.conf ]; then
        mkdir -p /etc/systemd/system/csp.service.d
        printf '[Unit]\nAfter=sobol.service\nWants=sobol.service\n' >/etc/systemd/system/csp.service.d/sobol.conf
        systemctl daemon-reload
    fi
}

vcrt_install() {  # DLL из VC_redist.x64.exe, взятого из ISO
    [ -f "$P/VC_redist.x64.exe" ] || die "нет $P/VC_redist.x64.exe"
    local d=$P/vcrt f n
    rm -rf "$d"
    as_user mkdir -p "$d/outer" "$d/dll"
    as_user cabextract -q -d "$d/outer" "$P/VC_redist.x64.exe" >/dev/null 2>&1 || true
    for f in "$d"/outer/*; do
        if [ "$(head -c4 "$f" | tr -d '\0')" = MSCF ]; then as_user cabextract -q -d "$d/dll" "$f" >/dev/null 2>&1 || true; fi
    done
    for f in "$d"/dll/*.dll_amd64; do
        [ -f "$f" ] || die "в VC_redist не нашлось 64-разрядных DLL"
        n=${f##*/}
        as_user cp -f "$f" "$SYS32/${n%_amd64}"
    done
    [ -f "$SYS32/mfc140u.dll" ] && [ -f "$SYS32/msvcp140.dll" ] || die "в VC_redist нет mfc140u.dll или msvcp140.dll"
}

overrides_ok() {
    local d
    for d in concrt140 msvcp140 msvcp140_1 msvcp140_2 msvcp140_atomic_wait msvcp140_codecvt_ids vcruntime140 vcruntime140_1; do
        grep -qsF "\"$d\"=\"native,builtin\"" "$WPFX/user.reg" || return 1
    done
}

overrides_set() {
    local d
    for d in $OVERRIDES; do
        in_x "$WINE/bin/wine" reg add 'HKCU\Software\Wine\DllOverrides' /v "$d" /d native,builtin /f >/dev/null 2>&1 ||
            die "не задано переопределение $d"
    done
    wine_wait
}

prefix_step() {
    step "Префикс Wine, Gecko, библиотеки Visual C++"
    local a
    if [ ! -f "$WPFX/system.reg" ]; then
        in_x "$WINE/bin/wineboot" -i >>"$STATE/wine.log" 2>&1 || die "wineboot не прошёл, см. $STATE/wine.log"
        wine_wait
    fi
    if [ ! -d "$SYS32/gecko/2.47.3/wine_gecko" ]; then
        for a in x86 x86_64; do
            in_x "$WINE/bin/wine" msiexec /i "$WINE/share/wine/gecko/wine-gecko-2.47.3-$a.msi" /qn >>"$STATE/wine.log" 2>&1 ||
                die "не установился Gecko $a, см. $STATE/wine.log"
        done
        wine_wait
    fi
    [ -f "$SYS32/mfc140u.dll" ] || vcrt_install
    overrides_ok || overrides_set
    log "готово"
}

mk_step() {
    step "Менеджер конфигурации"
    if [ -f "$MKDIR/CCM/CCM.exe" ]; then log "файлы уже на месте"; return 0; fi
    [ -f "$P/ms/CCM.msi" ] && [ -f "$P/ms/Data1.cab" ] || die "нет CCM.msi и Data1.cab в $P/ms"
    local m=$P/msit f name sum dir
    as_user mkdir -p "$m/deb"
    while read -r dir name sum; do
        fetch "$DEBIAN/$dir/$name" "$sum" "$m/deb/$name"
    done <<'EOF'
m/msitools msitools_0.101+repack-1_amd64.deb d6f2be83710ab1a64a799b6b41d093f592e0ae45d8e29ab0bfc231d01265b4d6
m/msitools libmsi0_0.101+repack-1_amd64.deb f79a27acb18bea16d2cde51a2952d897320988adab97b71d06d0978327dc41f9
g/gcab libgcab-1.0-0_1.2-3~deb10u1_amd64.deb bddcc666d01b4e1b0eaa9001c89ec5859dd4d2772c1a227e15bdb2cdf9bec4a7
libg/libgsf libgsf-1-114_1.14.45-1_amd64.deb 143fb76e54cdb835ce4c4e151d065ff78c3de1ce0a1cc712a79a54b07e524f76
EOF
    for f in "$m"/deb/*.deb; do dpkg-deb -x "$f" "$m/root"; done    # в систему не устанавливаются
    rm -rf "$m/out"
    as_user mkdir -p "$m/out" "$MKDIR"
    (cd "$P/ms" && as_user env LD_LIBRARY_PATH="$m/root/usr/lib/x86_64-linux-gnu" \
        "$m/root/usr/bin/msiextract" -C "$m/out" CCM.msi >/dev/null) || die "msiextract не распаковал CCM.msi"
    as_user cp -r "$m/out/Program Files/Security Code/Continent/." "$MKDIR/"
    [ -f "$MKDIR/CCM/CCM.exe" ] || die "после распаковки нет CCM.exe"
    log "файлов установлено: $(find "$MKDIR" -type f | wc -l)"
}

desktop_step() {
    step "Ярлыки"
    local desk=$H/Desktop icons=$H/.local/share/icons
    as_user mkdir -p "$desk" "$icons"
    if [ ! -f "$icons/continent-ccm.png" ]; then
        as_user 7z x -y -o"$P/icon" "$MKDIR/CCM/CCM.exe" >/dev/null 2>&1 || true
        if [ -f "$P/icon/.rsrc/0/ICON/1.ico" ]; then
            as_user convert "$P/icon/.rsrc/0/ICON/1.ico" "$icons/continent-ccm.png" || log "значок не преобразовался"
        else
            log "значок из CCM.exe не извлёкся"
        fi
    fi
    if [ ! -f "$desk/ccm.desktop" ]; then
        as_user tee "$desk/ccm.desktop" >/dev/null <<EOF
[Desktop Entry]
Type=Application
Name=Континент — Менеджер конфигурации
Exec=env WINEPREFIX=$WPFX /usr/local/bin/wine "$MKDIR/CCM/CCM.exe"
Icon=$icons/continent-ccm.png
Terminal=false
Categories=Utility;
EOF
        as_user chmod 755 "$desk/ccm.desktop"
    fi
    if [ -n "$CUS" ] && [ ! -f "$desk/continent-web.desktop" ]; then
        as_user tee "$desk/continent-web.desktop" >/dev/null <<EOF
[Desktop Entry]
Type=Application
Name=Континент — Мониторинг
Exec=firefox https://$CUS/login-page
Icon=firefox
Categories=Network;
EOF
        as_user chmod 755 "$desk/continent-web.desktop"
    fi
    log "готово"
}

integrity_step() {
    step "Контроль целостности CSP"
    if [ -f "$STATE/changed" ] && csp_ready; then
        systemctl restart csp
        sleep 25
        csp_wait
        if [ "$(csp_verdict)" = broken ]; then
            log "эталон устарел из-за изменений, сделанных этим скриптом, — пересчитываю"
            mv /etc/csp/integrity/sys.checksum "$STATE/sys.checksum.$(date +%s)"
            systemctl restart csp
            sleep 25
        fi
        rm -f "$STATE/changed"
    fi
    systemctl is-active --quiet csp || { systemctl start csp; sleep 25; }
    csp_wait
    case $(csp_verdict) in
        ok) log "пройден" ;;
        broken) die "нарушена целостность, а этот скрипт системные файлы не менял — выясните причину (README, раздел 13)" ;;
        *) log "ВНИМАНИЕ: в $CSP_LOG нет записи о проверке" ;;
    esac
}

# ---------------------------------------------------------------- отчёты
check() {  # подпись команда…
    local label=$1
    shift
    if "$@" >/dev/null 2>&1; then echo "  [ок]  $label"; else echo "  [нет] $label"; BAD=$((BAD + 1)); fi
}
integrity_ok()   { [ "$(csp_verdict)" = ok ]; }
not_registered() { ! grep -qs 'CCM\.exe' /usr/share/se-wrapper/etc/appConfig.json; }

report() {
    step "Итог (ядро $(uname -r))"
    BAD=0
    if sobol_board || [ -e /dev/sobol ]; then
        check "ПАК «Соболь»: /dev/sobol" test -e /dev/sobol
    else
        echo "  [--]  плата «Соболь» не найдена"
    fi
    check "Wine $WINE_VER, 32 и 64 бита" wine_ready
    check "CSP, SE-Wrapper, csum2020" csp_ready
    check "служба csp" systemctl is-active --quiet csp
    check "контроль целостности CSP" integrity_ok
    check "префикс Wine пользователя $U" test -f "$WPFX/system.reg"
    check "библиотеки Visual C++" test -f "$SYS32/mfc140u.dll"
    check "переопределения DLL" overrides_ok
    check "файлы МК" test -f "$MKDIR/CCM/CCM.exe"
    check "ярлык МК на рабочем столе" test -f "$H/Desktop/ccm.desktop"
    [ "$WITH_RDP" != 1 ] || check "служба xrdp" systemctl is-active --quiet xrdp
    check "МК не зарегистрирован в SE-Wrapper (иначе его убьёт, раздел 11)" not_registered
}

flag() {  # имя команда…
    local k=$1
    shift
    if "$@" >/dev/null 2>&1; then echo "$k=1"; else echo "$k=0"; fi
}
probe() {
    flag board sobol_board
    flag sobol test -e /dev/sobol
    flag csp csp_ready
    flag vcrt test -f "$SYS32/mfc140u.dll"
    flag mk test -f "$MKDIR/CCM/CCM.exe"
}

main() {
    local mode=${1:?режим}
    init "${2:?пользователь}"
    case $mode in
    probe) probe ;;
    check) report; [ "$BAD" = 0 ] ;;
    install)
        mkdir -p "$STATE"
        trap 'log "сбой в строке $LINENO: $BASH_COMMAND"' ERR
        trap 'chown -R "$U:" "$P" 2>/dev/null || true' EXIT
        preflight
        confirm_kernel
        repos_step
        sobol_step
        step "Пакеты для работы МК"
        apt_need $PKGS_RUN
        log "готово"
        wine_step
        rdp_step            # все системные пакеты — до CSP, чтобы эталон целостности не устарел
        csp_step
        if [ "$NEED_REBOOT" = 1 ]; then log "после установки CSP нужна перезагрузка"; exit 10; fi
        prefix_step
        mk_step
        desktop_step
        integrity_step
        report
        [ "$BAD" = 0 ] || die "не всё прошло проверку (список выше)"
        ;;
    *) die "режим: probe, check или install" ;;
    esac
}

[ "${BASH_SOURCE[0]}" != "$0" ] || main "$@"
