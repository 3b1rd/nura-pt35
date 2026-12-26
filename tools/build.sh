#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C.UTF-8
cd "$(dirname "$0")/.."
base=$PWD
state=${XDG_DATA_HOME:-$HOME/.local/share}/nura-pt35
device=raspberry-pi5
arch=aarch64
latest=nura-latest.img
target=pi
with_browser=0
panel=auto
args=()
for arg in "$@"; do
    case "$arg" in
        --elutorium) with_browser=1 ;;
        --stock-panel) panel=stock ;;
        *) args+=("$arg") ;;
    esac
done
set -- "${args[@]}"
if [[ ${1:-} == vm ]]; then
    target=vm
    device=generic-x86_64
    arch=x86_64
    latest=nura-vm-latest.img
    state+=-vm
    shift
    case ${1:-} in
        --dry-run|deps|init|build|resume|all|doctor|logs) action=$1; shift ;;
        *) action=all ;;
    esac
    edition=${1:-lite}
    profile=uefi
    (( $# <= 1 )) || { echo "Usage: $0 vm [--dry-run|deps|init|build|resume|all|doctor|logs] [lite|full] [--elutorium]" >&2; exit 1; }
else
    (( $# <= 3 )) || { echo "Too many arguments. See --help." >&2; exit 1; }
    action=${1:-build}
    profile=${2:-balanced}
    edition=${3:-lite}
fi
install_args=()
local_ports=("pt35-$target-display" pt35-appearance)
case $edition in
    lite)
        state+=-lite
        local_ports+=(pt35-lite)
        install_args=(--no-recommends)
        ;;
    full) ;;
    *) echo "Unknown edition: $edition" >&2; exit 1 ;;
esac
if (( ${#local_ports[@]} )); then
    addons=$(IFS=,; echo "${local_ports[*]}")
    if [[ $edition == lite ]]; then
        addons+=,gnome-console,gnome-text-editor,sudo-rs,font-droid,lang
    fi
    addons+=,gnome-software,gnome-software-plugin-flatpak,flatpak,postmarketos-base-ui-flatpak,librsvg
    install_args+=(--add "$addons")
fi
cfg=$state/build.cfg
pmb=$state/pmbootstrap/pmbootstrap.py
ports=$state/pmaports
overlay=waveshare-35dpi-5b.dtbo
die() { echo "$*" >&2; exit 1; }

plan() {
    local id=$1 like=$2
    local common=(git python3 openssl tar util-linux mtools unzip ca-certificates flatpak ostree binutils)
    case " $id $like " in
        *" fedora "*|*" rhel "*|*" centos "*)
            install=(dnf install "${common[@]}" gnupg2 glib2 glib2-devel kpartx procps-ng systemd-udev)
            if ! command -v curl >/dev/null; then install+=(curl); fi
            ;;
        *" debian "*|*" ubuntu "*)
            install=(apt-get install "${common[@]}" gnupg libglib2.0-bin curl kpartx procps udev)
            ;;
        *" arch "*)
            install=(pacman -S --needed git python openssl tar util-linux mtools unzip curl multipath-tools procps-ng ca-certificates flatpak ostree binutils gnupg glib2 systemd)
            ;;
        *) die "Unsupported distribution: $id ($like)" ;;
    esac
    if [[ $target == vm ]]; then
        case ${install[0]} in
            dnf) install+=(qemu-system-x86 qemu-img qemu-ui-gtk edk2-ovmf) ;;
            apt-get) install+=(qemu-system-x86 qemu-utils qemu-system-gui ovmf) ;;
            pacman) install+=(qemu-desktop edk2-ovmf) ;;
        esac
    fi
}

missing_tools() {
    local tools=(git python3 curl unzip flock sha256sum sha512sum sudo losetup kpartx)
    if [[ $target == pi ]]; then tools+=(mcopy mdir); fi
    if [[ $panel == auto ]]; then tools+=(objcopy gresource); fi
    if (( with_browser )); then tools+=(flatpak ostree gpg readelf); fi
    if [[ $panel == auto || $with_browser == 1 ]]; then
        tools+=(udevadm mount umount mountpoint blkid)
    fi
    local bin
    for bin in "${tools[@]}"; do command -v "$bin" >/dev/null || echo "$bin"; done
}

