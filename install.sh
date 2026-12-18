#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
#
# Make Linux detect the battery of the Samsung Galaxy Book4 Ultra after a
# start on battery power.
#
# Builds the kernel module in kernel/ with DKMS, so that it is rebuilt for
# every new kernel, and loads it on every boot.
#
# Usage: sudo ./install.sh [--force] | --uninstall | --status
#   --force      install on a model other than the one this was verified on (960XGL)
#   --uninstall  remove the module and its configuration
#   --status     show whether the fix is installed and the battery is detected
#
# Works on Fedora, Debian / Ubuntu, Arch Linux and openSUSE.

set -euo pipefail

NAME=galaxybook4-battery-fix
MODULE=galaxybook_battery_rescan
TESTED_MODEL=960XGL

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
KVER=$(uname -r)
LOAD_CONF=/etc/modules-load.d/$NAME.conf

die() { echo "error: $*" >&2; exit 1; }
warn() { echo "warning: $*" >&2; }
info() { echo "==> $*"; }

# --- hardware ---------------------------------------------------------------

model() { cat /sys/class/dmi/id/product_name 2>/dev/null || echo unknown; }

battery_nodes() {
	local d
	for d in /sys/bus/acpi/devices/PNP0C0A:*; do
		[ -e "$d" ] && echo "$d"
	done
	return 0
}

# A battery is detected when a driver is attached to its ACPI device: directly
# on older kernels, through a platform device on newer ones.
battery_detected() {
	local d
	for d in $(battery_nodes); do
		if [ -e "$d/driver" ] || [ -e "$d/physical_node" ]; then
			return 0
		fi
	done
	return 1
}

# --- distribution -----------------------------------------------------------

distro_family() {
	local id like word
	# shellcheck disable=SC1091
	id=$(. /etc/os-release 2> /dev/null && echo "${ID:-}")
	# shellcheck disable=SC1091
	like=$(. /etc/os-release 2> /dev/null && echo "${ID_LIKE:-}")
	for word in $id $like; do
		case $word in
		fedora | rhel | centos) echo fedora; return ;;
		debian | ubuntu) echo debian; return ;;
		arch) echo arch; return ;;
		opensuse* | suse | sles) echo suse; return ;;
		esac
	done
	echo unknown
}

headers_present() { [ -e "/lib/modules/$KVER/build/Makefile" ]; }

# Debian and Ubuntu install the headers of a new kernel only when the header
# meta package is installed. List the one for each installed kernel meta
# package, so that the module is also built for future kernels.
debian_header_metas() {
	local pkg suffix
	# shellcheck disable=SC2016 # dpkg-query format, not shell
	dpkg-query -W -f '${Package} ${db:Status-Abbrev}\n' 'linux-image-*' 2>/dev/null |
		awk '$2 ~ /^ii/ { print $1 }' |
		while read -r pkg; do
			suffix=${pkg#linux-image-}
			case $suffix in
			[0-9]* | *-dbg* | *unsigned*) continue ;;
			esac
			echo "linux-headers-$suffix"
		done
}

arch_kernel_package() {
	if [ -r "/usr/lib/modules/$KVER/pkgbase" ]; then
		tr -d ' \n' < "/usr/lib/modules/$KVER/pkgbase"
	else
		echo linux
	fi
}

