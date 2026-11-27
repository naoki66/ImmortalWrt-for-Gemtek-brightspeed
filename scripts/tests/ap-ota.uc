/* Appended to the patched rpcd backend by test-ap-ota.py, before its dispatch.
 * Runs in a disposable OpenWrt container with real ucode, UCI and fwtool. */
let assertions = 0;
mkdir(RUN_DIR);
function expect(value, message) {
	assertions++;
	if (!value) die('FAIL: ' + message + '\n');
}
const router_name = 'immortalwrt-naoki66-20261126-12345678-airoha-an7581-gemtek_xr1710g-squashfs-sysupgrade.itb';
const ap_name = replace(router_name, '-airoha-', '-ap-airoha-');
const router = { token: 'gemtek_xr1710g', variant: 'router', version: '20261125-abcdef12', date: '20261125', commit: 'abcdef12' };
const ap = { ...router, variant: 'ap' };
expect(matches_firmware(ap_name, ap), 'AP accepts AP');
expect(!matches_firmware(router_name, ap), 'AP rejects router');
expect(matches_firmware(router_name, router), 'router accepts router');
expect(!matches_firmware(ap_name, router), 'router rejects AP');
expect(!match(ap_name, /-([0-9]{8})-([0-9a-f]{6,40})-airoha-an7581-([a-z0-9_-]+)-squashfs-sysupgrade\.itb$/), 'old OTA skips AP');
expect(!matches_firmware(replace(ap_name, 'xr1710g', 'xr1710g-ubi'), ap), 'reject different flash layout');
expect(!matches_firmware(replace(ap_name, '-ap-', '-unknown-'), ap), 'reject unknown flavor');
expect(!matches_firmware(ap_name, { ...ap, variant: 'unknown' }), 'unknown local flavor fails closed');
expect(!image_metadata_matches({}, ap), 'legacy metadata cannot become AP by renaming');
expect(image_metadata_matches({}, router), 'legacy router metadata remains supported');
expect(!image_metadata_matches({ firmware_variant: 'ap' }, router), 'router rejects AP metadata');
expect(image_metadata_matches({ firmware_variant: 'ap' }, ap), 'AP metadata accepted');
expect(!image_metadata_matches(null, router), 'missing metadata rejected');
expect(checksum_seed(ap) === '1710-ap.config', 'AP checksums are separate');
expect(checksum_seed(router) === '1710.config', 'router checksum seed unchanged');

const sha = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
fake_releases = [
	{ id: 3, body: 'OTA: config-epoch=1', published_at: '2026-11-26T04:00:00Z', assets: [ { name: router_name, digest: 'sha256:' + sha } ] },
	{ id: 2, body: 'OTA: config-epoch=1', published_at: '2026-11-26T03:00:00Z', assets: [ { name: ap_name, digest: 'sha256:' + sha } ] }
];
fake_checksum_text = sha + '  ' + ap_name + '\n';
const image_only = collect_release('test/repo', 'https://test.invalid', ap, ap.token).latest;
expect(image_only.name === ap_name, 'mixed releases choose AP');
expect(image_only.sha256 === sha && checksum_requested === '', 'firmware-only release uses GitHub asset digest without checksum attachments');
expect(collect_release('test/repo', 'https://test.invalid', router, router.token).latest.name === router_name, 'mixed releases choose router');
fake_releases = [ fake_releases[0] ];
expect(collect_release('test/repo', 'https://test.invalid', ap, ap.token).latest == null, 'no AP release means no fallback');
fake_releases = [ { id: 4, assets: [ { name: ap_name }, { name: 'sha256sums-1710-ap.config', browser_download_url: 'https://test.invalid/ap-sums' } ] } ];
expect(collect_release('test/repo', 'https://test.invalid', ap, ap.token).latest.sha256 === sha && checksum_requested !== '', 'AP checksum fallback');
fake_releases[0].assets[1].name = 'sha256sums';
checksum_requested = '';
expect(collect_release('test/repo', 'https://test.invalid', ap, ap.token).latest.sha256 === sha && checksum_requested !== '', 'AP accepts image-only checksums without a manifest or config asset');
fake_releases[0].prerelease = true;
expect(collect_release('test/repo', 'https://test.invalid', ap, ap.token).latest == null, 'prerelease excluded by default');

function cache(current, name) {
	return { data: { current: current, latest: { name: name } } };
}
expect(prepare_cache(cache(router, router_name), ap) == null, 'router cache invalid on AP');
expect(prepare_cache(cache(ap, router_name), ap) == null, 'same-image cache with wrong asset rejected');
expect(prepare_cache(cache(ap, ap_name), router) == null, 'AP cache invalid on router');
expect(prepare_cache(cache(ap, ap_name), ap) != null, 'valid AP cache survives');
const legacy = { ...router };
delete legacy.variant;
expect(prepare_cache(cache(legacy, router_name), router) != null, 'legacy router cache accepted');
expect(prepare_cache(cache(legacy, router_name), ap) == null, 'legacy cache rejected on AP');

