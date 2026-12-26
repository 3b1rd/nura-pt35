"""Edit the FAT partition of a private image copy without mounting it."""
import hashlib
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile

SHA256 = "b86a6e34a54c86eacac8ab4a4a135b9217307b2cafa59b59fa5e70fd0605377e"
PROFILES = {"powersave": "arm_freq=1500\ntemp_limit=70",
            "balanced": "arm_freq=1800\ntemp_limit=80", "performance": ""}


def patch(image, overlay, profile):
    if hashlib.sha256(overlay.read_bytes()).hexdigest() != SHA256:
        raise ValueError("Unexpected Waveshare DTBO checksum")
    if not image.is_file():
        raise ValueError("Expected a regular image file")
    with image.open("rb") as stream:
        mbr = stream.read(512)
    if mbr[510:] != b"\x55\xaa" or mbr[450] not in (4, 6, 14):
        raise ValueError("Expected an MBR with FAT16 partition 1")
    start, size = struct.unpack_from("<II", mbr, 454)
    if not start or not size or (start + size) * 512 > image.stat().st_size:
        raise ValueError("Invalid partition bounds")
    drive = f"{image}@@{start * 512}"

    def copy(src, dest):
        subprocess.run(["mcopy", "-o", "-i", drive, src, dest], check=True)

    def listing(path):
        result = subprocess.run(["mdir", "-b", "-i", drive, path],
                                check=True, capture_output=True, text=True)
        return {Path(line).name.lower() for line in result.stdout.splitlines()}

    root = listing("::")
    required = {"usercfg.txt", "vmlinuz-rpi", "initramfs", "cmdline.txt",
                "bcm2712-rpi-5-b.dtb", "overlays"}
    if required - root:
        raise ValueError(f"Missing Pi boot files: {sorted(required - root)}")
    if "vc4-kms-v3d.dtbo" not in listing("::overlays/"):
        raise ValueError("Missing VC4 KMS overlay")

    with tempfile.TemporaryDirectory() as folder:
        def read(name):
            dest = Path(folder) / name
            copy("::" + name, dest)
            return dest.read_text()

        def write(name, content):
            src = Path(folder) / name
            src.write_text(content)
            copy(src, "::" + name)

        original = read("usercfg.txt")
        if re.search(r"(?m)^\s*dtoverlay=waveshare-35dpi-5b\b", original):
            raise ValueError("Already configured")
        config = read("config.txt") if "config.txt" in root else ""
        cmdline = read("cmdline.txt").strip()
        if not cmdline or "\n" in cmdline:
            raise ValueError("Expected a single kernel command line")
        mode = "video=HDMI-A-1:640x480@60"
        current = [arg for arg in cmdline.split() if arg.startswith("video=HDMI-A-1:")]
        if current and current != [mode]:
            raise ValueError(f"Conflicting HDMI0 modes: {current}")
        if not current:
            write("cmdline.txt", f"{cmdline} {mode}\n")
        if not re.search(r"(?im)^[ \t]*include[ \t]+usercfg\.txt[ \t]*(?:#.*)?$", config):
            write("config.txt", config.rstrip() + "\n[all]\ninclude usercfg.txt\n")

        # Keep the distribution's kernel settings but avoid overclocking the SD card.
        original = re.sub(r"(?m)^[ \t]*dtparam=sd_overclock=100[ \t]*$", "", original)
        extras = (Path(__file__).resolve().parents[2] / "hardware/pi5-boot.txt").read_text()
        write("usercfg.txt", original.rstrip() + "\n" + extras + PROFILES[profile] + "\n")
        copy(overlay, "::overlays/waveshare-35dpi-5b.dtbo")


if __name__ == "__main__":
    patch(Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3])
