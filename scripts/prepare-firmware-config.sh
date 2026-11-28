#!/usr/bin/env bash
# Expand the AP package overlay without duplicating the shared kernel config.
set -euo pipefail
seed="${1:-1710.config}"
output="${2:-.config}"
root="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "$(basename "$seed")" != 1710-ap.config ]]; then
	# The AP defaults package is part of the AP edition only. Refuse a router or
	# other device seed that tries to carry it, instead of silently building it
	# into that image.
	if grep -Fqx 'CONFIG_PACKAGE_naoki66-ap-defaults=y' "$seed"; then
		echo "naoki66-ap-defaults is AP-only; select it from 1710-ap.config" >&2
		exit 1
	fi
	cp -- "$seed" "$output"
	exit
fi
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
awk '
	/^CONFIG_PACKAGE_[a-z0-9][A-Za-z0-9_+-]*=(y|m)$/ {
		sub(/=(y|m)$/, " is not set"); print "# " $0; next
	}
	{ print }
' "$root/1710.config" > "$tmp"
# Last assignment wins, including explicit "is not set" entries.
awk '
	/^CONFIG_[A-Za-z0-9_+-]+=/ { key=$0; sub(/=.*/, "", key) }
	/^# CONFIG_[A-Za-z0-9_+-]+ is not set$/ { key=$2 }
	{ if (key != "") { lines[key]=$0; order[++n]=key; key="" } }
	END { for (i=1; i<=n; i++) if (!seen[order[i]]++) print lines[order[i]] }
' "$tmp" "$seed" > "$output"
