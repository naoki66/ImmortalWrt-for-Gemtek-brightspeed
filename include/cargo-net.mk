# SPDX-License-Identifier: GPL-2.0-only
#
# Repository-local build hook: give cargo a network config that survives a
# flaky uplink, before any Rust package is built.
#
# feeds/packages/lang/rust/rust-values.mk points CARGO_HOME at $(DL_DIR)/cargo,
# so every Rust package in the tree shares one registry cache. With cargo's
# defaults a single reset while fetching the crates.io index aborts the
# package, which shows up as an unrelated-looking build failure:
#
#   error: download of config.json failed
#   Caused by: [35] SSL connect error (TLS connect error:
#               error:0A000126:SSL routines::unexpected eof while reading)
#   ERROR: package/feeds/packages/shadowsocks-rust failed to build.
#
# That is not a compile error: the tarball is unpacked and Cargo.lock pins
# every crate. Only the fetch needs to survive, so scripts/setup-cargo-net.sh
# writes $(DL_DIR)/cargo/config.toml with more retries, HTTP/1.1 instead of
# multiplexed HTTP/2, and a longer idle timeout.
#
# Hooked onto prepare-tmpinfo, next to feed-patches, for the same reason: it
# runs on every make invocation, so a `make dirclean`/`make distclean` that
# removes dl/cargo gets the config re-created instead of silently regressing
# to cargo's defaults on the next build. The script is quiet and idempotent
# once the file exists, and it refuses to touch a config.toml it did not
# write, so a hand-set mirror or proxy is never overwritten.
#
# Invoked through bash on purpose, matching the other scripts/*.sh in this
# tree: they are committed as 100644 and carry no executable bit.

.PHONY: cargo-net

cargo-net:
	@bash $(TOPDIR)/scripts/setup-cargo-net.sh

prepare-tmpinfo: cargo-net
