# Building Nura

## Build requirements and maintenance

Use Linux with loop devices, sudo, Bash, flock, Git 2.46+, Python 3.10+, internet access and at least 20 GiB free per build environment. The installer reads ID and ID_LIKE from /etc/os-release and selects DNF, apt-get or Pacman. Package names may vary on derivatives. Older distributions may need a newer Git. Run the scripts without sudo. They request privileges for individual operations.

The build pins pmbootstrap 3.13.1. Configuration and chroots are kept under `$XDG_DATA_HOME` or `~/.local/share`. The directories are nura-pt35-lite, nura-pt35, nura-pt35-vm-lite and nura-pt35-vm for Pi Lite, Pi Full, VM Lite and VM Full respectively. Use `deps` to install dependencies, `init` to repeat setup and `build` for subsequent builds. For example, run `./nura vm init` to reconfigure VM Lite.

To update VM Lite package definitions between builds, run the following command. Substitute the corresponding directory for other targets.

```bash
git -C "${XDG_DATA_HOME:-$HOME/.local/share}/nura-pt35-vm-lite/pmaports" pull --ff-only
```

If edge requires a newer pmbootstrap, update both its tag and pinned commit in the build script.

## Build for Raspberry Pi 5

```bash
./nura --dry-run
./nura build balanced --elutorium
```

Choose **edge → raspberry → pi5**, accept the downstream warning with `y`, then choose **phosh → systemd**. Keep the suggested paths. Both Pi editions target the [PocketTerm35](https://www.waveshare.com/pocketterm35.htm) panel on **HDMI0** (Linux connector `HDMI-A-1`). The pt35-pi-display package requests 640×480 at 60 Hz through KMS and sets Phoc to landscape at scale 0.75. The second HDMI port keeps its own settings. The VM's XGA preset for Virtual-1 does not apply to the Pi.

The builder verifies the SHA-256 digest of the [Waveshare touchscreen overlay](https://files.waveshare.com/wiki/common/3.5HDMI_E_DTBO.zip), checks the boot partition for Pi 5 files and ensures config.txt includes usercfg.txt. It drops the upstream SD card overclock and preserves the existing kernel command line. A conflicting HDMI0 mode stops the build. Only the private image copy is patched.

| Command | Result |
| --- | --- |
| `./nura build powersave` | Lite with a 1500 MHz CPU setting |
| `./nura build balanced` | Default Lite with an 1800 MHz setting |
| `./nura all performance full` | Standard apps with stock Nura clocks |

## Output

Pi builds publish `images/nura-latest.img`. VM builds publish `images/nura-vm-latest.img`. These links change only after successful finalization. Each dated image remains available. A failed build can leave an older link, so use the path printed after DONE when flashing.

The builder rechecks cached display data before use. The project keeps the R7 state and cache directories, so a fresh ZIP can reuse a previous setup. Keep any older images and VM disks you need in place. The VM instructions are in [VM.md](VM.md).

## Elutorium browser

Run from the Nura directory. The browser remains opt-in.

```bash
./nura build balanced --elutorium
# For the x86_64 VM
./nura vm build --elutorium
```

With no local override, Nura selects the most recently published public release from [3b1rd/Elutorium](https://github.com/3b1rd/Elutorium/releases), including pre-releases. It considers the first 100 releases returned by GitHub. Both targets require version 1.2.0 or later and GNOME Platform 50 from Flathub. Use the deps action for missing host tools.

The downloader checks SHA256SUMS.asc against SHA256SUMS using the release certificate in a temporary GnuPG home. It requires the pinned primary fingerprint `45B326388FD2708D9D1669C16CDB8FFD708C8D79` and verifies the exact target Flatpak digest. A missing asset, invalid signature or incompatible runtime stops preparation before pmbootstrap. The cache under `$XDG_CACHE_HOME/nura-pt35/elutorium` (default `~/.cache/nura-pt35/elutorium`) reuses Flatpaks by SHA256. Each build fetches current release metadata and signatures and rechecks the cached file. Offline fallback is explicit.

For a trusted local build, choose one of the following in priority order. Local files use the supplied checksum and skip GitHub and release signature checks.

- Set ELUTORIUM_BUNDLE to an absolute path and ELUTORIUM_SHA256 to its trusted digest.
- Set ELUTORIUM_RELEASE_DIR to the build/release directory or build/FLATPAKS for a Flatpak-only build.
- Place a compatible Flatpak and matching SHA256SUMS in bundles/. Remove the local Flatpak to resume automatic downloads.

Set ELUTORIUM_RUNTIME_BUNDLE to a matching local GNOME runtime if needed. Other image build steps may still need the network.

After a failed browser installation run `./nura resume balanced --elutorium` with the same edition. This requires an existing browser-sized pmbootstrap image and a stopped pmbootstrap session. Only a copy is modified. Use build if no matching image exists.

## Flatpak applications

Both editions request GNOME Software, its Flatpak plugin and the Flathub remote shipped by postmarketos-base-ui-flatpak. Connect to the network and open Software. Allow time for the initial catalog download. Check `flatpak remotes --show-details` and `flatpak remote-ls flathub --app` if the catalog is empty. The first application may download a large runtime. Lite memory measurements from earlier images exclude the store.

Local directories must contain just one matching build per architecture. If you have several, select one explicitly with `ELUTORIUM_BUNDLE` and `ELUTORIUM_SHA256`. Offline runtime bundles must come from a trusted source. Both architectures check the browser's ELF machine type and selected ABI versions after installation.

## Troubleshooting

| Symptom | Next step |
| --- | --- |
| Missing host tools | Run `./nura doctor --elutorium` or `./nura vm doctor --elutorium`, then the corresponding `deps` command. |
| APK failed during a local port or rootfs installation | Run `./nura logs` or `./nura vm logs` before retrying. For Pi Full use `./nura logs balanced full`. |
| An edge mirror has incomplete packages | Retain the package names and versions. Wait for a consistent index and rerun `build`. Each build calls `pmbootstrap update`. |
| Failure after pmbootstrap completed and shut down | Retry `./nura resume balanced --elutorium` with the original target, edition and browser choice. A changed or missing base requires `build`. |
| Phosh template warning | The stock panel is retained. Use `--stock-panel` to skip customization. |

A Phosh rootfs still needs a compatible set of runtime packages. R8 removes its build-time installation from the appearance port. The final lines listing packages that depend on Python are insufficient to identify an APK conflict. Look for the first unsatisfied constraint or missing package in the reported block.

## Offline checks

Run `./nura test` as a regular user. The suite stages local packages, simulates Pi and VM build flows, checks failure recovery, exercises release selection and runs a one-sample memory probe. Give it a verified `waveshare-35dpi-5b.dtbo` as its only argument to include FAT image tests with mtools. Set `PHOSH_BINARY` to test resources from a local Phosh binary. The default suite uses test doubles for pmbootstrap, Flatpak and QEMU.