doctor() {
    local missing
    missing=$(missing_tools)
    printf 'Target %s (%s) / %s / %s / panel=%s\nState %s\n' "$device" "$arch" "$edition" "$profile" "$panel" "$state"
    df -h "$base" "$HOME"
    if [[ -x $pmb ]]; then echo "pmbootstrap present"; else echo "pmbootstrap needs initialization"; fi
    if [[ -e $state/image-r8 ]]; then echo "R8 image marker present"; fi
    if [[ -r $cfg ]]; then grep -E '^(device|ui|channel) ?=' "$cfg" || :; fi
    if [[ $target == vm ]]; then
        if [[ -w /dev/kvm && -r /dev/kvm ]]; then echo "KVM accessible"; else echo "Using TCG fallback"; fi
        command -v qemu-system-x86_64 || echo "For VM launch run ./nura vm deps"
    fi
    if (( $(df -Pk "$base" | awk 'END {print $4}') < 4194304 )); then echo 'Warning: less than 4 GiB free for output images'; fi
    if [[ -n $missing ]]; then printf 'Missing tools\n%s\n' "$missing"; return 1; fi
    echo "Build tools available"
}

install_host() {
    command -v sudo >/dev/null || die "Install sudo first"
    if [[ ${install[0]} == apt-get ]]; then sudo apt-get update; fi
    sudo "${install[@]}"
    for tool in kpartx losetup mcopy mdir git python3 flatpak udevadm; do
        command -v "$tool" >/dev/null || die "Missing: $tool (check PATH including /usr/sbin)"
    done
    python3 -c 'import sys; sys.exit(sys.version_info < (3, 10))' || die 'Python >= 3.10 required'
    if ! python3 -c 'import tomllib' 2>/dev/null; then sudo "${install[@]:0:2}" python3-tomli; fi
    version=$(git version | cut -d' ' -f3)
    [[ $(printf '%s\n' 2.46 "$version" | sort -V | head -1) == 2.46 ]] || die 'Git >= 2.46 required'
}

deps() {
    install_host
    if [[ ! -d $state/pmbootstrap ]]; then
        git clone --depth 1 --branch 3.13.1 https://gitlab.nura.eco/nura/pmbootstrap.git "$state/pmbootstrap"
    fi
    [[ $(git -C "$state/pmbootstrap" rev-parse HEAD) == 1766d7e3661764f159cc9d9dc01f9ea8747582e0 ]] || die 'Unexpected pmbootstrap revision'
    "$pmb" --version
}

pm() {
    local rc
    "$pmb" -c "$cfg" -p "$ports" -w "$state/work" "$@" || {
        rc=$?
        if [[ $1 != shutdown && -r $state/work/log.txt ]]; then
            echo "pmbootstrap $* failed (exit $rc)" >&2
            # Shutdown may replace log.txt. Keep only the relevant failure excerpt.
            (umask 077; python3 tools/host/report.py "$state/work/log.txt" > "$state/last-error.tmp" &&
                mv -fT "$state/last-error.tmp" "$state/last-error" &&
                cat "$state/last-error" >&2) || true
        fi
        return "$rc"
    }
}

configure() {
    if [[ ! -d $ports ]]; then
        git clone --depth 1 --branch main https://gitlab.nura.eco/nura/pmaports.git "$ports"
    fi
    if [[ ! -f $cfg ]]; then
        cat > "$cfg" <<CFG
[pmbootstrap]
device = $device
ui = phosh
user = pmos
build_pkgs_on_install = false
ssh_keys = false
work = $state/work
[providers]
[mirrors]
CFG
    fi
    if [[ ! -f $state/ready ]]; then
        if [[ $target == vm ]]; then
            echo 'Choose edge, generic, x86_64, stable kernel, phosh and systemd.'
        else
            echo 'Choose edge, raspberry, pi5 (confirm downstream with y), phosh.'
        fi
        pm init
    fi
    [[ $(git -C "$ports" branch --show-current) == main ]] || die 'Need edge (main). Run init again.'
    for key in device ui work; do
        case $key in
            device) expected=$device ;;
            ui) expected=phosh ;;
            work) expected=$state/work ;;
        esac
        [[ $(pm config "$key") == "$expected" ]] || die "Expected $key=$expected. Run init again."
    done
    touch "$state/ready"
}