install_dependencies() {
	local family pkgs=()
	if command -v dkms > /dev/null && headers_present; then
		return 0
	fi
	family=$(distro_family)
	case $family in
	fedora)
		pkgs=(dkms "kernel-devel-$KVER" make gcc)
		info "installing ${pkgs[*]}"
		dnf install -y "${pkgs[@]}" || true
		;;
	debian)
		pkgs=(dkms "linux-headers-$KVER")
		mapfile -t -O "${#pkgs[@]}" pkgs < <(debian_header_metas)
		info "installing ${pkgs[*]}"
		apt-get update || true
		DEBIAN_FRONTEND=noninteractive apt-get install -y "${pkgs[@]}" || true
		;;
	arch)
		pkgs=(dkms "$(arch_kernel_package)-headers")
		info "installing ${pkgs[*]}"
		pacman -S --needed --noconfirm "${pkgs[@]}" || true
		;;
	suse)
		pkgs=(dkms "kernel-${KVER##*-}-devel")
		info "installing ${pkgs[*]}"
		zypper --non-interactive install "${pkgs[@]}" || true
		;;
	*)
		die "unknown distribution. Install dkms and the kernel headers for $KVER, then run this script again."
		;;
	esac
	command -v dkms > /dev/null || die "dkms could not be installed"
	headers_present || die "the kernel headers for the running kernel $KVER could not be installed.
       Usually the repositories have moved on to a newer kernel: update the whole
       system, reboot into the new kernel and run this script again."
}

# --- DKMS -------------------------------------------------------------------

package_version() {
	sed -n 's/^PACKAGE_VERSION="\(.*\)"$/\1/p' "$REPO/kernel/dkms.conf"
}

# The versions of this project that DKMS knows, one per line. Handles both
# "name/version, ..." (DKMS 3) and "name, version, ..." (DKMS 2).
dkms_versions() {
	command -v dkms > /dev/null || return 0
	dkms status -m "$NAME" 2> /dev/null |
		sed -n -E "s#^$NAME(/|, )([^,: ]+).*#\\2#p" | sort -u
}

remove_dkms() {
	local v
	for v in $(dkms_versions); do
		info "removing $NAME/$v from DKMS"
		dkms remove -m "$NAME" -v "$v" --all || warn "dkms remove $NAME/$v failed"
	done
	rm -rf "/usr/src/$NAME-"*
}

