# galaxybook4-battery-fix

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/hero-dark.webp">
    <img src="docs/hero-light.webp" alt="galaxybook4-battery-fix: battery and AC adapter of the Galaxy Book4 Ultra detected on Linux after a start on battery power" width="100%">
  </picture>
</p>

[![Samsung Galaxy Book4 Ultra, model 960XGL](https://img.shields.io/badge/Galaxy%20Book4%20Ultra-960XGL-1428a0?logo=samsung&logoColor=white)](#requirements)
[![Linux kernel 6.8 or later](https://img.shields.io/badge/Linux%20kernel-6.8%2B-f5a800?logo=linux&logoColor=white)](#requirements)
[![Fedora, Debian, Ubuntu, Arch and openSUSE](https://img.shields.io/badge/distributions-Fedora%20%7C%20Debian%20%7C%20Ubuntu%20%7C%20Arch%20%7C%20openSUSE-lightgrey)](#install)
[![License: GPL-2.0](https://img.shields.io/badge/license-GPL--2.0-blue)](LICENSE)

Makes Linux detect the battery of the Samsung Galaxy Book4 Ultra when the
laptop is started on battery power. Without it, a start without the charger
leaves the desktop with no battery indicator, no charge level and no AC
adapter state until the next start on the charger.

It installs with one script and works on the distribution's own kernel.
Nothing in the kernel packages is replaced.

Project page: https://cir0cuit.dev/galaxybook4-linux

## Requirements

- Samsung Galaxy Book4 Ultra (model 960XGL). The installer checks the model
  and stops on any other computer; see [Other models](#other-models).
- Kernel 6.8 or later.

## Install

Fedora:

```
sudo dnf install -y git && git clone https://github.com/Cir0cuit/galaxybook4-battery-fix.git && cd galaxybook4-battery-fix && sudo ./install.sh
```

Debian / Ubuntu:

```
sudo apt-get install -y git && git clone https://github.com/Cir0cuit/galaxybook4-battery-fix.git && cd galaxybook4-battery-fix && sudo ./install.sh
```

Arch Linux:

```
sudo pacman -S --needed git && git clone https://github.com/Cir0cuit/galaxybook4-battery-fix.git && cd galaxybook4-battery-fix && sudo ./install.sh
```

openSUSE:

```
sudo zypper install -y git && git clone https://github.com/Cir0cuit/galaxybook4-battery-fix.git && cd galaxybook4-battery-fix && sudo ./install.sh
```

The installer installs DKMS and the kernel headers if they are missing, builds
the module and loads it. If the battery is missing at that moment, it appears
right away. No reboot is needed.

With Secure Boot enabled, DKMS signs the module with its own key. If that key
is not enrolled yet, the installer starts the enrollment: choose a one-time
password, reboot, and confirm the key in the blue MOK Manager screen with the
same password.

To update, run `git pull` in the same directory and run `sudo ./install.sh`
again.

## The problem

Start the laptop without the charger and Linux comes up without a battery:

- `/sys/class/power_supply` has no `BAT1` and no `ADP1`.
- `upower -d` shows no battery, and the desktop shows "no battery" or no
  battery icon at all.
- Everything that depends on the charge level or the power source, such as
  the low-battery warning, has nothing to work with.

Started on the charger, the same system detects the battery normally.

The cause is in the firmware of the laptop. After a start on battery power
its ACPI code reports the battery and the AC adapter as absent while the
kernel takes its inventory of the hardware at boot. A few seconds later the
firmware reports both as present and sends the kernel a "device check"
notification for each. The kernel acts on that notification only for devices
that can be hot-plugged, which a built-in battery is not, so both devices
stay undetected for the rest of the session.

## The fix

A small kernel module, `galaxybook_battery_rescan`, listens for that
notification on the battery and on the AC adapter. When it arrives, and the
firmware reports the device as present, the module asks the kernel to look at
that device again. The kernel's own battery and AC adapter drivers then take
over as they do after a start on the charger.

The module also checks once when it is loaded, in case the notification was
sent before that. On a start where the battery was detected normally it does
nothing.

DKMS rebuilds the module for every new kernel, and
`/etc/modules-load.d/galaxybook4-battery-fix.conf` loads it on every boot.

## Check

```
./install.sh --status
```

It reports the model, whether the fix is installed and loaded, and whether
the battery is detected. After a start on battery power, the kernel log shows
what the module did:

```
sudo dmesg | grep galaxybook_battery_rescan
```

## Other models

Other Galaxy Book models may have the same firmware behaviour, but none have
been tested. If your Galaxy Book loses its battery only after a start without
the charger, `sudo ./install.sh --force` installs the fix on it. The module
only ever asks the kernel to look again at a battery or AC adapter that the
firmware reports as present, so on a machine without the problem it has no
effect.

If you try this on another model, a report of the result, working or not, is
welcome in the issues on GitHub, together with the output of
`cat /sys/class/dmi/id/product_name`.

## Uninstall

```
sudo ./install.sh --uninstall
```

A battery that is detected at that moment stays detected until the next
start.

## Limitations

- Verified on one Galaxy Book4 Ultra with firmware P10ALX.470, on Fedora 45
  with kernel 7.3 and on Debian. On Ubuntu 24.04, Arch Linux and openSUSE
  Tumbleweed the installer and the build of the module were tested in
  containers, not on the laptop.
- The battery appears a few seconds into the boot, when the module is loaded,
  not from the first moment.

## License

GNU General Public License version 2 (`LICENSE`).
