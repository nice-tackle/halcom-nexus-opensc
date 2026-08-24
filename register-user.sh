#!/bin/sh
set -eu

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
prefix_dir=${OPENSC_INSTALL_PREFIX:-"$project_dir/dist/opensc"}
module_path="$prefix_dir/lib/opensc-pkcs11.so"
config_root=${XDG_CONFIG_HOME:-"$HOME/.config"}
p11_dir="$config_root/pkcs11/modules"
p11_file="$p11_dir/opensc-nexus-idprime.module"
module_name="OpenSC Nexus IDPrime"

if test ! -r "$module_path"; then
	echo "PKCS#11 module not found: $module_path" >&2
	echo "Run ./build-local.sh first." >&2
	exit 1
fi

if ! command -v modutil >/dev/null 2>&1; then
	echo "modutil is required; install libnss3-tools (Debian/Ubuntu)." >&2
	exit 1
fi

current_uid=$(id -u)
running_browsers=$(ps -u "$current_uid" -o comm= | awk '
	$1 == "brave" || $1 == "chrome" || $1 == "chromium" ||
	$1 == "google-chrome" { print $1 }' | sort -u)
if test -n "$running_browsers"; then
	echo "Close all Chrome/Chromium/Brave processes before changing the NSS database." >&2
	echo "Running browser processes: $running_browsers" >&2
	exit 1
fi

# Chromium M146 and newer default to the XDG data directory, but continue to
# use the legacy database when it already exists.
if test -d "$HOME/.pki/nssdb"; then
	nss_dir="$HOME/.pki/nssdb"
elif test -n "${XDG_DATA_HOME:-}"; then
	nss_dir="$XDG_DATA_HOME/pki/nssdb"
else
	nss_dir="$HOME/.local/share/pki/nssdb"
fi

if test ! -d "$nss_dir"; then
	echo "Chromium NSS database not found: $nss_dir" >&2
	echo "Start Chrome/Chromium/Brave once, close it completely, and rerun this script." >&2
	exit 1
fi

mkdir -p "$p11_dir"
umask 077
{
	echo "# OpenSC build with Nexus IDPrime card support."
	echo "module: $module_path"
	echo "critical: no"
} >"$p11_file"

backup_path="$nss_dir/pkcs11.txt.before-opensc-nexus"
if test -f "$nss_dir/pkcs11.txt" && test ! -e "$backup_path"; then
	cp -p "$nss_dir/pkcs11.txt" "$backup_path"
fi

if modutil -list "$module_name" -dbdir "sql:$nss_dir" >/dev/null 2>&1; then
	modutil -delete "$module_name" -dbdir "sql:$nss_dir" -force
fi
modutil -add "$module_name" -libfile "$module_path" \
	-dbdir "sql:$nss_dir" -force
modutil -list "$module_name" -dbdir "sql:$nss_dir" >/dev/null

echo "Registered PKCS#11 module: $module_path"
echo "Chromium NSS database: $nss_dir"
echo "You can now reopen Chrome, Chromium, or Brave."
