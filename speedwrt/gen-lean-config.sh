#!/usr/bin/env bash
# Regenerate /1710-lean.config from upstream /1710.config + speedwrt/1710-lean.overlay.
# Run after every upstream sync, then commit the result. Never edits 1710.config.
# Overridden symbols are replaced in place; new ones are appended, so
# `diff 1710.config 1710-lean.config` shows exactly the lean changes.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
base="$root/1710.config"
overlay="$root/speedwrt/1710-lean.overlay"
out="$root/1710-lean.config"
ov="$(mktemp)"
trap 'rm -f "$ov"' EXIT
{
	# Drop every Chinese LuCI translation present in the base seed.
	sed -n 's/^CONFIG_PACKAGE_\(luci-i18n-[A-Za-z0-9_.+-]*-zh-cn\)=[ym]$/# CONFIG_PACKAGE_\1 is not set/p' "$base"
	grep -E '^(CONFIG_[A-Za-z0-9_+.-]+=|# CONFIG_[A-Za-z0-9_+.-]+ is not set$)' "$overlay"
} > "$ov"
awk '
	function key_of(line,   k) {
		if (line ~ /^CONFIG_[A-Za-z0-9_+.-]+=/) { k=line; sub(/=.*/, "", k); return k }
		if (line ~ /^# CONFIG_[A-Za-z0-9_+.-]+ is not set$/) { split(line, a, " "); return a[2] }
		return ""
	}
	FNR == NR { k=key_of($0); if (!(k in want)) order[++n]=k; want[k]=$0; next }
	{ k=key_of($0); if (k != "" && (k in want)) { if (!(k in done)) print want[k]; done[k]=1 } else print }
	END {
		hdr=0
		for (i=1; i<=n; i++) if (!(order[i] in done)) {
			if (!hdr) { print ""; print "# speedwrt lean overlay additions"; hdr=1 }
			print want[order[i]]
		}
	}
' "$ov" "$base" > "$out"
echo "wrote $out"
