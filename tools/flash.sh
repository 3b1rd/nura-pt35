#!/usr/bin/env bash
set -euo pipefail
die() { echo "$*" >&2; exit 1; }
dry=0
if [[ ${1:-} == --dry-run ]]; then dry=1; shift; fi
[[ $# == 2 ]] || die "Usage: $0 [--dry-run] image.img /dev/nvme0n1"
img=$(realpath -e "$1")
dev=$(realpath -e "$2")
[[ -f $img && -s $img && -b $dev && $dev =~ ^/dev/nvme[0-9]+n[0-9]+$ ]] || die "Expected image and whole NVMe disk"
[[ ${img##*/} != nura-vm-* ]] || die 'Refusing to flash a VM image'
offset=$(python3 - "$img" <<'PYTHON'
import struct, sys, os
with open(sys.argv[1], 'rb') as src:
    mbr = src.read(512)
if mbr[510:] != b'\x55\xaa' or mbr[450] not in (4, 6, 14):
    sys.exit('Expected a Pi MBR with FAT16 boot partition')
start, size = struct.unpack_from('<II', mbr, 454)
if not start or not size or (start+size)*512 > os.stat(sys.argv[1]).st_size:
    sys.exit('Invalid boot partition bounds')
print(start*512)
PYTHON
)
mdir -i "$img@@$offset" ::bcm2712-rpi-5-b.dtb >/dev/null || die 'Missing Pi 5 boot partition'
identity() {
    lsblk -bdn -o MAJ:MIN,SIZE,MODEL,SERIAL,RO "$dev"
    stat -c '%d %i %s %y' "$img"
}
before=$(identity)
check_disk() {
    [[ $(lsblk -dnro RO "$dev") == 0 ]] || die 'Read-only disk'
    [[ $(identity) == "$before" ]] || die 'Disk or image changed'

    local mounts types bytes
    mounts=$(lsblk -nr -o MOUNTPOINTS "$dev")
    types=$(lsblk -nr -o TYPE "$dev")
    bytes=$(lsblk -bdn -o SIZE "$dev")
    [[ -z ${mounts//[[:space:]]/} ]] || die 'Mounted disk or active swap'
    [[ $types =~ ^disk([[:space:]]+part)*$ ]] || die 'Active storage stack'
    (( bytes >= $(stat -c %s "$img") )) || die 'Disk too small'
}
check_disk
lsblk -o NAME,SIZE,MODEL,SERIAL,MOUNTPOINTS "$dev"
if ((dry)); then echo 'Checks passed. No data written.'; exit; fi
echo "Erase $dev with $img? Type ERASE $dev"
read -r answer
[[ $answer == "ERASE $dev" ]] || die 'Cancelled'
sudo -v
check_disk
sudo dd if="$img" of="$dev" bs=4M conv=fsync status=progress
sudo cmp -n "$(stat -c %s "$img")" "$img" "$dev" || die 'Read-back verification failed'
echo 'Flash verified'