install_dkms() {
	local ver=$1 src=/usr/src/$NAME-$1 k
	remove_dkms
	install -d -m 0755 "$src"
	install -m 0644 "$REPO/kernel/galaxybook_battery_rescan.c" "$REPO/kernel/Kbuild" \
		"$REPO/kernel/Makefile" "$REPO/kernel/dkms.conf" "$src/"

	dkms add -m "$NAME" -v "$ver"
	info "building $NAME/$ver for kernel $KVER"
	dkms install -m "$NAME" -v "$ver" -k "$KVER" ||
		die "building the module failed; see /var/lib/dkms/$NAME/$ver/build/make.log"

	# Also build for the other installed kernels that have headers.
	for k in /lib/modules/*/; do
		k=$(basename "$k")
		[ "$k" != "$KVER" ] && [ -e "/lib/modules/$k/build/Makefile" ] || continue
		info "building $NAME/$ver for the installed kernel $k"
		dkms install -m "$NAME" -v "$ver" -k "$k" ||
			warn "could not build the module for kernel $k; it is only needed if you boot that kernel"
	done
}

# --- Secure Boot ------------------------------------------------------------

secure_boot_enabled() {
	command -v mokutil > /dev/null || return 1
	mokutil --sb-state 2> /dev/null | grep -q 'SecureBoot enabled'
}

# With Secure Boot on, the kernel only loads modules signed by a key it
# trusts. DKMS signs the module with its own key, which has to be enrolled
# once. Returns 0 when the module can be loaded now.
check_signing_key() {
	local cert out
	secure_boot_enabled || return 0
	cert=/var/lib/dkms/mok.pub
	[ -e /var/lib/shim-signed/mok/MOK.der ] && cert=/var/lib/shim-signed/mok/MOK.der
	[ -r "$cert" ] || {
		warn "Secure Boot is enabled, but the DKMS signing certificate $cert does not exist."
		return 1
	}
	out=$(mokutil --test-key "$cert" 2>&1 || true)
	case $out in
	*"already enrolled"*) return 0 ;;
	*"enrollment request"*) ;;
	*)
		info "Secure Boot is enabled and the DKMS signing key is not enrolled yet."
		info "mokutil now asks for a one-time password."
		mokutil --import "$cert" ||
			die "mokutil --import failed. Run 'sudo mokutil --import $cert' yourself, then reboot."
		;;
	esac
	info "Reboot to finish. The blue MOK manager screen appears: choose"
	info "Enroll MOK -> Continue -> Yes, enter the password and reboot."
	return 1
}

# --- actions ----------------------------------------------------------------

status() {
	local v d
	echo "model:            $(model)"
	v=$(dkms_versions | tr '\n' ' ')
	echo "installed:        ${v:-no}"
	echo "module loaded:    $([ -d "/sys/module/$MODULE" ] && echo yes || echo no)"
	echo "battery detected: $(battery_detected && echo yes || echo no)"
	for d in /sys/class/power_supply/*; do
		[ "$(cat "$d/type" 2> /dev/null)" = Battery ] || continue
		[ "$(cat "$d/scope" 2> /dev/null)" = Device ] && continue
		echo "battery:          $(basename "$d"), $(cat "$d/capacity" 2> /dev/null)%, $(cat "$d/status" 2> /dev/null)"
	done
}

uninstall() {
	if [ -d "/sys/module/$MODULE" ]; then
		modprobe -r "$MODULE" || warn "could not unload $MODULE; it is gone after a reboot"
	fi
	remove_dkms
	rm -f "$LOAD_CONF"
	info "removed. A battery that is detected now stays detected until the next boot."
}

install_fix() {
	local force=$1 ver was_detected=0 _

	if [ "$(model)" != "$TESTED_MODEL" ] && [ "$force" != 1 ]; then
		die "this was verified only on the Galaxy Book4 Ultra ($TESTED_MODEL), this machine is '$(model)'.
       See 'Other models' in the README, then run this script again with --force."
	fi
	[ -n "$(battery_nodes)" ] || die "this machine has no ACPI battery device (PNP0C0A)"
	[ -e /run/ostree-booted ] &&
		die "this is an image-based system (rpm-ostree); DKMS modules cannot be installed on it"
	ver=$(package_version)
	[ -n "$ver" ] || die "kernel/dkms.conf has no PACKAGE_VERSION"
	battery_detected && was_detected=1

	install_dependencies
	install_dkms "$ver"

	install -d -m 0755 "$(dirname "$LOAD_CONF")"
	echo "$MODULE" > "$LOAD_CONF"
	chmod 0644 "$LOAD_CONF"
	info "installed $LOAD_CONF"

	if ! check_signing_key; then
		info "The module is installed and is loaded on every boot once the key is enrolled."
		return 0
	fi

	modprobe "$MODULE" || die "the module was built but could not be loaded; check 'dmesg | tail'"
	for _ in 1 2 3 4 5 6 7 8 9 10; do
		battery_detected && break
		sleep 0.5
	done

	if [ "$was_detected" = 1 ]; then
		info "done. The battery was already detected in this session; from now on it"
		info "is also detected after a start on battery power."
	elif battery_detected; then
		info "done: the battery is detected now, and after every start from now on."
	else
		warn "the module is loaded, but the battery is still not detected."
		warn "Check 'sudo dmesg | grep -i -e battery -e $MODULE'."
	fi
}

action=install
force=0
for arg in "$@"; do
	case $arg in
	--force) force=1 ;;
	--uninstall) action=uninstall ;;
	--status) action=status ;;
	-h | --help) sed -n '3,/^$/p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
	*) die "unknown option: $arg (see --help)" ;;
	esac
done

if [ "$action" = status ]; then
	status
	exit 0
fi

if [ "$(id -u)" -ne 0 ]; then
	command -v sudo > /dev/null || die "run this script as root"
	exec sudo -- "$BASH" "$0" "$@"
fi

if [ "$action" = uninstall ]; then
	uninstall
else
	install_fix "$force"
fi
