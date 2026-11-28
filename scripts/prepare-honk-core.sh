#!/usr/bin/env bash
# Verify that the installed honk feed is the prebuilt-core variant.
#
# kenzok8/openwrt-honk ships honk-core as a pinned archive that honk/Makefile
# downloads (PKG_SOURCE) and verifies with PKG_HASH, so the package build needs
# no host Rust/Zig/bpf-linker toolchain. The previous feed
# (QiuSimons/luci-app-honk) compiled the core on the build host; a stale
# checkout of that feed is the only remaining failure mode, hence the layout
# check below.
set -Eeuo pipefail

cd "$(cd "$(dirname "$0")" && pwd)/.."
config="${1:-.config}"
[[ -f "$config" ]] || { echo "Config not found: $config" >&2; exit 1; }
if ! grep -Eq '^CONFIG_PACKAGE_honk=(y|m)$' "$config"; then
	echo "honk is not selected; skipping feed check."
	exit 0
fi

core_dir="$PWD/feeds/honk/honk"
[[ -f "$core_dir/Makefile" ]] || {
	echo "honk feed is missing; run ./scripts/feeds update honk && ./scripts/feeds install -a -p honk" >&2
	exit 1
}

if [[ -f "$core_dir/build_honk_core.sh" ]]; then
	echo "honk feed is still the source-build variant (QiuSimons/luci-app-honk)." >&2
	echo "Drop the stale feed and resync from kenzok8/openwrt-honk:" >&2
	echo "  rm -rf feeds/honk && ./scripts/feeds update honk && ./scripts/feeds install -a -p honk" >&2
	exit 1
fi

core_commit="$(sed -n 's/^CORE_COMMIT:=\(.*\)$/\1/p' "$core_dir/Makefile" | head -n1)"
if [[ -z "$core_commit" ]]; then
	echo "honk feed does not advertise a prebuilt core pin; check feeds/honk/honk/Makefile" >&2
	exit 1
fi

echo "honk core is prebuilt: commit ${core_commit}"
echo "The package downloads and hash-verifies it during the normal build; no host toolchain required."
