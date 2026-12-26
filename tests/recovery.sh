#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
[[ $(./scripts/00-run-all.sh --dry-run) == "$(./nura --dry-run)" ]]
if sh ports/pt35-lite/ram-test 00 2>/dev/null; then exit 1; fi
sh ports/pt35-lite/ram-test 1 | awk -F, 'NF!=11 {exit 1} END{if(NR!=2) exit 1}'
export XDG_DATA_HOME=$tmp/data
log=$XDG_DATA_HOME/nura-pt35-lite/work/log.txt
mkdir -p "$(dirname "$log")"
{
    echo 'ERROR: unable to select packages:'
    echo '  python3 (no such package):'
    for ((i=0;i<200;i++)); do echo '      example[python3~3.15]'; done
    echo '(198767) [21:30:42] ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^'
    echo 'Traceback'
} > "$log"
report=$(./nura logs)
[[ $report == *'python3 (no such package)'* && $report != *Traceback* ]]
echo 'Log recovery and memory sampler OK'
mkdir "$tmp/bin" "$tmp/firmware"
export OVMF_DIR="$tmp/firmware" PATH="$tmp/bin:$PATH" TRACE=$tmp/trace
echo code > "$OVMF_DIR/OVMF_CODE.fd"
echo vars > "$OVMF_DIR/OVMF_VARS.fd"
img="$tmp/a VM.img"
echo raw > "$img"
cat > "$tmp/bin/qemu-img" <<'STUB'
#!/usr/bin/env bash
case $1 in
    create) echo "$8" > "$9" ;;
    info) python3 -c 'import json,sys; print(json.dumps({"format":"qcow2","backing-filename":open(sys.argv[1]).read().strip()}))' "$3" ;;
    *) exit 1 ;;
esac
STUB
cat > "$tmp/bin/qemu-system-x86_64" <<'STUB'
#!/bin/sh
echo "$PWD" > "$TRACE"
echo "$*" >> "$TRACE"
STUB
chmod +x "$tmp/bin/"*
./nura run --image "$img" --offline --headless
grep -q -- '-nic none -serial mon:stdio' "$TRACE"
echo replaced > "$img"
if ./nura run --image "$img" 2>/dev/null; then exit 1; fi
./nura run --image "$img" --snapshot --tcg
[[ ! -e $(head -1 "$TRACE") && -s $img.vm/disk.qcow2 ]]
echo 'VM state and snapshot cleanup OK'
# Exercise the complete two-template extraction path and incompatible layout fallback.
cat > "$tmp/bin/gresource" <<'STUB'
#!/bin/sh
case "$3" in
    */top-panel.ui) echo '<interface><child><object class="PhoshBatteryInfo" id="batteryinfo"/></child></interface>' ;;
    */quick-settings.ui)
        if [ -n "${BAD_LAYOUT:-}" ]; then echo '<interface/>'; else
            echo '<interface><child><object><signal handler="on_battery_clicked"/></object></child></interface>'
        fi ;;
    *) exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/gresource"
python3 -B tools/image/phosh_panel.py "$img" "$tmp/panel"
[[ $(find "$tmp/panel" -type f | wc -l) == 5 ]]
if BAD_LAYOUT=1 python3 -B tools/image/phosh_panel.py "$img" "$tmp/bad-panel" 2>/dev/null; then exit 1; fi
[[ ! -e $tmp/bad-panel ]]
echo 'Incompatible templates leave no partial overrides'
