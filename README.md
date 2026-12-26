# Nura · PocketTerm35

Phosh on Nura edge for the Raspberry Pi 5 and a matching x86_64 desktop in QEMU.

[Build](docs/BUILD.md) · [Device](docs/DEVICE.md) · [VM](docs/VM.md) · [R8.0 changes](RELEASE.md)

## PocketTerm35

From the extracted directory, run as a regular Linux user.

```bash
./nura build balanced --elutorium
```

Choose **edge → raspberry → pi5 → phosh → systemd** during initial setup. The finished image is linked at `images/nura-latest.img`. See [display setup and flashing](docs/DEVICE.md).

## Virtual machine

```bash
./nura vm build --elutorium
./nura run --snapshot
```

Choose **edge → generic → x86_64 → stable kernel → phosh → systemd**. Omit `--snapshot` to keep guest changes.

Both targets default to Lite. Omit `--elutorium` for a build without the bundled browser. Use `./nura help` for commands and `./nura logs` or `./nura vm logs` for build errors.

Maintained by [3b1rd](https://github.com/3b1rd) · [Credits](AUTHORS)
