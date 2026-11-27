#!/usr/bin/env python3
"""Exercise the actual patched NPU dequeue function with host ownership stubs.

Usage: python3 scripts/tests/test-mt76-npu-rx.py /path/to/patched/mt76
Run package/kernel/mt76/prepare first. Requires a host C compiler.
This checks software queue/page ownership, not DMA ordering on real hardware.
"""
import pathlib
import subprocess
import sys
import tempfile


STUBS = r'''
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef uint32_t u32;
#define SLOTS 32
#define NPU_RX_DMA_DESC_DONE_MASK (1U << 31)
#define NPU_RX_DMA_DESC_CUR_LEN_MASK 0xffffU
#define NPU_RX_DMA_PKT_COUNT_MASK 0xffU
#define FIELD_GET(mask, value) (((value) & (mask)) >> __builtin_ctz(mask))
#define READ_ONCE(value) (value)
#define unlikely(value) (value)
#define max_t(type, a, b) ((type)(a) > (type)(b) ? (type)(a) : (type)(b))
#define ARRAY_SIZE(array) (sizeof(array) / sizeof((array)[0]))

struct page { char data[2048]; unsigned int returned; };
struct skb_shared_info { int nr_frags; struct page *frags[MAX_SKB_FRAGS]; };
struct sk_buff { struct page *head; unsigned int len; struct skb_shared_info sh; };
struct airoha_npu_rx_dma_desc { u32 ctrl, info; };
struct mt76_queue_entry { char *buf; uintptr_t dma_addr[1]; int dma_len[1]; };
struct mt76_queue {
    struct airoha_npu_rx_dma_desc *desc;
    struct mt76_queue_entry *entry;
    int tail, queued, ndesc, buf_size;
    void *page_pool;
};
struct mt76_dev { void *dma_dev; };
static struct page pages[SLOTS];
static struct airoha_npu_rx_dma_desc descriptors[SLOTS];
static struct mt76_queue_entry entries[SLOTS];
static struct sk_buff packet;
static int returned, synced, barriers;
static bool fail_alloc;

static void dma_rmb(void) { barriers++; }
static int page_pool_get_dma_dir(void *pool) { (void)pool; return 0; }
static void dma_sync_single_for_cpu(void *dev, uintptr_t addr, int len, int dir)
{ (void)dev; (void)addr; (void)len; (void)dir; synced++; }
static struct page *virt_to_head_page(void *buf) { return (struct page *)buf; }
static char *page_address(struct page *page) { return page->data; }
static void mt76_put_page_pool_buf(void *buf, bool direct)
{
    struct page *page = buf;
    (void)direct;
    assert(page >= pages && page < pages + SLOTS);
    assert(page->returned++ == 0);
    returned++;
}
static struct sk_buff *napi_build_skb(void *buf, int size)
{
    (void)size;
    if (fail_alloc) return NULL;
    packet.head = buf;
    return &packet;
}
static void __skb_put(struct sk_buff *skb, int len) { skb->len += len; }
static void skb_reset_mac_header(struct sk_buff *skb) { (void)skb; }
static void skb_mark_for_recycle(struct sk_buff *skb) { (void)skb; }
static struct skb_shared_info *skb_shinfo(struct sk_buff *skb) { return &skb->sh; }
static void skb_add_rx_frag(struct sk_buff *skb, int n, struct page *page,
                           long offset, int len, int size)
{
    assert(n >= 0 && n < MAX_SKB_FRAGS && offset == 0);
    (void)size;
    skb->sh.frags[n] = page;
    skb->sh.nr_frags++;
    skb->len += len;
}
'''

CASES = r'''
static struct mt76_queue setup(int tail, int count)
{
    memset(pages, 0, sizeof(pages));
    memset(&packet, 0, sizeof(packet));
    returned = synced = barriers = 0;
    fail_alloc = false;
    for (int i = 0; i < SLOTS; i++) {
        entries[i] = (struct mt76_queue_entry){
            .buf = pages[i].data, .dma_addr = { (uintptr_t)&pages[i] },
            .dma_len = { 1800 }
        };
        descriptors[i] = (struct airoha_npu_rx_dma_desc){
            .ctrl = NPU_RX_DMA_DESC_DONE_MASK | 64, .info = 0x1000U + i
        };
    }
    descriptors[tail].info = count;
    return (struct mt76_queue){
        .desc = descriptors, .entry = entries, .tail = tail,
        .queued = SLOTS - 1, .ndesc = SLOTS, .buf_size = 2048
    };
}

int main(void)
{
    struct mt76_dev dev = {0};
    unsigned int cases = 0;
    u32 info;
    for (int tail = 0; tail < SLOTS; tail++) {
        for (int count = 0; count <= SLOTS; count++) {
            int frames = count ? count : 1;
            for (int oom = 0; oom < 2; oom++) {
                struct mt76_queue q = setup(tail, count);
                fail_alloc = oom;
                struct sk_buff *skb = mt76_npu_dequeue(&dev, &q, &info);
                int consumed = frames >= SLOTS ? 1 : frames;
                bool dropped = oom || frames > MAX_SKB_FRAGS + 1;
                assert(q.tail == (tail + consumed) % SLOTS);
                assert(q.queued == SLOTS - 1 - consumed);
                assert(synced == consumed);
                if (dropped) {
                    assert(!skb && returned == consumed);
                    for (int i = 0; i < consumed; i++)
                        assert(!q.entry[(tail + i) % SLOTS].buf);
                } else {
                    assert(skb && !returned);
                    assert(skb->len == (unsigned int)frames * 64);
                    assert(skb->sh.nr_frags == frames - 1);
                    assert(skb->head == &pages[tail]);
                    for (int i = 1; i < frames; i++)
                        assert(skb->sh.frags[i - 1] == &pages[(tail + i) % SLOTS]);
                    assert(info == descriptors[(tail + frames - 1) % SLOTS].info);
                }
                cases++;
            }
        }
        for (int mode = 0; mode < 4; mode++) {
            struct mt76_queue q = setup(tail, 3);
            if (mode == 0) q.queued = 0;
            if (mode == 1) descriptors[tail].ctrl = 64;
            if (mode == 2) descriptors[(tail + 2) % SLOTS].ctrl = 64;
            if (mode == 3) q.queued = 2;
            int queued = q.queued;
            assert(!mt76_npu_dequeue(&dev, &q, &info));
            assert(q.tail == tail && q.queued == queued);
            assert(!returned && !synced);
            if (mode < 2) assert(!barriers);
            cases++;
        }
    }
    printf("NPU RX: %u ownership/wrap/OOM cases passed (MAX_SKB_FRAGS=%d)\n",
           cases, MAX_SKB_FRAGS);
}
'''


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    source = (pathlib.Path(sys.argv[1]) / 'npu.c').read_text()
    start = source.index('static struct sk_buff *mt76_npu_dequeue(')
    end = source.index('\nvoid mt76_npu_check_ppe(', start)
    with tempfile.TemporaryDirectory(prefix='mt76-npu-rx-') as directory:
        work = pathlib.Path(directory)
        harness = work / 'rx.c'
        harness.write_text(STUBS + source[start:end] + CASES)
        for fragments in (2, 17):
            binary = work / f'rx-{fragments}'
            subprocess.run([
                'cc', '-std=gnu11', '-Wall', '-Wextra', '-Werror',
                '-Wno-sign-compare', '-Wno-unused-function',
                '-fsanitize=address,undefined',
                f'-DMAX_SKB_FRAGS={fragments}', str(harness), '-o', str(binary)
            ], check=True)
            subprocess.run([str(binary)], check=True)


if __name__ == '__main__':
    main()
