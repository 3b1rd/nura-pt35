#!/usr/bin/env bash
# Called before pmbootstrap. Never modify the published Flatpak.
set -euo pipefail
export LC_ALL=C.UTF-8
arch=$1
bundle=$2
work=$3
id=io.elutorium.Browser
case "$arch" in aarch64|x86_64) ;; *) exit 2 ;; esac
runtime=org.gnome.Platform/$arch/50
remote=flathub
url=https://dl.flathub.org/repo/flathub.flatpakrepo
command -v ostree >/dev/null || { echo "Install ostree on the build host" >&2; exit 1; }
cp --reflink=auto "$bundle" "$work/browser.flatpak"
bundle=$work/browser.flatpak
repo=$work/import
ostree --repo="$repo" init --mode=archive-z2
flatpak build-import-bundle "$repo" "$bundle"
ostree --repo="$repo" cat "app/$id/$arch/stable" /metadata > "$work/metadata"
if ! grep -Fxq "name=$id" "$work/metadata" || ! grep -Fxq "runtime=$runtime" "$work/metadata"; then
    echo "Expected $id with $runtime. Use a matching GNOME 50 Flatpak." >&2
    exit 1
fi
if [[ -n ${ELUTORIUM_RUNTIME_BUNDLE:-} ]]; then
    [[ -s $ELUTORIUM_RUNTIME_BUNDLE ]] || { echo "Missing offline runtime" >&2; exit 1; }
else
    echo "Checking runtime/$runtime on $remote"
    export FLATPAK_USER_DIR="$work/probe"
    flatpak remote-add --user --if-not-exists "$remote" "$url"
    flatpak remote-info --user --arch="$arch" "$remote" "runtime/$runtime" >/dev/null
fi
