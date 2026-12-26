#!/usr/bin/env bash
# Operate only on a private copy created by the build driver.
set -euo pipefail
image=$1
arch=$2
bundle=$3
panel=$4
dir=$(cd "$(dirname "$0")" && pwd -P)
export LC_ALL=C.UTF-8
log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die() { echo "$*" >&2; exit 1; }
case "$arch" in aarch64|x86_64) ;; *) exit 2 ;; esac
[[ -f $image && -s $image && ! -L $image ]] || die 'Invalid working image'
[[ -z $bundle || -s $bundle ]] || die 'Missing Flatpak'
work=$(mktemp -d)
mountdir=$work/root
mkdir "$mountdir"
loop=
cleanup() {
    local rc=$?
    trap - EXIT
    if mountpoint -q "$mountdir"; then
        sudo umount "$mountdir" || { echo "Unmount $mountdir before detaching $loop" >&2; exit 1; }
    fi
    if [[ -n $loop ]]; then sudo losetup -d "$loop" || exit 1; fi
    rmdir "$mountdir" || exit 1
    rm -rf -- "$work/panel"
    rmdir "$work"
    exit "$rc"
}
trap cleanup EXIT
log "Preparing target filesystem ($arch)"
loop=$(sudo losetup --find --show --partscan "$image")
sudo udevadm settle
roots=()
for part in "${loop}"p*; do
    [[ -b $part ]] || continue
    [[ $(sudo blkid -s TYPE -o value "$part") == ext4 ]] || continue
    roots+=("$part")
    if [[ $(sudo blkid -s LABEL -o value "$part") == pmOS_root ]]; then
        roots=("$part")
        break
    fi
done
(( ${#roots[@]} == 1 )) || die 'Cannot identify the ext4 root partition'
sudo mount -t ext4 -o nodev,nosuid,noexec "${roots[0]}" "$mountdir"
check_path() {
    local dest=$mountdir item
    local -a parts
    IFS=/ read -ra parts <<< "$1"
    for item in "${parts[@]}"; do
        dest=$dest/$item
        [[ $item != .. && ! -L $dest ]] || die "Unexpected link in target path: $1"
    done
}
for path in etc usr usr/lib var/lib/flatpak; do check_path "$path"; done
[[ -f $mountdir/usr/lib/os-release || -f $mountdir/etc/os-release ]] || die 'Invalid target rootfs'
if [[ $panel == auto ]]; then
    installed=0
    for bin in usr/libexec/phosh usr/bin/phosh; do
        binary=$mountdir/$bin
        [[ -s $binary && -f $binary && ! -L $binary && ! -L ${binary%/*} ]] || continue
        if python3 -B "$dir/phosh_panel.py" "$binary" "$work/panel"; then
            for file in "$work/panel/usr/share/pt35/panel/"*.ui "$work/panel/usr/lib/environment.d/"*.conf "$work/panel/etc/systemd/"*/*/*.conf; do
                path=${file#"$work/panel/"}
                check_path "$path"
                sudo install -Dm644 "$file" "$mountdir/$path"
            done
            installed=1
            log 'Installed panel from target Phosh resources'
            break
        fi
    done
    if (( ! installed )); then echo 'Warning: incompatible or missing Phosh templates. Keeping stock panel.' >&2; fi
fi
[[ -n $bundle ]] || exit 0
log '*** INSTALL ELUTORIUM (1/4) PREPARE IMAGE ***'
sudo mkdir -p "$mountdir/var/lib/flatpak"
fp() { sudo env FLATPAK_SYSTEM_DIR="$mountdir/var/lib/flatpak" flatpak "$@"; }
case "$arch" in aarch64|x86_64) ;; *) exit 2 ;; esac
runtime=org.gnome.Platform/$arch/50
remote=flathub
url=https://dl.flathub.org/repo/flathub.flatpakrepo
app=io.elutorium.Browser/$arch/stable
log "*** INSTALL ELUTORIUM (2/4) $runtime ***"
if [[ -n ${ELUTORIUM_RUNTIME_BUNDLE:-} ]]; then
    fp install --system --noninteractive -y --bundle "$ELUTORIUM_RUNTIME_BUNDLE"
else
    fp remote-add --system --if-not-exists "$remote" "$url"
    fp install --system --noninteractive -y --arch="$arch" "$remote" "runtime/$runtime"
fi
fp info --system --arch="$arch" "runtime/$runtime" >/dev/null
log "*** INSTALL ELUTORIUM (3/4) BROWSER ($arch) ***"
fp install --system --noninteractive --no-deps --no-related -y --bundle "$bundle"
log '*** INSTALL ELUTORIUM (4/4) VERIFY INSTALLATION ***'
actual=$(fp info --system --arch="$arch" --show-runtime "app/$app")
[[ $actual == "$runtime" ]] || { echo "Wrong runtime: $actual" >&2; exit 1; }
fp info --system --arch="$arch" "$runtime" >/dev/null
[[ -e $mountdir/var/lib/flatpak/exports/share/applications/io.elutorium.Browser.desktop ]] || { echo 'Browser launcher missing' >&2; exit 1; }
appdir=$(fp info --system --show-location "app/$app")
rtdir=$(fp info --system --show-location "runtime/$runtime")
[[ $appdir == "$mountdir/var/lib/flatpak/"* && $rtdir == "$mountdir/var/lib/flatpak/"* ]] || exit 1
python3 "$dir/../browser/check_runtime.py" "$appdir/files" "$rtdir/files" "$arch"
sync -f "$mountdir"
log "Elutorium installation verified"
