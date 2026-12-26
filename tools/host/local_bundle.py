"""Resolve a trusted local Flatpak. Never guess between multiple versions."""
import re
import sys
from pathlib import Path


def select(folder, arch):
    if arch not in {"aarch64", "x86_64"}:
        raise ValueError("Invalid architecture")
    files = sorted(folder.glob(f"elutorium-*.{arch}.flatpak"))
    if not files:
        return ""
    if len(files) != 1:
        raise ValueError(f"Multiple {arch} builds in {folder}. Set ELUTORIUM_BUNDLE and ELUTORIUM_SHA256.")
    match = re.fullmatch(r"elutorium-(\d+\.\d+\.\d+)(?:-[A-Za-z0-9.-]+)?\." + arch + r"\.flatpak", files[0].name)
    if not match or tuple(map(int, match[1].split("."))) < (1, 2, 0):
        raise ValueError(f"Remove incompatible local bundle {files[0].name} or supply a GNOME 50 build")
    return files[0]


if __name__ == "__main__":
    try:
        print(select(Path(sys.argv[1]), sys.argv[2]))
    except (ValueError, OSError) as exc:
        sys.exit(str(exc))
