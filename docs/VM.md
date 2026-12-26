# Virtual machine

On Fedora, Debian, Ubuntu or Arch Linux, run these commands from the project directory as a regular user. The first command only prints the plan. The second installs host dependencies and builds the image. QEMU runs directly without a libvirt service.

```bash
./nura vm --dry-run
./nura vm build
./nura run --ram 1024
```

At the first pmbootstrap prompt, keep the suggested work and pmaports directories. Choose **edge → generic → x86_64 → stable kernel → phosh → systemd**. Keep extra packages at `none` for Lite. Answer no to rebuilding outdated packages if you want to use available binaries. The default account is `pmos`. Set your password when prompted.

The launcher boots `images/nura-vm-latest.img` via OVMF. It defaults to 1024 MiB RAM, four vCPUs, a VirtIO display requesting 1024×768, a relative USB mouse and user-mode networking. There is no memory balloon. Both VM editions install a Phoc override for Virtual-1 at 1024×768, scale 1, with normal rotation. Pi builds use a separate HDMI profile. KVM is selected when the current user can access /dev/kvm on x86-64. Otherwise QEMU uses slower software emulation. Use `--tcg` if nested virtualization is unavailable. Set `OVMF_DIR` if your firmware files live outside the standard paths.

```bash
./nura run --ram 768 --snapshot
./nura run --ram 512 --cpus 2 --snapshot
./nura run --image /path/to/older-x86_64.img --ram 1024
./nura vm full
```

A 512 MiB guest may run out of memory during boot. The launcher leaves the raw image intact and saves writes in a sparse QCOW2 disk of at least 16 GiB next to the resolved image, in a directory ending in `.img.vm`. Keep the original raw file in place. Each new build gets its own disk. The guest controls filesystem expansion. Check available space with `df -h /`. Use `--snapshot` for a fresh temporary disk that is discarded on exit. Shut down from the guest before closing QEMU. The terminal provides the QEMU monitor, where `system_powerdown` requests a clean shutdown. Use `--headless` for the serial console and monitor. Switch with Ctrl+A then C. Silence is possible if the guest does not log to serial.

## Persistent or disposable

```bash
./nura vm doctor
./nura run --offline --snapshot
./nura run --tcg --headless
./nura run --tablet --dry-run
```

The x86_64 VM uses KVM when accessible and falls back to TCG. Use `./nura vm deps` if QEMU or OVMF is missing. Set `OVMF_DIR` to select another matching code and variables pair.

Each persistent session locks its own state directory. R8 checks the backing path and records file metadata on first launch. Replacing the base image or changing the UEFI variable store size blocks reuse. Older overlays have no original metadata, so keep their original raw files. To recover, restore the original files together or launch a temporary guest with `--snapshot`. Never delete an overlay containing work you need.

`--offline` removes the virtual NIC. The default uses user networking. The VM tests the desktop and x86_64 packages. Use the Pi for touch, firmware and ARM64 tests.

### Pointer and touch mapping

Use `./nura run --virgl` and click inside the window to grab the mouse. Move the guest cursor onto a target before clicking. Ctrl+Alt+G releases the grab. The VM exposes a USB keyboard and one USB pointer with PS/2 disabled. Relative USB input avoids mapping host window coordinates to guest pixels. GTK uses scale 1 and prefers XWayland when available in a Wayland session. Set `GDK_BACKEND=wayland` to test native Wayland. Use `--tablet` for absolute coordinates. Keep Zoom to Fit off.

### Moving black bands or portrait mode in a VM

The VM uses a native 1024×768 mode at scale 1 to avoid fractional resampling. The Pi still uses 640×480 at scale 0.75 (about 853×640 logical pixels). The VM window is larger and the number of pixels drawn differs, so compare memory measurements with care.

To update an existing VM without rebuilding, run these commands **inside the guest** using a persistent disk. They replace the project profile. Merge the Virtual-1 section manually if you have customized other outputs.

```sh
sudo cp -n /etc/phosh/phoc.ini /etc/phosh/phoc.ini.pre-native
sudo tee /etc/phosh/phoc.ini >/dev/null <<'EOF'
[output:Virtual-1]
modeline = 65.00 1024 1048 1184 1344 768 771 777 806 -hsync -vsync
mode = 1024x768
scale = 1
rotate = normal
EOF
sudo poweroff
```

On the host, keep the existing disk and run `./nura run`. In QEMU, disable Zoom to Fit while testing. To roll back, restore /etc/phosh/phoc.ini.pre-native and restart the guest.

If bands persist, shut down the guest between tests. Use the same image and persistent disk. These flags only affect the VM.

- `./nura run --sdl` uses SDL with software rendering on the host. On Fedora install `sudo dnf install qemu-ui-sdl` first. The guest still uses VirtIO.
- `./nura run --virgl` tests accelerated VirtIO with GTK and OpenGL. This requires host GPU access, a working GTK GL context and QEMU's virtio-vga-gl module. Check support with `qemu-system-x86_64 -device virtio-vga-gl,help`. Omit the flag if unsupported.
- Running without either option restores the default display. Do not select standard VGA or QXL for this guest without checking kernel support.

For a diagnostic capture, run `screendump /tmp/pt35.ppm` in the host terminal at the QEMU monitor prompt while the bands are visible. Compare the saved framebuffer with the window. A clean capture during visible distortion suggests checking host display scaling or the GTK backend. As a separate test, launch with `GDK_RENDERING=image GDK_GL=disable ./nura run` on a GTK3 host.
