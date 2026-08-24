#!/bin/sh
set -eu

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
opensc_repository=${OPENSC_REPOSITORY:-https://github.com/OpenSC/OpenSC.git}
opensc_revision=${OPENSC_REVISION:-ea7acf886ccd37e3b9c565c66c0a18ab1e69bb19}
source_dir="$project_dir/.build/opensc-src"
build_dir="$source_dir/build-local"
prefix_dir=${OPENSC_INSTALL_PREFIX:-"$project_dir/dist/opensc"}
patch_file="$project_dir/patches/opensc-nexus-idprime.patch"

for required_tool in git autoreconf automake autoconf libtoolize pkg-config gcc make; do
	if ! command -v "$required_tool" >/dev/null 2>&1; then
		echo "Missing build tool: $required_tool" >&2
		echo "Install the packages listed in README.md, then retry." >&2
		exit 1
	fi
done

if ! pkg-config --exists libpcsclite libcrypto; then
	echo "Missing the PC/SC or OpenSSL development package." >&2
	exit 1
fi

if test ! -r "$patch_file"; then
	echo "OpenSC patch not found: $patch_file" >&2
	exit 1
fi

mkdir -p "$project_dir/.build"
if test ! -d "$source_dir/.git"; then
	if test -e "$source_dir"; then
		echo "Refusing to overwrite non-Git path: $source_dir" >&2
		exit 1
	fi
	mkdir -p "$source_dir"
	git -C "$source_dir" init --quiet
	git -C "$source_dir" remote add origin "$opensc_repository"
	git -C "$source_dir" fetch --depth=1 origin "$opensc_revision"
	git -C "$source_dir" checkout --detach --quiet FETCH_HEAD
fi

current_revision=$(git -C "$source_dir" rev-parse HEAD)
if test "$current_revision" != "$opensc_revision"; then
	echo "Existing OpenSC source is at $current_revision." >&2
	echo "Expected pinned revision $opensc_revision." >&2
	echo "Move .build/opensc-src aside and rerun the build." >&2
	exit 1
fi

if git -C "$source_dir" apply --reverse --check "$patch_file" >/dev/null 2>&1; then
	echo "OpenSC Nexus patch is already applied."
elif git -C "$source_dir" apply --check "$patch_file"; then
	git -C "$source_dir" apply "$patch_file"
else
	echo "The Nexus patch does not apply cleanly to the OpenSC source tree." >&2
	exit 1
fi

git -C "$source_dir" diff --check

cd "$source_dir"
./bootstrap

mkdir -p "$build_dir"
cd "$build_dir"
	"$source_dir/configure" \
		--prefix="$prefix_dir" \
		--with-completiondir="$prefix_dir/share/bash-completion/completions" \
		--disable-strict \
	--disable-zlib \
	--disable-readline \
	--enable-openssl \
	--disable-openpace \
	--disable-sm \
	--disable-notify \
	--disable-man \
	--disable-tests \
	--disable-integration-tests \
	--disable-static
build_jobs=${BUILD_JOBS:-4}
case "$build_jobs" in
	''|*[!0-9]*)
		echo "BUILD_JOBS must be a positive integer." >&2
		exit 1
		;;
esac
if test "$build_jobs" -lt 1; then
	echo "BUILD_JOBS must be a positive integer." >&2
	exit 1
fi

make -j"$build_jobs"
make install

echo "Installed patched OpenSC under: $prefix_dir"
echo "PKCS#11 module: $prefix_dir/lib/opensc-pkcs11.so"
