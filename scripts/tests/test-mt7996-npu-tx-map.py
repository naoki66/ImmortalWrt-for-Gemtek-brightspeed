#!/usr/bin/env python3
"""Apply the mt76 patch stack and exercise its actual TX path with host stubs.

Usage: python3 scripts/tests/test-mt7996-npu-tx-map.py /path/to/pristine/mt76
Requires patch and a host C compiler. This is not a kernel or hardware test.
"""
import pathlib
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]

STUBS = r'''
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <limits.h>

typedef uint8_t u8;
enum { MT_BAND0, MT_BAND1, MT_BAND2 };
enum { DEV_PATH_MTK_WDMA = 9, MT7996_WTBL_STA = 1024 };
struct kernel_param { void *arg; };
struct kernel_param_ops {
    int (*set)(const char *, const struct kernel_param *);
    int (*get)(char *, const struct kernel_param *);
};
static int kstrtouint(const char *s, unsigned int base, unsigned int *out)
{
    char *end;
    unsigned long value;
    if (!s[0] || s[0] == '-') return -EINVAL;
    errno = 0;
    value = strtoul(s, &end, base);
    if (errno || value > UINT_MAX) return -ERANGE;
    if (end == s || (*end && strcmp(end, "\n"))) return -EINVAL;
    *out = value;
    return 0;
}
static int param_get_uint(char *out, const struct kernel_param *kp)
{
    return sprintf(out, "%u", *(unsigned int *)kp->arg);
}
#define module_param_cb(name, ops, arg, mode) \
    static const struct kernel_param test_param = { arg }; \
    static const struct kernel_param_ops *test_ops = ops; \
    enum { test_mode = mode }
#define MODULE_PARM_DESC(name, text)

struct mt76_dev { bool eagle, npu; };
struct mt7996_dev { struct mt76_dev mt76; void *hif2; };
struct ieee80211_hw { struct mt7996_dev *dev; };
struct ieee80211_vif { int unused; };
struct ieee80211_sta { void *drv_priv; };
struct mt7996_sta { int deflink_id; };
struct mt7996_sta_link {
    struct { bool sta; unsigned int idx; u8 phy_idx, amsdu; } wcid;
};
struct mt7996_vif_link { struct { u8 band_idx, idx; } mt76; };
struct mtk_wed_device { bool active; u8 wdma_idx; };
struct net_device_path_ctx { void *dev; };
struct net_device_path {
    int type;
    void *dev;
    struct { u8 wdma_idx, bss, queue, amsdu; unsigned int wcid; } mtk_wdma;
};
static const char *board;
static struct mt7996_sta_link station;
static struct mt7996_vif_link vif_link;
static struct mtk_wed_device wed;
static bool missing_link, missing_station;
static bool of_machine_is_compatible(const char *name)
{ return !strcmp(board, name); }
static bool is_mt7996(struct mt76_dev *dev) { return dev->eagle; }
static bool mt76_npu_device_active(struct mt76_dev *dev) { return dev->npu; }
static struct mt7996_dev *mt7996_hw_dev(struct ieee80211_hw *hw)
{ return hw->dev; }
static struct mt7996_vif_link *mt7996_vif_link(
    struct mt7996_dev *dev, struct ieee80211_vif *vif, int id)
{ (void)dev; (void)vif; (void)id; return missing_link ? NULL : &vif_link; }
static struct mt7996_sta_link *mt7996_sta_link(struct mt7996_sta *sta, int id)
{ (void)sta; (void)id; return missing_station ? NULL : &station; }
static struct mtk_wed_device *mt7996_sta_wed(
    struct mt7996_dev *dev, struct mt7996_sta_link *sta)
{ (void)dev; (void)sta; return &wed; }
static bool mtk_wed_device_active(struct mtk_wed_device *w)
{
#ifdef CONFIG_NET_MEDIATEK_SOC_WED
    return w->active;
#else
    (void)w;
    return false;
#endif
}
static bool mtk_wed_is_amsdu_supported(struct mtk_wed_device *w)
{ (void)w; return false; }
#define ieee80211_hw_check(hw, flag) ((void)(hw), false)
'''

