#!/usr/bin/env bash
set -euo pipefail
die() { echo "$*" >&2; exit 1; }
base=$(cd "$(dirname "$0")/.." && pwd)
image=$base/images/nura-vm-latest.img
ram=1024
cpus=4
dry=0
offline=0
snapshot=0
display=gtk,zoom-to-fit=off
pointer=mouse
input_args=(-device usb-mouse)
gpu=virtio-vga
virgl=0
sdl=0
accel=tcg
cpu=max
if [[ $(uname -m) == x86_64 && -r /dev/kvm && -w /dev/kvm ]]; then
    accel=kvm
    cpu=host
fi
while (($#)); do
    case $1 in
        --ram|--cpus|--image)
            (($# >= 2)) || die "Missing value for $1"
            case $1 in
                --ram) ram=$2 ;;
                --cpus) cpus=$2 ;;
                --image) image=$2 ;;
            esac
            shift ;;
        --mouse) pointer=mouse; input_args=(-device usb-mouse) ;;
        --tablet) pointer=tablet; input_args=(-device usb-tablet) ;;
        --offline) offline=1 ;;
        --snapshot) snapshot=1 ;;
        --tcg) accel=tcg; cpu=max ;;
        --sdl) sdl=1 ;;
        --virgl) virgl=1 ;;
        --headless) display=none ;;
        --dry-run) dry=1 ;;
        -h|--help)
            echo "$0 [--ram MiB] [--cpus N] [--image RAW] [--tablet | --mouse] [--snapshot] [--offline] [--tcg] [--headless | --sdl | --virgl] [--dry-run]"
            exit ;;
        *) die "Unknown option: $1" ;;
    esac
    shift
done
[[ $ram =~ ^[1-9][0-9]{2,4}$ ]] && ((ram >= 256 && ram <= 65536)) || die 'RAM must be 256..65536 MiB'
[[ $cpus =~ ^[1-9][0-9]?$ ]] && ((cpus <= 64)) || die 'CPU count must be 1..64'
if ((sdl || virgl)); then
    [[ $display != none ]] && ((sdl + virgl == 1)) || die 'Choose one of --sdl, --virgl or --headless'
    if ((sdl)); then
        display=sdl,gl=off
        export SDL_RENDER_DRIVER=software
    else
        display=gtk,gl=on,zoom-to-fit=off
        gpu=virtio-vga-gl
    fi
fi
# Keep GTK host scaling out of pointer translation. XWayland supports
# relative pointer grabs even on hosts with fractional desktop scaling.
if [[ $display == gtk* ]]; then
    export GDK_SCALE=1 GDK_DPI_SCALE=1
    if [[ -n ${DISPLAY:-} && -n ${WAYLAND_DISPLAY:-} && -z ${GDK_BACKEND:-} ]]; then
        export GDK_BACKEND=x11,wayland
    fi
fi
if ((dry)); then
    echo "$image | $ram MiB | $cpus vCPUs | $accel | UEFI | $gpu 1024x768 | $display | pointer=$pointer (${input_args[1]}) | snapshot=$snapshot | offline=$offline"
    exit
fi
[[ -f $image && -s $image ]] || die 'Missing x86_64 image. Run ./nura vm build first.'
image=$(realpath -e -- "$image")
[[ ${image##*/} != nura-pi-* && $image != *.qcow2 ]] || die 'Use a raw x86_64 VM image'

for tool in qemu-system-x86_64 qemu-img; do
    command -v "$tool" >/dev/null || die "Missing $tool. Run ./nura vm deps"
done
code=
for dir in "${OVMF_DIR:-/usr/share/edk2/ovmf}" /usr/share/OVMF /usr/share/edk2/x64 /usr/share/edk2-ovmf/x64 /usr/share/edk2/ovmf; do
    for suffix in _4M .4m ''; do
        if [[ -s $dir/OVMF_CODE$suffix.fd && -s $dir/OVMF_VARS$suffix.fd ]]; then
            code=$(realpath "$dir/OVMF_CODE$suffix.fd")
            vars=$dir/OVMF_VARS$suffix.fd
            break 2
        fi
    done
done
[[ -n $code ]] || die 'Install OVMF or set OVMF_DIR to the directory containing OVMF_CODE and OVMF_VARS files.'
umask 077
if ((snapshot)); then
    state=$(mktemp -d)
    trap 'rm -rf -- "$state"' EXIT
else
    state=$image.vm
    [[ ! -L $state ]] || die 'Refusing a symlinked VM state directory'
    mkdir -p "$state"
fi
for entry in lock base.id base.tmp vars.fd new.fd disk.qcow2 new.qcow2; do
    [[ ! -L $state/$entry ]] || die "Unexpected VM state symlink: $entry"
done
exec 8>"$state/lock"
flock -n 8 || die 'This VM is already running'
identity=$(stat -c '%d %i %s %y' "$image")
if [[ -f $state/base.id && $(cat "$state/base.id") != "$identity" ]]; then
    die 'Base image changed. Keep the old .vm directory with its original image or use --snapshot.'
fi
if [[ -e $state/vars.fd ]]; then
    [[ -s $state/vars.fd && $(stat -c %s "$state/vars.fd") == $(stat -Lc %s "$vars") ]] ||
        die 'UEFI variable store has a different size. Select the original OVMF_DIR or use --snapshot.'
fi
if [[ ! -f $state/disk.qcow2 ]]; then
    size=$(stat -c %s "$image")
    if ((size < 17179869184)); then size=17179869184; fi
    qemu-img create -q -f qcow2 -F raw -b "$image" "$state/new.qcow2" "$size"
    mv -T "$state/new.qcow2" "$state/disk.qcow2"
fi
qemu-img info --output=json "$state/disk.qcow2" | python3 -c '
import json, os, sys
disk = json.load(sys.stdin)
path = disk.get("full-backing-filename") or disk.get("backing-filename")
if (disk.get("format") != "qcow2" or not path or
    disk.get("backing-filename-format", "raw") != "raw" or
    not os.path.samefile(path, sys.argv[1])):
    sys.exit("Unexpected overlay or backing file. Use --snapshot for a fresh VM.")
' "$image"
if [[ ! -e $state/vars.fd ]]; then
    cp "$vars" "$state/new.fd"
    mv -T "$state/new.fd" "$state/vars.fd"
fi
printf '%s\n' "$identity" > "$state/base.tmp"
mv -T "$state/base.tmp" "$state/base.id"
network=(-netdev user,id=net0 -device virtio-net-pci,netdev=net0,romfile=)
if ((offline)); then network=(-nic none); fi
console=(-monitor stdio)
if [[ $display == none ]]; then console=(-serial mon:stdio); fi
cd "$state"
echo "Starting Nura with $ram MiB and $cpus vCPUs ($accel, $gpu, $display, $pointer)"
qemu-system-x86_64 -name Nura-Phosh -machine q35,i8042=off -accel "$accel" -cpu "$cpu" \
    -m "$ram" -smp "$cpus" -display "$display" -vga none \
    -drive "if=pflash,unit=0,format=raw,readonly=on,file=${code//,/,,}" \
    -drive if=pflash,unit=1,format=raw,file=vars.fd \
    -drive file=disk.qcow2,format=qcow2,if=ide,index=0 \
    -device "$gpu,xres=1024,yres=768" -device qemu-xhci -device usb-kbd "${input_args[@]}" \
    "${network[@]}" "${console[@]}"
