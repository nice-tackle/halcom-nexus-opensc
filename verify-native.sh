#!/bin/sh
set -eu

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
prefix_dir=${OPENSC_INSTALL_PREFIX:-"$project_dir/dist/opensc"}
bin_dir="$prefix_dir/bin"
module_path="$prefix_dir/lib/opensc-pkcs11.so"
token_label="Electronic ID"

opensc_tool="$bin_dir/opensc-tool"
pkcs15_tool="$bin_dir/pkcs15-tool"
pkcs11_tool="$bin_dir/pkcs11-tool"

case "${1:-}" in
	''|--sign) ;;
	-h|--help)
		echo "Usage: $0 [--sign]"
		exit 0
		;;
	*)
		echo "Usage: $0 [--sign]" >&2
		exit 2
		;;
esac

for required_path in "$opensc_tool" "$pkcs15_tool" "$pkcs11_tool" "$module_path"; do
	if test ! -r "$required_path"; then
		echo "Missing build artifact: $required_path" >&2
		echo "Run ./build-local.sh first." >&2
		exit 1
	fi
done

card_name=$($opensc_tool --name 2>/dev/null)
case "$card_name" in
	*"Nexus/Halcom IDPrime MD940 PKCS#15 token"*) ;;
	*)
		echo "Unsupported or missing card: $card_name" >&2
		exit 1
		;;
esac

dump_output=$($pkcs15_tool --dump 2>/dev/null)
printf '%s\n' "$dump_output" | grep -q 'Private RSA Key \[Digital Signature\]'
printf '%s\n' "$dump_output" | grep -q 'X.509 Certificate \[Digital Signature\]'

slot_output=$($pkcs11_tool --module "$module_path" --list-slots 2>/dev/null)
printf '%s\n' "$slot_output" | grep -q "token label[[:space:]]*: $token_label"

cert_output=$($pkcs11_tool --module "$module_path" --token-label "$token_label" \
	--list-objects --type cert 2>/dev/null)
printf '%s\n' "$cert_output" | grep -q 'label:[[:space:]]*Digital Signature'
printf '%s\n' "$cert_output" | grep -q 'ID:[[:space:]]*17 (0x11)'

echo "PASS: reader, Nexus driver, PKCS#15 objects, PKCS#11 token, and certificate"

if test "${1:-}" != "--sign"; then
	exit 0
fi

if ! command -v openssl >/dev/null 2>&1; then
	echo "openssl command is required for signature verification" >&2
	exit 1
fi

umask 077
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/nexus-sign.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

printf 'OpenSC Nexus/Halcom native signature test\n' >"$test_dir/input.bin"

echo "Enter PIN1 at the PKCS#11 prompt. The PIN is not stored or echoed."
$pkcs11_tool \
	--module "$module_path" \
	--token-label "$token_label" \
	--login \
	--sign \
	--id 11 \
	--mechanism SHA256-RSA-PKCS \
	--input-file "$test_dir/input.bin" \
	--output-file "$test_dir/signature.bin"

$pkcs11_tool \
	--module "$module_path" \
	--token-label "$token_label" \
	--read-object \
	--type cert \
	--id 11 \
	--output-file "$test_dir/certificate.der" >/dev/null

openssl x509 -inform DER -in "$test_dir/certificate.der" \
	-pubkey -noout >"$test_dir/public-key.pem"
openssl dgst -sha256 \
	-verify "$test_dir/public-key.pem" \
	-signature "$test_dir/signature.bin" \
	"$test_dir/input.bin"

echo "PASS: the on-card private key produced a valid RSA/SHA-256 signature"
