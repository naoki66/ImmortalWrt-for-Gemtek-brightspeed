#!/usr/bin/env python3
"""Check overlay expansion, the AP gate and actual fwtool JSON generation."""
import json
import pathlib
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory(prefix='ap-config-test-') as directory:
    work = pathlib.Path(directory)
    config = work / '.config'
    for profile in ['1710.config', '2010.config', '040.config', '040-tf.config']:
        seed = ROOT / profile
        subprocess.run(['bash', str(ROOT / 'scripts/prepare-firmware-config.sh'),
                        str(seed), str(config)], check=True)
        assert config.read_bytes() == seed.read_bytes(), f'{profile} was rewritten'
        assert 'CONFIG_PACKAGE_naoki66-ap-defaults=y' not in config.read_text()
        subprocess.run(['bash', str(ROOT / 'scripts/check-ap-profile.sh'),
                        '--config', str(config)], check=True)
    # A router seed cannot smuggle in the AP-only defaults package.
    bad_seed = work / 'router-with-ap-defaults.config'
    bad_seed.write_text((ROOT / '1710.config').read_text() +
                        '\nCONFIG_PACKAGE_naoki66-ap-defaults=y\n')
    bad = subprocess.run(['bash', str(ROOT / 'scripts/prepare-firmware-config.sh'),
                          str(bad_seed), str(config)], capture_output=True)
    assert bad.returncode != 0, 'router seed accepted AP-only defaults'
    subprocess.run(['bash', str(ROOT / 'scripts/prepare-firmware-config.sh'),
                    str(ROOT / '1710-ap.config'), str(config)], check=True)
    subprocess.run(['bash', str(ROOT / 'scripts/check-ap-profile.sh'),
                    '--config', str(config)], check=True)
    lines = config.read_text().splitlines()
    symbols = [line.split('=')[0] if line.startswith('CONFIG_') else line.split()[1]
               for line in lines if line.startswith(('CONFIG_', '# CONFIG_'))]
    assert len(symbols) == len(set(symbols)), 'duplicate configuration symbols'
    valid = config.read_text()
    for custom, prefix in [(True, 'CONFIG'), (False, 'DEFAULT')]:
        candidate = valid if custom else valid.replace(
            'CONFIG_BUSYBOX_CUSTOM=y', '# CONFIG_BUSYBOX_CUSTOM is not set')
        config.write_text(candidate.replace(f'CONFIG_BUSYBOX_{prefix}_UDHCPC=y',
                          f'# CONFIG_BUSYBOX_{prefix}_UDHCPC is not set'))
        missing_client = subprocess.run([
            'bash', str(ROOT / 'scripts/check-ap-profile.sh'), '--config', str(config)
        ], capture_output=True)
        assert missing_client.returncode != 0, 'AP gate accepted missing DHCP client'
        assert b'udhcpc' in missing_client.stderr, missing_client.stderr
        config.write_text(candidate.replace(
            f'# CONFIG_BUSYBOX_{prefix}_UDHCPD is not set',
            f'CONFIG_BUSYBOX_{prefix}_UDHCPD=y'))
        server = subprocess.run([
            'bash', str(ROOT / 'scripts/check-ap-profile.sh'), '--config', str(config)
        ], capture_output=True)
        assert server.returncode != 0, 'AP gate accepted BusyBox DHCP server'
        assert b'udhcpd' in server.stderr, server.stderr
    for package in ['dnsmasq-full', 'odhcpd-ipv6only', 'firewall4',
                    'nftables-json', 'kmod-nft-bridge', 'kmod-nf-conntrack-bridge',
                    'luci-theme-argon', 'luci-theme-naoki66']:
        config.write_text(valid + f'\nCONFIG_PACKAGE_{package}=y\n')
        bad = subprocess.run(['bash', str(ROOT / 'scripts/check-ap-profile.sh'),
                              '--config', str(config)], capture_output=True)
        assert bad.returncode != 0, f'AP gate accepted {package}'
    config.write_text(valid)
    source = (ROOT / 'include/image-commands.mk').read_text()
    definitions = source[source.index('compat_version='):source.index('define Build/append-metadata')]
    makefile = work / 'metadata.mk'
    makefile.write_text('''space := $(subst ,, )
comma := ,
SUPPORTED_DEVICES := gemtek,xr1710g
VERSION_DIST := ImmortalWrt
DEVICE_NAME := gemtek_xr1710g
''' + definitions + '\nall:\n\t@echo $(call metadata_json)\n')
    for enabled, expected in [('y', 'ap'), ('', 'router')]:
        metadata = json.loads(subprocess.check_output([
            'make', '-sf', str(makefile), f'CONFIG_PACKAGE_naoki66-ap-defaults={enabled}'
        ], text=True))
        assert metadata['firmware_variant'] == expected
        assert metadata['supported_devices'] == ['gemtek,xr1710g']
print('AP config: overlay, forbidden service gate and image metadata passed')
