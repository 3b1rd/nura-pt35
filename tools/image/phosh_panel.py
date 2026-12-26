"""Customize the two GTK templates shipped by the target Phosh package."""
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path


def customize(name, data):
    root = ET.fromstring(data)
    if name == "top-panel":
        # The C class binds this template child. Keep it but never show it.
        icon = root.find(".//object[@class='PhoshBatteryInfo'][@id='batteryinfo']")
        if icon is None:
            raise ValueError("Unknown Phosh battery indicator layout")
        # Keep the bound object alive even if Phosh makes it visible again.
        slot = next(
            c for c in root.iter("child") if c.find("object") is icon)
        slot.remove(icon)
        box = ET.SubElement(slot, "object", {"class": "GtkBox", "id": "pt35_hidden"})
        ET.SubElement(box, "property", name="visible").text = "0"
        ET.SubElement(box, "property", name="no-show-all").text = "1"
        ET.SubElement(box, "child").append(icon)
        for key, value in (("visible", "0"), ("no-show-all", "1")):
            prop = icon.find(f"property[@name='{key}']")
            if prop is None:
                prop = ET.SubElement(icon, "property", name=key)
            prop.text = value
    else:
        tiles = [child for child in root.iter("child")
                 if child.find("./object/signal[@handler='on_battery_clicked']") is not None]
        if len(tiles) != 1:
            raise ValueError("Unknown Phosh battery tile layout")
        parents = {child: parent for parent in root.iter() for child in parent}
        parents[tiles[0]].remove(tiles[0])
    return ET.tostring(root, encoding="utf-8")


def stage(dest, templates):
    ui = "usr/share/pt35/panel"
    env = f"G_RESOURCE_OVERLAYS=/mobi/phosh/ui=/{ui}\n"
    unit = f'[Service]\nEnvironment="{env.strip()}"\n'
    files = {
        f"{ui}/{name}.ui": templates[name]
        for name in ("top-panel", "quick-settings")
    }
    files["usr/lib/environment.d/91-pt35-panel.conf"] = env.encode()
    for service in ("system/greetd", "user/mobi.phosh.Shell"):
        files[f"etc/systemd/{service}.service.d/91-pt35-panel.conf"] = unit.encode()
    for path, content in files.items():
        out = dest / path
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_bytes(content)


def extract(binary):
    def read(source):
        templates = {}
        for name in ("top-panel", "quick-settings"):
            path = f"/mobi/phosh/ui/{name}.ui"
            data = subprocess.check_output(["gresource", "extract", source, path],
                                           stderr=subprocess.PIPE)
            if not data.strip():
                raise ValueError(f"Empty resource {path}")
            templates[name] = customize(name, data)
        return templates

    try:
        return read(binary)
    except subprocess.CalledProcessError:
        # Some host builds of gresource cannot inspect foreign ELF files.
        with tempfile.TemporaryDirectory() as tmp:
            bundle = Path(tmp) / "phosh.gresource"
            subprocess.run(["objcopy", "-I", "elf64-little", "-O", "binary",
                            "-j", ".gresource.phosh", binary, bundle], check=True)
            return read(bundle)


if __name__ == "__main__":
    binary, dest = map(Path, sys.argv[1:])
    try:
        stage(dest, extract(binary))
    except (OSError, ValueError, ET.ParseError, subprocess.SubprocessError, StopIteration) as error:
        sys.exit(f"Panel skipped: {error}")