CASES = r'''
int main(void)
{
    const char *boards[] = { "gemtek,xr1710g", "gemtek,xr1710g-ubi",
                             "gemtek,w1700k-ubi", "airoha,an7581-evb" };
    const int legacy[] = { 0, 1, 1 }, aligned[] = { 1, 0, 0 };
    struct mt7996_dev dev = {0};
    struct ieee80211_hw hw = { &dev };
    struct mt7996_sta msta = {0};
    struct ieee80211_sta sta = { &msta };
    struct ieee80211_vif vif = {0};
    unsigned int cases = 0;
    char value[8];

    assert(npu_tx_band_map == 2);
    assert(test_mode == 0444);
    assert(!test_ops->set("0", &test_param));
    assert(test_ops->get(value, &test_param) == 1 && !strcmp(value, "0"));
    const char *invalid[] = { "1", "3", "-1", "garbage", "4294967296" };
    for (unsigned int i = 0; i < sizeof(invalid)/sizeof(invalid[0]); i++) {
        assert(test_ops->set(invalid[i], &test_param) < 0);
        assert(npu_tx_band_map == 0);
    }

    for (int b = 0; b < 4; b++)
    for (int dual = 0; dual < 2; dual++)
    for (int npu = 0; npu < 2; npu++)
    for (int eagle = 0; eagle < 2; eagle++)
    for (int w = 0; w < 2; w++)
    for (int mode = 0; mode < 2; mode++)
    for (int band = 0; band < 3; band++) {
        struct net_device_path_ctx ctx = { &dev };
        struct net_device_path path = {0};
        board = boards[b];
        dev.hif2 = dual ? &dev : NULL;
        dev.mt76.npu = npu;
        dev.mt76.eagle = eagle;
        wed.active = w;
        wed.wdma_idx = 7;
        assert(!test_ops->set(mode ? "2" : "0", &test_param));
        station.wcid.sta = true;
        station.wcid.idx = 123;
        station.wcid.phy_idx = band;
        vif_link.mt76.band_idx = band;
        vif_link.mt76.idx = 9;
        bool wed_active = mtk_wed_device_active(&wed);
        int ret = mt7996_net_fill_forward_path(&hw, &vif, &sta, &ctx, &path);
        if (!npu && !wed_active) {
            assert(ret == -ENODEV && ctx.dev == &dev);
        } else {
            int expected = band;
            if (wed_active) expected = 7;
            else if (eagle && npu)
                expected = b < 2 && dual && mode ? aligned[band] : legacy[band];
            assert(ret == 0 && path.mtk_wdma.wdma_idx == expected);
            assert(path.type == DEV_PATH_MTK_WDMA && path.dev == &dev);
            assert(path.mtk_wdma.bss == 9 && path.mtk_wdma.wcid == 123);
            assert(path.mtk_wdma.queue == 0 && path.mtk_wdma.amsdu == 0);
            assert(ctx.dev == NULL);
        }
        cases++;
    }
    struct net_device_path_ctx ctx = { &dev };
    struct net_device_path path = {0};
    board = boards[0];
    dev.hif2 = &dev;
    dev.mt76.eagle = dev.mt76.npu = true;
    wed.active = false;
    station.wcid.phy_idx = MT_BAND0;
    vif_link.mt76.band_idx = MT_BAND1;
    assert(!test_ops->set("2", &test_param));
    assert(!mt7996_net_fill_forward_path(&hw, &vif, &sta, &ctx, &path));
    assert(path.mtk_wdma.wdma_idx == 1);
    station.wcid.phy_idx = MT_BAND2;
    vif_link.mt76.band_idx = MT_BAND0;
    assert(!mt7996_net_fill_forward_path(&hw, &vif, &sta, &ctx, &path));
    assert(path.mtk_wdma.wdma_idx == 0);
    assert(!test_ops->set("0", &test_param));
    assert(!mt7996_net_fill_forward_path(&hw, &vif, &sta, &ctx, &path));
    assert(path.mtk_wdma.wdma_idx == 1);
    missing_link = true;
    assert(mt7996_net_fill_forward_path(&hw, &vif, &sta, &ctx, &path) == -EIO);
    missing_link = false;
    missing_station = true;
    assert(mt7996_net_fill_forward_path(&hw, &vif, &sta, &ctx, &path) == -EIO);
    missing_station = false;
    station.wcid.sta = false;
    assert(mt7996_net_fill_forward_path(&hw, &vif, &sta, &ctx, &path) == -EIO);
    station.wcid.sta = true;
    station.wcid.idx = MT7996_WTBL_STA + 1;
    assert(mt7996_net_fill_forward_path(&hw, &vif, &sta, &ctx, &path) == -EIO);
    printf("TX mapping: %u cases, parameter validation and error paths passed\n", cases);
}
'''


def function(source, name):
    start = source.index(name + '(')
    start = source.rfind('\n', 0, source.rfind('\n', 0, start)) + 1
    opening = source.index('{', start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    pristine = pathlib.Path(sys.argv[1]).resolve()
    with tempfile.TemporaryDirectory(prefix='mt7996-tx-map-') as directory:
        work = pathlib.Path(directory)
        for profile in ('1710.config', '1710-ap.config'):
            config = work / profile
            subprocess.run([
                'bash', str(ROOT / 'scripts/prepare-firmware-config.sh'),
                str(ROOT / profile), str(config)
            ], check=True)
            symbols = dict(line.split('=', 1) for line in config.read_text().splitlines()
                           if line.startswith('CONFIG_') and '=' in line)
            for symbol in ('CONFIG_PACKAGE_kmod-mt7996e',
                           'CONFIG_PACKAGE_MT7996_NPU', 'CONFIG_KERNEL_NET_AIROHA_NPU'):
                assert symbols.get(symbol) == 'y', f'{profile}: missing {symbol}'
        print('XR1710G router/AP: shared MT7996 NPU configuration passed', flush=True)
        source_dir = work / 'mt76'
        shutil.copytree(pristine, source_dir)
        patches = sorted((ROOT / 'package/kernel/mt76/patches').glob('*.patch'))
        for patch in patches:
            result = subprocess.run([
                'patch', '-p1', '--batch', '--fuzz=0', '-i', str(patch)
            ], cwd=source_dir, text=True, capture_output=True)
            if result.returncode:
                raise SystemExit(f'{patch.name}:\n{result.stdout}{result.stderr}')
        print(f'mt76: all {len(patches)} patches applied without fuzz', flush=True)
        source = (source_dir / 'mt7996/main.c').read_text()
        controls = source[source.index('static unsigned int npu_tx_band_map'):
                          source.index('int mt7996_run(')]
        harness = work / 'tx-map.c'
        harness.write_text(STUBS + controls + function(
            source, 'mt7996_net_fill_forward_path') + CASES)
        for wed in (False, True):
            binary = work / ('test-wed' if wed else 'test-no-wed')
            command = ['cc', '-std=gnu11', '-Wall', '-Wextra', '-Werror']
            if wed:
                command.append('-DCONFIG_NET_MEDIATEK_SOC_WED')
            subprocess.run(command + [str(harness), '-o', str(binary)], check=True)
            subprocess.run([str(binary)], check=True)


if __name__ == '__main__':
    main()
