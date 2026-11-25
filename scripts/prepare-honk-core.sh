#!/usr/bin/env bash
# Prebuild the Rust/eBPF core before OpenWrt's package build. The upstream
# package uses its own pinned Rust/Zig toolchains, not OpenWrt's rust/host.
set -Eeuo pipefail

cd "$(cd "$(dirname "$0")" && pwd)/.."
config="${1:-.config}"
[[ -f "$config" ]] || { echo "Config not found: $config" >&2; exit 1; }
if ! grep -Eq '^CONFIG_PACKAGE_honk=(y|m)$' "$config"; then
	echo "honk is not selected; skipping core preparation."
	exit 0
fi

core_dir="$PWD/feeds/honk/honk"
[[ -f "$core_dir/build_honk_core.sh" ]] || {
	echo "honk feed is missing; run ./scripts/feeds update honk && ./scripts/feeds install -a -p honk" >&2
	exit 1
}

# Match the PATH used by upstream build_honk_core.sh.
if [[ -f "${HOME}/.cargo/env" ]]; then
	. "${HOME}/.cargo/env"
fi
export PATH="${HOME}/.cargo/bin:/usr/local/bin:/usr/bin:/bin:${PATH}"
missing=0
for tool in cargo rustup zig bpf-linker clang cmake pkg-config curl git file readelf; do
	if ! command -v "$tool" >/dev/null 2>&1; then
		echo "Missing honk host build tool: $tool" >&2
		missing=1
	fi
done
if (( missing )); then
	echo "Install the honk host dependencies described in docs/honk.md before building." >&2
	exit 1
fi

arch="$(sed -n 's/^CONFIG_ARCH="\([^"]*\)"$/\1/p' "$config")"
case "$arch" in
	aarch64|x86_64) ;;
	*) echo "Unsupported honk architecture: $arch" >&2; exit 1 ;;
esac

# Do not use --if-needed here: upstream's stamp only records the target
# architecture, so it cannot detect a changed HONK_SRC_VERSION after a feed
# update. Cargo reuses its build cache when the pinned source is unchanged.
bash "$core_dir/build_honk_core.sh" "$arch" "$core_dir/files/honk-core.bin"
