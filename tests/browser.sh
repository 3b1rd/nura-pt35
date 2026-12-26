#!/usr/bin/env bash
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$(dirname "$0")/.."
mkdir "$tmp/bin"
export PATH="$tmp/bin:$PATH"
unset ELUTORIUM_RUNTIME_BUNDLE
cat > "$tmp/bin/ostree" <<'STUB'
#!/usr/bin/env bash
set -eu
if [[ $2 == cat ]]; then
    [[ $3 == "app/io.elutorium.Browser/$cpu/stable" ]]
    echo name=io.elutorium.Browser
    echo "runtime=org.gnome.Platform/$cpu/$branch"
fi
STUB
cat > "$tmp/bin/flatpak" <<'STUB'
#!/usr/bin/env bash
set -eu
case $1 in
    remote-add) [[ $* == *flathub* ]] ;;
    remote-info) [[ $* == *runtime/org.gnome.Platform/$cpu/50 ]] ;;
    build-import-bundle) test -f "$3" ;;
    *) exit 1 ;;
esac
STUB
chmod +x "$tmp/bin/"*
echo original > "$tmp/input"
for cpu in x86_64 aarch64; do
    export cpu branch=50
    work="$tmp/test $cpu"
    mkdir "$work"
    tools/browser/prepare.sh "$cpu" "$tmp/input" "$work"
    cmp "$tmp/input" "$work/browser.flatpak"
    export branch=49
    mkdir "$work.bad"
    if tools/browser/prepare.sh "$cpu" "$tmp/input" "$work.bad" 2>/dev/null; then exit 1; fi
done
echo "Both runtime simulations passed"