mkdir('/rom'); mkdir('/rom/usr'); mkdir('/rom/usr/share'); mkdir('/rom/usr/share/naoki66-firmware');
mkdir('/usr/share/naoki66-firmware');
unlink('/rom' + VARIANT_FILE);
writefile(VARIANT_FILE, 'ap\n');
expect(firmware_variant() === 'router', 'overlay cannot change router identity');
writefile('/rom' + VARIANT_FILE, 'ap\n');
writefile(VARIANT_FILE, 'router\n');
expect(firmware_variant() === 'ap', 'restored overlay cannot change AP identity');

mkdir('/tmp/sysinfo');
writefile('/tmp/sysinfo/board_name', 'gemtek,xr1710g\n');
writefile('/etc/openwrt_release', "DISTRIB_RELEASE='20261125-abcdef12'\n");
mkdir(DOWNLOAD_DIR);
const image = DOWNLOAD_DIR + '/' + ap_name;
const metafile = DOWNLOAD_DIR + '/meta.json';
writefile(image, 'test image payload\n');
writefile(metafile, '{"firmware_variant":"ap","supported_devices":["gemtek,xr1710g"]}');
let fd = popen('fwtool -I ' + shellquote(metafile) + ' ' + shellquote(image), 'r');
fd.close();
fd = popen('sha256sum ' + shellquote(image), 'r');
const image_sha = split(trim(fd.read('all')), /\s+/)[0]; fd.close();
writefile(image + '.result', 'ok\n' + image_sha + '\n');
const download_state = { state: 'done', variant: 'ap', name: ap_name, path: image, result: image + '.result', sha256: image_sha, policy_version: 1, config_policy: {}, wipe: true };
function save_state(changes) { write_json_file(DOWNLOAD_FILE, { ...download_state, ...changes }); }
save_state({ variant: 'router' });
expect(!upgrade({}).ok, 'wrong-flavor download state rejected');
save_state({ name: router_name });
expect(!upgrade({}).ok, 'wrong-flavor cached filename rejected');
save_state({ sha256: sha });
expect(!upgrade({}).ok, 'wrong checksum rejected');
save_state({});
expect(download_status().state === 'done', 'valid download fixture is complete');
writefile(image, 'replaced after download\n');
expect(!upgrade({}).ok, 'replaced downloaded file rejected by rehash');
writefile(image, 'test image payload\n');
writefile(metafile, '{"firmware_variant":"router"}');
fd = popen('fwtool -I ' + shellquote(metafile) + ' ' + shellquote(image), 'r'); fd.close();
fd = popen('sha256sum ' + shellquote(image), 'r');
const renamed_sha = split(trim(fd.read('all')), /\s+/)[0]; fd.close();
writefile(image + '.result', 'ok\n' + renamed_sha + '\n');
save_state({ sha256: renamed_sha });
const renamed = upgrade({});
expect(!renamed.ok && index(renamed.error, '内嵌类型') >= 0, 'renamed router image rejected by embedded identity: ' + sprintf('%J', renamed));

writefile(image, 'test image payload\n');
writefile(metafile, '{"firmware_variant":"ap","supported_devices":["gemtek,xr1710g"]}');
fd = popen('fwtool -I ' + shellquote(metafile) + ' ' + shellquote(image), 'r'); fd.close();
writefile(image + '.result', 'ok\n' + image_sha + '\n');
save_state({});
/* No real flash is possible in this container; exercise the final branch. */
writefile('/sbin/sysupgrade', '#!/bin/sh\n[ ! -f /tmp/reject-image ] || exit 1\nexit 0\n');
fd = popen('chmod +x /sbin/sysupgrade', 'r'); fd.close();
writefile('/tmp/reject-image', '1');
expect(!upgrade({ keep_config: false }).ok, 'sysupgrade compatibility failure blocks OTA');
unlink('/tmp/reject-image');
expect(upgrade({ keep_config: false }).ok, 'valid AP can upgrade with reset');
expect(upgrade({ keep_config: true }).ok, 'valid AP can preserve configuration');
expect(readfile(CONFIG_EPOCH_FILE) === '0\n', 'unknown configuration epoch preserved explicitly');

write_json_file(CACHE_FILE, { checked_at: time(), data: { ok: true, current: device_info(), latest: { name: ap_name, sha256: null } } });
const no_sha = download({ name: ap_name, wipe: true });
expect(!no_sha.ok && index(no_sha.error, 'SHA256') >= 0, 'missing published checksum blocks download');
print('AP OTA: ' + assertions + ' assertions passed\n');
