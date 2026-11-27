#!/usr/bin/env python3
"""Run real ucode OTA matching/flash guards in a disposable OpenWrt container.

Usage: python3 scripts/tests/test-ap-ota.py /path/to/<redacted-private-feed>
The feed may be clean or have this repository's variant patch applied.
"""
import pathlib
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
BACKEND = pathlib.Path('luci-app-naoki66-ota/root/usr/libexec/rpcd/luci.naoki66_ota')
def feed_source(path):
    if '--pristine' in sys.argv[2:]:
        return subprocess.check_output([
            'git', '-C', sys.argv[1], 'show', f'HEAD:{path.as_posix()}'
        ], text=True)
    return (pathlib.Path(sys.argv[1]) / path).read_text(encoding='utf-8')

source = feed_source(BACKEND)
with tempfile.TemporaryDirectory(prefix='ap-ota-test-') as directory:
    work = pathlib.Path(directory)
    target = work / BACKEND
    target.parent.mkdir(parents=True)
    target.write_text(source, encoding='utf-8', newline='\n')
    for extra in ['luci-app-naoki66-ota/Makefile', 'test-config-policy.js', 'test-version-order.js']:
        (work / extra).write_text(feed_source(pathlib.Path(extra)), encoding='utf-8', newline='\n')
    if 'BEGIN firmware-variant' not in source:
        subprocess.run(['git', 'apply', '--unsafe-paths', '--directory', directory,
                        str(ROOT / 'patches/feeds/naoki66_app/110-ota-isolate-ap-firmware.patch')],
                       check=True, cwd=ROOT)
        source = target.read_text(encoding='utf-8')
    # Keep production matching, collection, cache, checksum and upgrade code.
    # Only replace network/config reads, then append fixture assertions.
    source = source[:source.index('const argv = ARGV ?? [];')]
    source = source.replace('function http_get(', 'function unused_http_get(')
    source = source.replace('function cfg(', 'function unused_cfg(')
    source = source.replace('#!/usr/bin/ucode\n', '')
    source = '''let fake_releases = [];
let checksum_requested = '';
let fake_checksum_text = '';
function cfg(name, fallback) { return fallback; }
function http_get(url, timeout) {
    if (url === 'https://test.invalid/ap-sums') {
        checksum_requested = url;
        return fake_checksum_text;
    }
    return sprintf('%J', fake_releases);
}
''' + source
    source += (ROOT / 'scripts/tests/ap-ota.uc').read_text(encoding='utf-8')
    (work / 'test.uc').write_text(source, encoding='utf-8', newline='\n')
    subprocess.run([
        'docker', 'run', '--rm', '--network=none', '-v', f'{work}:/test:ro',
        'immortalwrt/rootfs:x86-generic-openwrt-24.10', 'sh', '-c',
        f'ucode -c /test/{BACKEND.as_posix()} -o /tmp/ota.ucb && ucode /test/test.uc'
    ], check=True)
