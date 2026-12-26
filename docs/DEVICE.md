# PocketTerm35 and desktop

## Verify the Pi display

Run these commands on the Pi after booting the new image.

```sh
cat /proc/cmdline
for f in /sys/class/drm/card*-HDMI-A-*/status; do
    echo "$f $(cat "$f")"
done
cat /etc/phosh/phoc.ini
```

Look for `video=HDMI-A-1:640x480@60` and a connected HDMI-A-1. If your panel uses HDMI1 instead, change HDMI-A-1 to HDMI-A-2 in /etc/phosh/phoc.ini, /usr/lib/kernel-cmdline.d/60-pt35.conf and /boot/cmdline.txt before rebooting. Keep cmdline.txt on one line. Package upgrades may replace files under /usr/lib. Verify physical HDMI and touch on the target device.

Pi images use a udev rule to map Goodix capacitive touchscreens to HDMI-A-1 via WL_OUTPUT. Keep the identity calibration unless measurements show a physical offset. Phoc uses explicit GNOME touchscreen mappings before the udev hint. If the panel uses HDMI1, also change the output in /usr/lib/udev/rules.d/99-pt35-touch.rules and reboot.

## Write the image

Use a suitable power supply. The build never writes to a physical disk. Select `images/nura-latest.img` in Raspberry Pi Imager for microSD. For NVMe, check the device model and serial number and unmount its partitions first. **The last command erases the entire selected disk after confirmation.** Replace the example path with your target.

```bash
lsblk -o NAME,SIZE,MODEL,SERIAL,MOUNTPOINTS
./nura flash --dry-run images/nura-latest.img /dev/nvme1n1
./nura flash images/nura-latest.img /dev/nvme1n1
```

The NVMe helper checks the Pi boot partition, disk identity, size, mount state and active storage mappings. After writing, it compares the image against the disk over the full image length. Keep the drive connected until verification finishes.

## Panel

The builder reads both templates from the installed Phosh binary without running it. Compatible layouts hide the battery widget and its quick setting. Unknown layouts fall back to the original panel. Use `--stock-panel` if you rely on the battery indicator. A Phosh update can invalidate existing overrides. To return to the stock panel on an R8 installation, remove only the following generated files **inside the guest or on the Pi** and reboot.

```sh
sudo rm -f /usr/lib/environment.d/91-pt35-panel.conf \
  /etc/systemd/system/greetd.service.d/91-pt35-panel.conf \
  /etc/systemd/user/mobi.phosh.Shell.service.d/91-pt35-panel.conf
```

The Malcontent launcher is hidden by a desktop override. Existing policies remain in effect.

### Shared appearance

Lite and Full use the same Phoc display profile for the Phrog greeter and Phosh session. A static 4:3 wallpaper is shared by the desktop, dark mode and lock screen. Existing user preferences take precedence over package defaults.

On a running installation, unpack the project **inside the guest or on the Pi**. Run `./nura wallpaper` from the project directory as your desktop user. It replaces the current account's wallpaper choices. Use `./nura wallpaper reset` to return to the installed system defaults. This does not change the pre-login greeter. For the complete configuration, rebuild the image.

## Measure memory

Inside a Lite guest or on the Pi, open Console and run the following command after the desktop settles.

```sh
ram-test 60 > idle.csv
```

Repeat with the editor open and save to another file. Keep the same terminal open for both tests. The sampler reads /proc roughly once a second. It reports total and available RAM, used RAM calculated as MemTotal minus MemAvailable, swap usage, physical zram usage, process PSS and the cumulative OOM kill count. Compare the first and last OOM values. NA means the process is absent or access is restricted. Avoid adding zram usage to used RAM because it is already included. The VM tests the desktop workload. ARM64 drivers, graphics memory and board-specific behavior require a real Pi.

## What Lite changes

Lite uses `--no-recommends` and explicitly adds Console, Text Editor, sudo-rs, fonts and localization. Calls, Chatty, Contacts, eSIM tools, voicemail, Phosh Tour, Firefox ESR, Maps, Calendar and CUPS are omitted from the requested set. Other dependencies can still pull them in. Install more apps with APK, for example `sudo apk add nautilus`.

The local pt35-lite package provides gnome-app-provider, enables GNOME animations and masks ModemManager and cellbroadcastd. Cellular modems and cell broadcast alerts are unavailable in Lite. Journal limits are 16 MiB for runtime logs and 64 MiB for persistent logs. Nura handles zram automatically. Check actual usage with `cat /proc/swaps`. These settings apply to new images.
