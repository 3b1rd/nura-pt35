#!/bin/sh
# Apply the shared wallpaper to the current account without root.
set -eu
[ "$(id -u)" != 0 ] || { echo 'Run as the desktop user' >&2; exit 1; }
[ "$#" -le 1 ] || { echo "Usage: $0 [apply|reset]" >&2; exit 2; }
command -v gsettings >/dev/null || { echo 'Missing gsettings' >&2; exit 1; }
asset=$(cd "$(dirname "$0")/../ports/pt35-appearance" && pwd)/dusk.svg
dest="${XDG_DATA_HOME:-$HOME/.local/share}/backgrounds/pt35"
case ${1:-apply} in
    apply)
        command -v gio >/dev/null || { echo 'Missing gio' >&2; exit 1; }
        mkdir -p "$dest"
        cp "$asset" "$dest/dusk.svg"
        uri=$(LC_ALL=C gio info "$dest/dusk.svg" | LC_ALL=C awk '/^uri: / {print $2; exit}')
        case $uri in file://*) ;; *) echo 'Cannot determine wallpaper URI' >&2; exit 1 ;; esac
        for schema in org.gnome.desktop.background org.gnome.desktop.screensaver; do
            gsettings set "$schema" picture-uri "$uri"
            gsettings set "$schema" picture-options zoom
        done
        gsettings set org.gnome.desktop.background picture-uri-dark "$uri"
        ;;
    reset)
        for schema in org.gnome.desktop.background org.gnome.desktop.screensaver; do
            gsettings reset "$schema" picture-uri
            gsettings reset "$schema" picture-options
        done
        gsettings reset org.gnome.desktop.background picture-uri-dark
        ;;
    *) echo "Usage: $0 [apply|reset]" >&2; exit 1 ;;
esac