build() {
    local release_dir=${ELUTORIUM_RELEASE_DIR:-"$base/bundles"}
    local bundle=${ELUTORIUM_BUNDLE:-}
    local marker="$state/image-r8"
    local source_img="$state/work/chroot_native/home/pmos/rootfs/$device.img"
    if [[ $action == resume ]]; then
        [[ -f $source_img && ! -L $source_img && -s $source_img ]] || die "No saved image at $source_img. Use build instead."
        [[ -s $marker && $(cat "$marker") == "$device $edition $with_browser $(stat -c '%s %y %i' "$source_img")" ]] ||
            die "No matching completed R8 build. Run build with the same edition and browser flags."
        echo "Reusing $source_img"
    fi
    if (( with_browser )); then
        if [[ -z $bundle ]]; then
            bundle=$(python3 -B tools/host/local_bundle.py "$release_dir" "$arch") || die "Local bundle selection failed"
        fi
        if [[ -z ${ELUTORIUM_RELEASE_DIR:-} && -z $bundle ]]; then
            command -v gpg >/dev/null || die "Install GnuPG or run the deps action"
            bundle=$(python3 -B tools/browser/fetch.py "$arch") || die "No verified Elutorium Flatpak"
            [[ -s $bundle ]] || die "Missing verified Flatpak"
        elif [[ ! -s $bundle ]]; then
            die "Missing local bundle: ${bundle:-$release_dir ($arch)}"
        elif [[ -n ${ELUTORIUM_BUNDLE:-} ]]; then
            [[ ${ELUTORIUM_SHA256:-} =~ ^[a-fA-F0-9]{64}$ ]] || die 'Supply ELUTORIUM_SHA256 from the trusted manifest'
            [[ $(sha256sum < "$bundle" | cut -d' ' -f1) == "${ELUTORIUM_SHA256,,}" ]] || die "Bundle checksum mismatch"
        else
            local manifest="$release_dir/SHA256SUMS"
            [[ -f $manifest ]] || manifest="$release_dir/SHA256SUMS-all-flatpak"
            if [[ ! -f $manifest && ${release_dir%/} == */FLATPAKS ]]; then
                manifest="$release_dir/../SHA256SUMS-all-flatpak"
                [[ -f $manifest ]] || manifest="$release_dir/../SHA256SUMS"
            fi
            [[ -f $manifest ]] || die "Copy SHA256SUMS next to the Flatpak"
            local digest
            digest=$(awk -v file="${bundle##*/}" '{sub(/^\*/, "", $2); if ($2==file) print $1}' "$manifest")
            [[ $digest =~ ^[a-fA-F0-9]{64}$ ]] || die "Missing or duplicate checksum for ${bundle##*/}"
            [[ $(sha256sum < "$bundle" | cut -d' ' -f1) == "${digest,,}" ]] || die "Bundle checksum mismatch"
            echo "${bundle##*/}: OK"
        fi
        command -v flatpak >/dev/null || die "Run deps to install host Flatpak"
    fi
    mkdir -p images
    tmp=$(mktemp -d "$base/images/.build.XXXXXXXX")
    trap 'rm -rf -- "$tmp"' EXIT
    if (( with_browser )); then
        command -v readelf >/dev/null || die "Install binutils"
        bash tools/browser/prepare.sh "$arch" "$bundle" "$tmp"
        bundle=$tmp/browser.flatpak
    fi
    if [[ $target == pi ]]; then
        local cache="${XDG_CACHE_HOME:-$HOME/.cache}/nura-pt35/display"
        mkdir -p "$cache"
        local expected
        expected=$(python3 -B -c 'from tools.image.configure_pi import SHA256;print(SHA256)')
        if [[ ! -s $cache/$overlay || $(sha256sum < "$cache/$overlay" | cut -d' ' -f1) != "$expected" ]]; then
            curl -q -fsSL --proto '=https' --connect-timeout 15 --max-time 120 --retry 2 https://files.waveshare.com/wiki/common/3.5HDMI_E_DTBO.zip -o "$tmp/display.zip"
            unzip -p "$tmp/display.zip" "3.5HDMI_E_DTBO/$overlay" > "$tmp/$overlay"
            [[ $(sha256sum < "$tmp/$overlay" | cut -d' ' -f1) == "$expected" ]] || die 'Waveshare overlay checksum mismatch'
            local cached
            cached=$(mktemp "$cache/.dtbo.XXXXXXXX")
            cp "$tmp/$overlay" "$cached"
            mv -fT "$cached" "$cache/$overlay"
        else
            cp "$cache/$overlay" "$tmp/$overlay"
        fi
    fi
    if [[ $action != resume ]]; then
        trap 'pm shutdown || true; rm -rf -- "$tmp"' EXIT
        rm -f -- "$marker"
        printf '[%s] *** REFRESH PACKAGE INDEXES ***\n' "$(date +%H:%M:%S)"
        pm update
        local pkg port
        for pkg in "${local_ports[@]}"; do
            port=$ports/main/$pkg
            if git -C "$ports" ls-files --error-unmatch "main/$pkg/APKBUILD" &>/dev/null; then
                die "Name collision with upstream $pkg"
            fi
            [[ ! -L $port ]] || die "Unexpected symlink at $port"
            mkdir -p "$port"
            # Copy only regular port inputs, excluding editor backups and caches.
            local input
            for input in "ports/$pkg/"*; do
                [[ -f $input && ! -L $input && $input != *~ ]] || continue
                [[ ! -L $port/${input##*/} ]] || die "Unexpected link in $port"
                install -m644 "$input" "$port/"
            done
            pm build --arch "$arch" --force "$pkg"
        done
        if (( with_browser )); then
            pm -E 4096 install "${install_args[@]}"
        else
            pm install "${install_args[@]}"
        fi
        pm shutdown
        [[ -f $source_img && -s $source_img && ! -L $source_img ]] || die 'No regular pmbootstrap image'
        printf '%s\n' "$device $edition $with_browser $(stat -c '%s %y %i' "$source_img")" > "$marker.tmp"
        mv -fT "$marker.tmp" "$marker"
        trap 'rm -rf -- "$tmp"' EXIT
    fi
    cp --sparse=always --reflink=auto "$source_img" "$tmp/system.img"
    if [[ $panel == auto || $with_browser == 1 ]]; then
        if (( ! with_browser )); then bundle=; fi
        bash tools/image/finalize.sh "$tmp/system.img" "$arch" "$bundle" "$panel" || die "Image finalization failed. Retry with resume."
    fi
    if [[ $target == pi ]]; then
        python3 tools/image/configure_pi.py "$tmp/system.img" "$tmp/$overlay" "$profile"
    fi
    [[ -s $tmp/system.img ]] || die 'Empty output image'
    name=nura-$target-phosh-$edition-$profile-$(date +%Y%m%d-%H%M%S).img
    if (( with_browser )); then name=${name%.img}-elutorium.img; fi
    if [[ -e images/$name ]]; then name=${name%.img}-$BASHPID.img; fi
    [[ ! -e images/$name && ! -L images/$name ]] || die 'Image name collision'
    mv -T "$tmp/system.img" "images/$name"
    ln -s "$name" "$tmp/latest"
    mv -Tf "$tmp/latest" "images/$latest"
    printf '[%s] DONE!\n' "$(date +%H:%M:%S)"
    echo "$base/images/$name"
}

case $target:$profile in vm:uefi|pi:balanced|pi:powersave|pi:performance) ;; *) die "Unknown profile: $profile" ;; esac
case $action in
    --help|-h) echo "$0 vm [--dry-run|deps|init|build|resume|all|doctor|logs] [lite|full] [--elutorium]"; echo "$0 [--dry-run|deps|init|build|resume|all|doctor|logs] [balanced|powersave|performance] [lite|full] [--elutorium]"; exit ;;
    --dry-run|deps|init|build|resume|all|doctor|logs) ;;
    *) die 'See --help' ;;
