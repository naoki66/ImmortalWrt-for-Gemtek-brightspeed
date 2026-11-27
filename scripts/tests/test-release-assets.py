#!/usr/bin/env python3
"""Check release upload allowlists offline, including the manual gh invocation."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
PUBLISH = ROOT / '.workbuddy/skills/immortalwrt-firmware-release/scripts/publish-release.sh'


def main():
    workflow = (ROOT / '.github/workflows/build-firmware.yml').read_text()
    release = workflow.split('      - name: Create Release', 1)[1]
    files = release.split('          files: |\n', 1)[1].split('        env:', 1)[0]
    assert files.split() == ['bin/targets/airoha/an7581/*.itb'], files
    with tempfile.TemporaryDirectory(prefix='release-assets-') as directory:
        work = Path(directory)
        repo = work / 'repo'
        dist = repo / 'bin/targets/airoha/an7581'
        dist.mkdir(parents=True)
        epoch = repo / 'build_dir/target/root-airoha/etc/naoki66-ota-config-epoch'
        epoch.parent.mkdir(parents=True)
        epoch.write_text('2\n')
        notes = work / 'notes.md'
        notes.write_text('OTA: config-epoch=2\nOTA: wipe-config\n')
        image = dist / 'test-squashfs-sysupgrade.itb'
        image.write_bytes(bytes.fromhex('d00dfeed') + b'test image')
        for name in ['test.manifest', 'config.buildinfo', 'feeds.buildinfo',
                     'version.buildinfo', '1710-ap.config', 'sha256sums',
                     'sha256sums-1710-ap.config']:
            (dist / name).write_text('private build metadata\n')
        script = work / 'publish.sh'
        script.write_text(PUBLISH.read_text().replace('$HOME/ImmortalWrt-for-Pon', str(repo)))
        gh = work / 'gh'
        gh.write_text('''#!/usr/bin/env python3
import hashlib, json, os, pathlib, sys
args = sys.argv[1:]
with open(os.environ['GH_CALLS'], 'a') as log:
    log.write(json.dumps(args) + '\\n')
assets_file = pathlib.Path(os.environ['GH_ASSETS'])
if args[:2] == ['release', 'create']:
    assets_file.write_text(json.dumps(args[args.index('--notes-file') + 2:]))
elif args[:2] == ['release', 'view']:
    print('mock release')
elif args[0] == 'api' and '/git/ref/tags/' in args[1]:
    sys.exit(1)
elif args[0] == 'api' and '/releases/tags/' in args[1]:
    for name in json.loads(assets_file.read_text()):
        print('sha256:' + hashlib.sha256(pathlib.Path(name).read_bytes()).hexdigest(), name)
else:
    sys.exit('unexpected gh command')
''')
        gh.chmod(0o755)
        calls = work / 'calls.jsonl'
        assets = work / 'assets.json'
        env = dict(os.environ, PATH=str(work) + os.pathsep + os.environ['PATH'],
                   EXPECTED_ITBS='1', GH_CALLS=str(calls), GH_ASSETS=str(assets))

        def run(extra=''):
            return subprocess.run(['bash', str(script), '20990101', str(notes), '2'],
                                  env=dict(env, EXTRA_ASSETS=extra),
                                  capture_output=True, text=True)

        for extra in ['test.manifest', 'config.buildinfo', 'feeds.buildinfo',
                      'version.buildinfo', '1710-ap.config', '../config',
                      'sha256sums', 'sha256sums-1710-ap.config', 'sha256sums-../config']:
            result = run(extra)
            assert result.returncode != 0, extra
            assert not calls.exists(), 'rejected metadata reached gh: ' + extra
        result = run()
        assert result.returncode == 0, result.stdout + result.stderr
        assert json.loads(assets.read_text()) == [image.name]
        assert (dist / 'sha256sums').read_text() == 'private build metadata\n'
    print('release assets: CI/manual firmware-only uploads; checksum/metadata rejection passed')


if __name__ == '__main__':
    main()
