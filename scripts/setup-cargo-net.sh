#!/usr/bin/env bash
#
# Write a cargo network config into the build tree's CARGO_HOME so that a
# flaky uplink cannot abort a world build.
#
# Why this exists: feeds/packages/lang/rust/rust-values.mk sets
# CARGO_HOME=$(DL_DIR)/cargo, so every Rust package resolves the crates.io
# index and downloads its crates through one shared home. With cargo's
# defaults (net.retry = 3, HTTP/2 multiplexing on) a single reset on the way
# to index.crates.io fails the package outright:
#
#   error: download of config.json failed
#   Caused by: curl failed
#   Caused by: [35] SSL connect error (TLS connect error:
#               error:0A000126:SSL routines::unexpected eof while reading)
#   make[3]: *** [.../shadowsocks-rust-1.24.0/.built] Error 101
#
# Nothing is wrong with the package at that point: the source tarball is
# already unpacked and every crate is pinned by checksum in Cargo.lock. The
# build only needs the fetch to survive a few bad minutes, which is what the
# three knobs below buy -- more retries, one request per connection instead of
# multiplexing them onto a single HTTP/2 stream that a middlebox can reset,
# and a longer idle timeout. None of these weaken verification: crate
# checksums still come from Cargo.lock.
#
# Idempotent and non-destructive: a config.toml this script did not write
# (a hand-set mirror, for instance) is reported and left untouched.
#
# Optional crates.io mirror, off by default. Exporting CARGO_CRATES_MIRROR
# (e.g. https://rsproxy.cn) rewrites the registry to a sparse mirror; cargo
# still verifies every crate against the checksums in Cargo.lock. Build
# machines behind a slow or heavily filtered link set it once in their shell,
# so the default here stays the public registry.
#
# Invoked through bash on purpose, like the other scripts/*.sh in this tree:
# they are committed as 100644 and carry no executable bit.
#
# Hooked onto prepare-tmpinfo by include/cargo-net.mk, so a normal build does
# this automatically, and a `make dirclean` / `make distclean` that drops the
# file simply re-creates it on the next invocation.

set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
dl="${DL_DIR:-$root/dl}"
cfg="$dl/cargo/config.toml"
marker="# Managed by scripts/setup-cargo-net.sh"

# An existing config wins: the operator may have pinned a mirror or a proxy
# there, and silently rewriting it would change how every Rust package is
# fetched behind their back.
if [[ -f "$cfg" ]]; then
	if ! grep -qF "$marker" "$cfg"; then
		echo "cargo config not written by this script, leaving it alone: $cfg" >&2
	fi
	exit 0
fi

mkdir -p "$(dirname "$cfg")"

{
	echo "$marker -- re-created when missing, do not edit."
	echo
	echo "[net]"
	echo "# Default is 3. A transient reset while resolving the index is not a"
	echo "# reason to fail an eight-way world build at package 200."
	echo "retry = 10"
	echo
	echo "[http]"
	echo "# One request per connection. Multiplexed HTTP/2 streams are what the"
	echo "# 'unexpected eof while reading' handshake failures break."
	echo "multiplexing = false"
	echo "# Default is 30s, which a congested uplink overshoots during a -j8 run."
	echo "timeout = 120"

	if [[ -n "${CARGO_CRATES_MIRROR:-}" ]]; then
		echo
		echo "[source.crates-io]"
		echo 'replace-with = "mirror"'
		echo
		echo "[source.mirror]"
		echo "registry = \"sparse+${CARGO_CRATES_MIRROR%/}/index/\""
	fi
} >"$cfg"

echo "Wrote cargo network config: $cfg"
