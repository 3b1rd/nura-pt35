#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PYTHONDONTWRITEBYTECODE=1
unset ELUTORIUM_BUNDLE ELUTORIUM_RELEASE_DIR ELUTORIUM_RUNTIME_BUNDLE ELUTORIUM_SHA256
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
for recipe in ports/*/APKBUILD; do
    (
        unset maintainer
        # shellcheck disable=SC1090
        source "$recipe"
        case ${maintainer:-} in
            *\ \<*@*.*\>) ;;
            *) echo "$recipe: expected maintainer in Name <email> format" >&2; exit 1 ;;
        esac
    )
done
echo 'Package maintainer metadata OK'
for pair in fedora:dnf ubuntu:apt-get debian:apt-get arch:pacman; do
    sed "s@^\\. /etc/os-release@ID=${pair%:*}; ID_LIKE=@" tools/build.sh > "$tmp/run"
    output=$(bash "$tmp/run" --dry-run)
    [[ $output == *"sudo ${pair#*:} "* ]]
    if [[ $pair == fedora:* ]]; then [[ $output != *apt-get* && $output == *kpartx* ]]; fi
    vm=$(bash "$tmp/run" vm --dry-run)
    [[ $vm == *generic-x86_64* && $vm == *qemu* && $vm == *ovmf* ]]
    [[ $output != *qemu* ]]
done
sed 's@^\. /etc/os-release@ID=unknown; ID_LIKE=@' tools/build.sh > "$tmp/run"
if bash "$tmp/run" --dry-run 2>/dev/null; then exit 1; fi
echo 'Host detection OK'
for target in pi vm; do
    args=(); [[ $target != vm ]] || args+=(vm)
    plain=$(tools/build.sh "${args[@]}" --dry-run)
    enabled=$(tools/build.sh "${args[@]}" --dry-run --elutorium)
    [[ $plain == *'Elutorium disabled'* && $plain != *'-E 4096'* ]]
    [[ $enabled == *'Embed Elutorium'* && $enabled == *'-E 4096'* ]]
done
lite=$(tools/build.sh --dry-run)
full=$(tools/build.sh --dry-run balanced full)
[[ $lite == *'--no-recommends --add pt35-pi-display,pt35-appearance,pt35-lite,gnome-console,gnome-text-editor,sudo-rs,font-droid,lang'* ]]
[[ $full == *"--add pt35-pi-display,pt35-appearance"* && $full != *--no-recommends* && $full != *nura-pt35-lite* ]]
for plan in "$lite" "$full" "$(tools/build.sh vm --dry-run)" "$(tools/build.sh vm --dry-run full)"; do
    [[ $plan == *",gnome-software,gnome-software-plugin-flatpak,flatpak,postmarketos-base-ui-flatpak"* ]]
done
if tools/build.sh --dry-run balanced typo 2>/dev/null; then exit 1; fi
(
    pkgdir=$tmp/stage
    srcdir=$PWD/ports/pt35-lite
    sha512sums=
    source ports/pt35-lite/APKBUILD
    package
    cmp "$srcdir/ram-test" "$pkgdir/usr/bin/ram-test"
    (cd "$srcdir" && printf '%s\n' "$sha512sums" | sha512sum -c -)
    [[ $(readlink "$pkgdir/etc/systemd/system/ModemManager.service") == /dev/null ]]
    [[ $(readlink "$pkgdir/etc/systemd/user/cellbroadcastd.service") == /dev/null ]]
    grep -qx 'enable-animations=true' "$pkgdir/usr/share/glib-2.0/schemas/95_pt35.gschema.override"
)
echo 'Lite and full profiles OK'
[[ $(tools/vm.sh --dry-run) == *"1024 MiB | 4 vCPUs"* ]]
[[ $(tools/vm.sh --ram 768 --tcg --snapshot --dry-run) == *"768 MiB"*"tcg"*"snapshot=1"* ]]
for value in 0 0123 -1 512M 99999; do
    if tools/vm.sh --ram "$value" --dry-run 2>/dev/null; then exit 1; fi
done
# Exercise the build pipeline with a local pmbootstrap stand-in.
(
    export XDG_DATA_HOME=$tmp/data
    state=$XDG_DATA_HOME/nura-pt35-vm-lite
    mkdir -p "$state/pmbootstrap" "$tmp/project"
    cp -r tools ports "$tmp/project/"
    mkdir -p "$tmp/project/bundles" "$tmp/bin"
    echo test > "$tmp/project/bundles/elutorium-1.2.0.x86_64.flatpak"
    (cd "$tmp/project/bundles" && sha256sum *.flatpak > SHA256SUMS)
    printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/flatpak"
    printf '#!/bin/sh
if [ "$2" = cat ]; then echo name=io.elutorium.Browser; echo runtime=org.gnome.Platform/x86_64/50; fi
' > "$tmp/bin/ostree"
    chmod +x "$tmp/bin/flatpak" "$tmp/bin/ostree"
    for cmd in sudo udevadm objcopy gresource gpg readelf curl unzip kpartx; do
        printf '#!/bin/sh\nexit 99\n' > "$tmp/bin/$cmd"
        chmod +x "$tmp/bin/$cmd"
    done
    export PATH="$tmp/bin:$PATH"
    printf '#!/bin/sh\nexit 0\n' > "$tmp/project/tools/image/finalize.sh"
    git init -q -b main "$state/pmaports"
    touch "$state/ready"
    cat > "$state/pmbootstrap/pmbootstrap.py" <<'STUB'
#!/usr/bin/env bash
set -eu
cfg=$2
work=$6
shift 6
extra=
if [[ $1 == -E ]]; then
    extra=$2
    shift 2
fi
case $1 in
    config) sed -n "s/^$2 = //p" "$cfg" ;;
    build) [[ $3 == x86_64 && ( $5 == pt35-appearance || $5 == pt35-lite || $5 == pt35-vm-display ) ]] ;;
    install)
        [[ $extra == 4096 && $2 == --no-recommends && $4 == pt35-vm-display,pt35-appearance,pt35-lite,* ]]
        mkdir -p "$work/chroot_native/home/pmos/rootfs"
        echo test > "$work/chroot_native/home/pmos/rootfs/generic-x86_64.img"
        ;;
    shutdown|update) ;;
    *) exit 1 ;;
esac
STUB
    chmod +x "$state/pmbootstrap/pmbootstrap.py"
    cd "$tmp/project"
    if ((EUID != 0)); then
        tools/build.sh vm build --elutorium
        tools/build.sh vm resume --elutorium
        [[ -s images/nura-vm-latest.img && ! -L images/nura-latest.img ]]
        if tools/build.sh vm resume 2>/dev/null; then exit 1; fi
        echo changed >> "$state/work/chroot_native/home/pmos/rootfs/generic-x86_64.img"
        if tools/build.sh vm resume --elutorium 2>/dev/null; then exit 1; fi
        [[ $(cat images/nura-vm-latest.img) == test ]]
        # Simulate the Pi path using a tiny local DTBO fixture and a fake rootfs.
        export XDG_CACHE_HOME="$tmp/cache"
        cache=$XDG_CACHE_HOME/nura-pt35/display
        mkdir -p "$cache"
        echo overlay > "$cache/waveshare-35dpi-5b.dtbo"
        sum=$(sha256sum < "$cache/waveshare-35dpi-5b.dtbo" | cut -d' ' -f1)
        printf 'SHA256 = "%s"\n' "$sum" > tools/image/configure_pi.py
        for cmd in mcopy mdir; do cp "$tmp/bin/sudo" "$tmp/bin/$cmd"; done
        pi=$XDG_DATA_HOME/nura-pt35-lite
        mkdir -p "$pi/pmbootstrap"
        sed 's/x86_64/aarch64/g;s/pt35-vm-display/pt35-pi-display/g;s/generic-aarch64/raspberry-pi5/g' \
            "$state/pmbootstrap/pmbootstrap.py" > "$pi/pmbootstrap/pmbootstrap.py"
        chmod +x "$pi/pmbootstrap/pmbootstrap.py"
        git init -q -b main "$pi/pmaports"
        touch "$pi/ready"
        sed -i 's/x86_64/aarch64/g' "$tmp/bin/ostree"
        echo pi > bundles/elutorium-1.3.0.aarch64.flatpak
        (cd bundles && sha256sum *.flatpak > SHA256SUMS)
        printf '#!/bin/sh\nexit 1\n' > tools/image/finalize.sh
        if tools/build.sh build balanced --elutorium 2>/dev/null; then exit 1; fi
        [[ ! -e images/nura-latest.img && -s $pi/image-r8 ]]
        printf '#!/bin/sh\ntest "$2" = aarch64 && test -s "$3" && test "$4" = stock\n' > tools/image/finalize.sh
        tools/build.sh resume balanced --stock-panel --elutorium
        [[ -s images/nura-latest.img && -s images/nura-vm-latest.img ]]
        ! grep -Eq '^makedepends|^build\(' "$pi/pmaports/main/pt35-appearance/APKBUILD" || exit 1
        cp bundles/elutorium-1.{3,4}.0.aarch64.flatpak
        if tools/build.sh build balanced --elutorium 2>/dev/null; then exit 1; fi
        echo 'Pi preparation, failed publication and resume OK'
    fi
)
[[ $(tools/build.sh vm --dry-run full) == *'--add pt35-vm-display,pt35-appearance,'* ]]
[[ $lite != *pt35-vm-display* && $full != *pt35-vm-display* ]]
(
    sha512sums=
    srcdir=$PWD/ports/pt35-vm-display
    pkgdir=$tmp/display
    source "$srcdir/APKBUILD"
    (cd "$srcdir" && printf '%s\n' "$sha512sums" | sha512sum -c -)
    package
    python3 - "$pkgdir/etc/phosh/phoc.ini" <<'PYTHON'
import configparser, sys
config = configparser.ConfigParser()
config.read(sys.argv[1])
out = config['output:Virtual-1']
assert (out['mode'], out['scale'], out['rotate']) == ('1024x768', '1', 'normal')
timing = out['modeline'].split()
assert timing[1] + 'x' + timing[5] == out['mode']
assert 59 < float(timing[0])*1e6/int(timing[4])/int(timing[8]) < 61
PYTHON
)
[[ $(tools/vm.sh --dry-run) == *"virtio-vga 1024x768"* ]]
[[ $(tools/vm.sh --sdl --dry-run) == *'virtio-vga 1024x768 | sdl,gl=off'* ]]
[[ $(tools/vm.sh --virgl --dry-run) == *'virtio-vga-gl 1024x768 | gtk,gl=on'* ]]
if tools/vm.sh --sdl --virgl --dry-run 2>/dev/null; then exit 1; fi
if tools/vm.sh --headless --sdl --dry-run 2>/dev/null; then exit 1; fi
grep -Fq -- "-machine q35,i8042=off" tools/vm.sh
grep -Fq -- "-device usb-kbd" tools/vm.sh
[[ $(tools/vm.sh --virgl --dry-run) == *"pointer=mouse (usb-mouse)"* ]]
[[ $(tools/vm.sh --tablet --dry-run) == *"pointer=tablet (usb-tablet)"* ]]
[[ $(tools/vm.sh --mouse --dry-run) == *pointer=mouse* ]]
echo 'VM checks OK'
(
    srcdir=$PWD/ports/pt35-pi-display
    pkgdir=$tmp/pi
    sha512sums=
    source "$srcdir/APKBUILD"
    (cd "$srcdir" && printf '%s\n' "$sha512sums" | sha512sum -c -)
    package
    grep -Fq 'ENV{WL_OUTPUT}="HDMI-A-1"' "$pkgdir/usr/lib/udev/rules.d/99-pt35-touch.rules"
    grep -Fxq 'video=HDMI-A-1:640x480@60' "$pkgdir/usr/lib/kernel-cmdline.d/60-pt35.conf"
    python3 - "$pkgdir/etc/phosh/phoc.ini" <<'PYTHON'
import configparser, sys
config = configparser.ConfigParser()
config.read(sys.argv[1])
assert config.sections() == ['output:HDMI-A-1']
assert dict(config['output:HDMI-A-1']) == dict(mode='640x480', scale='0.75', rotate='normal')
PYTHON
)
echo 'Pi display checks OK'
(
    srcdir=$tmp/appearance
    cp -r ports/pt35-appearance "$srcdir"
    sha512sums=
    source "$srcdir/APKBUILD"
    (cd "$srcdir" && printf '%s\n' "$sha512sums" | sha512sum -c -)
    if [[ -n ${PHOSH_BINARY:-} ]]; then
        python3 tools/image/phosh_panel.py "$PHOSH_BINARY" "$srcdir/panel"
    else
        python3 - "$srcdir" <<'PY'
import sys, pathlib
from tools.image.phosh_panel import customize,stage
d=pathlib.Path(sys.argv[1])/'panel'
templates={}
for name, xml in [
 ('top-panel','<child><object class="PhoshBatteryInfo" id="batteryinfo"><property name="visible">1</property></object></child>'),
 ('quick-settings','<child><object><signal handler="on_battery_clicked"/></object></child>')]:
    templates[name]=customize(name,'<interface>'+xml+'</interface>')
stage(d,templates)
PY
    fi
    for pkgdir in "$tmp/pi" "$tmp/display"; do
        package
        [[ ! -e "$pkgdir/usr/share/pt35/panel" ]]
        [[ -z ${makedepends_host:-}${makedepends_build:-} && $arch == noarch ]]
        cp -r "$srcdir/panel/." "$pkgdir/"
        grep -q G_RESOURCE_OVERLAYS "$pkgdir/etc/systemd/user/mobi.phosh.Shell.service.d/91-pt35-panel.conf"
        grep -q pt35_hidden "$pkgdir/usr/share/pt35/panel/top-panel.ui"
        grep -q 'no-show-all' "$pkgdir/usr/share/pt35/panel/top-panel.ui"
        if grep -q on_battery_clicked "$pkgdir/usr/share/pt35/panel/quick-settings.ui"; then exit 1; fi
        [[ ! -e "$pkgdir/usr/local" ]]
        [[ -s "$pkgdir/etc/systemd/system/greetd.service.d/91-pt35-panel.conf" ]]
        grep -q '^XDG_DATA_DIRS=/usr/share/pt35/xdg:' "$pkgdir/usr/lib/environment.d/90-pt35.conf"
        grep -qx Hidden=true "$pkgdir/usr/share/pt35/xdg/applications/org.freedesktop.MalcontentControl.desktop"
        cmp "$pkgdir/etc/phrog/phoc.ini" "$pkgdir/etc/phosh/phoc.ini"
        cmp "$srcdir/dusk.svg" "$pkgdir/usr/share/backgrounds/pt35/dusk.svg"
        if command -v glib-compile-schemas >/dev/null && [[ -f /usr/share/glib-2.0/schemas/org.gnome.desktop.background.gschema.xml ]]; then
            schemas="$pkgdir/usr/share/glib-2.0/schemas"
            printf '%s\n' '<schemalist><schema id="mobi.phosh.shell" path="/mobi/phosh/shell/"><key name="app-filter-mode" type="as"><default>["adaptive"]</default></key><key name="favorites" type="as"><default>["example.desktop"]</default></key></schema></schemalist>' > "$schemas/mobi.phosh.shell.gschema.xml"
            cp /usr/share/glib-2.0/schemas/org.gnome.desktop.{background.gschema,screensaver.gschema,interface.gschema,enums}.xml "$schemas/"
            glib-compile-schemas --strict "$schemas"
            export GSETTINGS_SCHEMA_DIR=$schemas GSETTINGS_BACKEND=memory
            [[ $(gsettings get mobi.phosh.shell app-filter-mode) == '@as []' ]]
            [[ $(gsettings get mobi.phosh.shell favorites) == '@as []' ]]
            for key in background:picture-uri background:picture-uri-dark screensaver:picture-uri; do
                [[ $(gsettings get "org.gnome.desktop.${key%:*}" "${key#*:}") == "'file:///usr/share/backgrounds/pt35/dusk.svg'" ]]
            done
        fi
    done
)
echo 'Shared appearance OK'
bash tests/browser.sh
python3 -B tests/releases.py
bash tests/recovery.sh
[[ $# == 1 ]] || exit 0
img=$tmp/test.img
truncate -s 65M "$img"
python3 - "$img" <<'PY'
import struct, sys
with open(sys.argv[1], 'r+b') as f:
    f.seek(450)
    f.write(struct.pack('<B3xII', 6, 2048, 131072))
    f.seek(510)
    f.write(b'\x55\xaa')
PY
drive=$img@@1048576
mformat -i "$drive" ::
overlay=$(realpath "$1")
printf 'kernel=vmlinuz-rpi\ndtparam=sd_overclock=100\n' > "$tmp/usercfg.txt"
mcopy -i "$drive" "$tmp/usercfg.txt" ::
if python3 tools/image/configure_pi.py "$img" "$overlay" balanced 2>/dev/null; then exit 1; fi
mmd -i "$drive" ::overlays
for file in vmlinuz-rpi initramfs bcm2712-rpi-5-b.dtb overlays/vc4-kms-v3d.dtbo; do
    mcopy -i "$drive" "$tmp/usercfg.txt" "::$file"
done
cp --sparse=always "$img" "$tmp/base.img"
for profile in balanced powersave performance; do
    cp --sparse=always "$tmp/base.img" "$img"
    echo 'root=LABEL:pmOS_root quiet' > "$tmp/cmdline.txt"
    if [[ $profile == powersave ]]; then
        echo 'quiet video=HDMI-A-1:640x480@60' > "$tmp/cmdline.txt"
        printf 'boot_delay=1\ninclude usercfg.txt\n' > "$tmp/config.txt"
        mcopy -i "$drive" "$tmp/config.txt" ::
    elif [[ $profile == performance ]]; then
        echo 'boot_delay=1' > "$tmp/config.txt"
        mcopy -i "$drive" "$tmp/config.txt" ::
    fi
    mcopy -i "$drive" "$tmp/cmdline.txt" ::
    python3 tools/image/configure_pi.py "$img" "$overlay" "$profile"
    mtype -i "$drive" ::usercfg.txt > "$tmp/result"
    grep -Fxq 'kernel=vmlinuz-rpi' "$tmp/result"
    grep -Fxq 'dtoverlay=waveshare-35dpi-5b' "$tmp/result"
    if grep -Eq 'sd_overclock|hdmi_cvt' "$tmp/result"; then exit 1; fi
    case $profile in
        balanced) grep -Fxq 'arm_freq=1800' "$tmp/result" ;;
        powersave) grep -Fxq 'arm_freq=1500' "$tmp/result" ;;
        performance) if grep -q arm_freq "$tmp/result"; then exit 1; fi ;;
    esac
    [[ $(mtype -i "$drive" ::config.txt | grep -c '^include usercfg.txt$') == 1 ]]
    if [[ $profile != balanced ]]; then mtype -i "$drive" ::config.txt | grep -Fx 'boot_delay=1'; fi
    [[ $(mtype -i "$drive" ::cmdline.txt | grep -o 'video=HDMI-A-1:640x480@60' | wc -l) == 1 ]]
    mcopy -o -i "$drive" ::overlays/waveshare-35dpi-5b.dtbo "$tmp/check"
    cmp "$overlay" "$tmp/check"
    if python3 tools/image/configure_pi.py "$img" "$overlay" "$profile" 2>/dev/null; then exit 1; fi
done
echo 'FAT image OK'