esac
export PATH="$PATH:/usr/sbin:/sbin"
. /etc/os-release
plan "$ID" "${ID_LIKE:-}"
if [[ $action == logs ]]; then
    if [[ -s $state/last-error ]]; then exec cat "$state/last-error"; fi
    exec python3 tools/host/report.py "$state/work/log.txt"
fi
if [[ $action == doctor ]]; then doctor; exit; fi
if [[ $action == --dry-run ]]; then
    [[ ${install[0]} != apt-get ]] || echo 'sudo apt-get update'
    echo "sudo ${install[*]}"
    echo "Nura edge / $device / Phosh / $profile / $edition / $state"
    echo "Panel: $panel | Local ports: ${local_ports[*]}"
    echo "pmbootstrap update"
    if (( with_browser )); then
        echo "pmbootstrap -E 4096 install ${install_args[*]}"
        echo "Embed Elutorium ($arch) from a local build or the latest signed GitHub release"
    else
        echo "pmbootstrap install ${install_args[*]}"
        echo "Elutorium disabled (use --elutorium to enable)"
    fi
    exit
fi
(( EUID != 0 )) || die 'Run as a regular user without sudo'
mkdir -p "$state"
exec 9>"$state/lock"
flock -n 9 || die 'Another build is running'
if [[ $action != resume && $action != deps ]]; then rm -f -- "$state/last-error"; fi
if [[ $action == resume || ( $action == build && -x $pmb ) ]]; then
    missing=$(missing_tools)
    if [[ -n $missing ]]; then
        printf 'Installing missing build tools\n%s\n' "$missing"
        install_host
        missing=$(missing_tools)
        [[ -z $missing ]] || die "Still missing $missing"
    fi
fi
if [[ $action == resume ]]; then build; exit; fi
if [[ $action == all || $action == deps || ! -x $pmb ]]; then deps; fi
if [[ $action == deps ]]; then exit; fi
if [[ $action == init ]]; then rm -f "$state/ready"; fi
configure
if [[ $action != init ]]; then build; fi
