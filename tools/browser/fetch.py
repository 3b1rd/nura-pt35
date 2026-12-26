"""Resolve a public Elutorium release and cache only a verified Flatpak."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

REPO = "3b1rd/Elutorium"
API = f"https://api.github.com/repos/{REPO}/releases"
SIGNER = "45B326388FD2708D9D1669C16CDB8FFD708C8D79"
CERT = "Elutorium-release-key.asc"
MANIFEST = "SHA256SUMS"
SIGNATURE = MANIFEST + ".asc"


def fetch(url, dest, limit):
    subprocess.run(["curl", "-q", "--fail", "--silent", "--show-error", "--location",
                    "--proto", "=https", "--proto-redir", "=https", "--retry", "2",
                    "--connect-timeout", "15", "--max-time", "600",
                    "--max-filesize", str(limit), "--output", str(dest), url], check=True)
    if not 0 < dest.stat().st_size <= limit:
        raise ValueError(f"Bad download size for {dest.name}")


def select(releases, arch):
    if arch not in ("aarch64", "x86_64"):
        raise ValueError("Unexpected target architecture")
    public = [r for r in releases if not r.get("draft") and r.get("published_at")]
    if not public:
        raise ValueError("No published Elutorium releases")
    release = max(public, key=lambda r: r["published_at"])
    tag = release["tag_name"]
    match = re.fullmatch(r"v?(\d+\.\d+\.\d+)(?:-[A-Za-z0-9.-]+)?", tag)
    if not match or tuple(map(int, match[1].split("."))) < (1, 2, 0):
        raise ValueError(f"Latest release {tag!r} cannot be used. Build 1.2.0 locally and set ELUTORIUM_RELEASE_DIR.")
    assets = {a["name"] for a in release["assets"] if a.get("state") == "uploaded"}
    names = {f"elutorium-{v}.{arch}.flatpak" for v in (match[1],tag.removeprefix('v'))}
    candidates = names & assets
    if len(candidates) != 1 or not {CERT, MANIFEST, SIGNATURE} <= assets:
        raise ValueError(f"Missing or ambiguous signed release assets for {tag} ({arch})")
    return tag, candidates.pop()


def check_status(status):
    signatures = []
    for line in status.splitlines():
        fields = line.split()
        if fields[:1] != ["[GNUPG:]"]:
            continue
        if fields[1] in {"BADSIG","ERRSIG","EXPKEYSIG","EXPSIG","REVKEYSIG","NO_PUBKEY"}:
            raise ValueError("Rejected GPG signature")
        if fields[1] == "VALIDSIG":
            signatures.append(fields[11] if len(fields) >= 12 else fields[2])
    if signatures != [SIGNER]:
        raise ValueError("Expected one valid signature from the pinned Elutorium primary key")


def verify(folder):
    home = folder / "gnupg"
    home.mkdir(mode=0o700)
    ring = home / "release.gpg"
    common = ["gpg", "--no-options", "--batch", "--homedir", str(home), "--no-autostart"]
    subprocess.run(common + ["--dearmor", "--output", str(ring), str(folder/CERT)], check=True)
    result = subprocess.run(common + ["--no-default-keyring", "--keyring", str(ring),
        "--no-auto-key-retrieve", "--status-fd=1", "--verify", str(folder/SIGNATURE),
        str(folder/MANIFEST)], stdout=subprocess.PIPE, text=True, check=True)
    check_status(result.stdout)


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024*1024), b""):
            h.update(chunk)
    return h.hexdigest()


def acquire(arch, cache):
    cache.mkdir(parents=True, exist_ok=True, mode=0o700)
    with tempfile.TemporaryDirectory(dir=cache) as temp:
        folder = Path(temp)
        index = folder/"releases.json"
        fetch(API+"?per_page=100", index, 16*1024**2)
        tag, name = select(json.loads(index.read_bytes()), arch)
        print(f"Elutorium {tag} ({arch})", file=sys.stderr)
        base = f"https://github.com/{REPO}/releases/download/{tag}/"
        for item in (CERT, MANIFEST, SIGNATURE):
            fetch(base+item, folder/item, 1024**2)
        verify(folder)
        lines = (folder/MANIFEST).read_text().splitlines()
        hashes = [line[:64].lower() for line in lines if
                  re.fullmatch(r"[a-fA-F0-9]{64} [ *]"+re.escape(name), line)]
        if len(hashes) != 1:
            raise ValueError(f"Expected one signed digest for {name}")
        expected = hashes[0]
        dest = cache / expected / name
        dest.parent.mkdir(exist_ok=True, mode=0o700)
        if dest.is_file() and not dest.is_symlink() and digest(dest) == expected:
            print("Verified cached Flatpak", file=sys.stderr)
        else:
            print(f"Downloading {name}", file=sys.stderr)
            fetch(base+name, folder/name, 1024**3)
            if digest(folder/name) != expected:
                raise ValueError("Flatpak SHA256 mismatch")
            (folder/name).replace(dest)
        return dest


if __name__ == "__main__":
    try:
        root = Path(os.environ.get("XDG_CACHE_HOME") or Path.home()/".cache")
        print(acquire(sys.argv[1], root.resolve()/"nura-pt35"/"elutorium"))
    except (OSError, ValueError, KeyError, IndexError, TypeError, subprocess.CalledProcessError) as exc:
        sys.exit(f"Elutorium release verification failed: {exc}")
