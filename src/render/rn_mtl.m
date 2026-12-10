// Metal 4 (see rn_mtl.h)
#import <Metal/Metal.h>
#include <pthread.h>
#include "rn.h"
#include "rn_objects.h"
#include "rn_pipeline.h"
#include "rn_mtl.h"

static id<MTL4CommandQueue> q4;
static id<MTLDevice> dev(void) { return RN_OBJ(id<MTLDevice>, rn_gpu.mtl); }

bool rn_mtl_init(void) {
    if (!q4) q4 = [dev() newMTL4CommandQueue];
    return q4 != nil;
}
void *rn_mtl_queue4(void) { return (__bridge void *)q4; }
void rn_mtl_residency(void *set) { if (q4 && set) [q4 addResidencySet:RN_OBJ(id<MTLResidencySet>, set)]; }

// ---------------- command buffers ----------------
typedef void (^Done)(double, double, NSError *);
@interface RnCB4 : NSObject {
@public
    id<MTL4CommandBuffer> cb;
    id<MTL4CommandAllocator> alloc;
    NSMutableArray<Done> *done;
    uint64_t serial;
}
@end
@implementation RnCB4
@end

// allocators and command buffers come back to their pools once their work has run
static pthread_mutex_t pool_mu = PTHREAD_MUTEX_INITIALIZER;
static NSMutableArray *free_alloc, *free_cb;
static id pool_take(NSMutableArray *__strong *list) {
    pthread_mutex_lock(&pool_mu);
    id o = (*list).lastObject;
    if (o) [*list removeLastObject];
    pthread_mutex_unlock(&pool_mu);
    return o;
}
static void pool_give(NSMutableArray *__strong *list, id o) {
    pthread_mutex_lock(&pool_mu);
    if (!*list) *list = [NSMutableArray new];
    [*list addObject:o];
    pthread_mutex_unlock(&pool_mu);
}

// The command buffers that exist (recording, or committed and not finished), by creation order: a deferred release
// waits for every one that existed when it was asked for (they don't retain what they use, and the engine records
// some long before it submits them: a level load, a stalled frame).
static pthread_mutex_t live_mu = PTHREAD_MUTEX_INITIALIZER;
static uint64_t live[1024], live_next = 1; static uint32_t nlive;
static uint64_t live_add(void) {
    pthread_mutex_lock(&live_mu);
    uint64_t s = live_next++; if (nlive < 1024) live[nlive++] = s;
    pthread_mutex_unlock(&live_mu);
    return s;
}
static void live_remove(uint64_t s) {
    pthread_mutex_lock(&live_mu);
    for (uint32_t i = 0; i < nlive; i++) if (live[i] == s) { live[i] = live[--nlive]; break; }
    pthread_mutex_unlock(&live_mu);
}
static uint64_t live_oldest(uint64_t *next) {
    pthread_mutex_lock(&live_mu);
    uint64_t m = live_next; for (uint32_t i = 0; i < nlive; i++) if (live[i] < m) m = live[i];
    if (next) *next = live_next;
    pthread_mutex_unlock(&live_mu);
    return m;
}
void *rn_cb_new(void) {
    RnCB4 *w = [RnCB4 new];
    w->alloc = pool_take(&free_alloc) ?: [dev() newCommandAllocator];
    w->cb = pool_take(&free_cb) ?: [dev() newCommandBuffer];
    w->done = [NSMutableArray new];
    w->serial = live_add();
    [w->cb beginCommandBufferWithAllocator:w->alloc];
    return RN_RETAIN(w);
}
void rn_cb_done(void *cb, void (^h)(double, double, NSError *)) {
    if (!cb) return;
    [((__bridge RnCB4 *)cb)->done addObject:h];
}
static void recycle(RnCB4 *w) {
    live_remove(w->serial);
    [w->alloc reset];
    pool_give(&free_alloc, w->alloc);
    pool_give(&free_cb, w->cb);
    w->alloc = nil; w->cb = nil;
}
void rn_cb_commit(void *cb) {
    if (!cb) return;
    rn_resident_commit();   // what it uses that was made while it recorded
    RnCB4 *w = (__bridge_transfer RnCB4 *)cb;
    [w->cb endCommandBuffer];
    MTL4CommitOptions *o = [MTL4CommitOptions new];
    NSArray<Done> *hs = w->done;
    [o addFeedbackHandler:^(id<MTL4CommitFeedback> fb) {
        for (Done h in hs) h(fb.GPUStartTime, fb.GPUEndTime, fb.error);
        recycle(w);
    }];
    id<MTL4CommandBuffer> one = w->cb;
    [q4 commit:&one count:1 options:o];
}
void rn_cb_drop(void *cb) {
    if (!cb) return;
    RnCB4 *w = (__bridge_transfer RnCB4 *)cb;
    [w->cb endCommandBuffer];
    recycle(w);
}
void rn_queue_signal(void *event, uint64_t value) {
    [q4 signalEvent:RN_OBJ(id<MTLSharedEvent>, event) value:value];
}

// ---------------- encoders and bindings ----------------
static id<MTL4ArgumentTable> new_table(void) {
    static MTL4ArgumentTableDescriptor *d; static dispatch_once_t once;
    dispatch_once(&once, ^{
        d = [MTL4ArgumentTableDescriptor new];
        d.maxBufferBindCount = 31; d.maxTextureBindCount = 8; d.maxSamplerStateBindCount = 2;
    });
    NSError *err = nil;
    id<MTL4ArgumentTable> t = [dev() newArgumentTableWithDescriptor:d error:&err];
    if (!t) RN_LOG("Metal 4: argument table: %s\n", err.localizedDescription.UTF8String);
    return t;
}
void **rn_spare_tables(void) { static __thread void *at[3]; return at; }
static void *table(void **at, int stage) {   // unretained: the caller bridges it
    if (!at[stage]) at[stage] = RN_RETAIN(new_table());
    return at[stage];
}
#define TABLE(at, stage) ((__bridge id<MTL4ArgumentTable>)table((at) ? (at) : rn_spare_tables(), (stage)))

void *rn_cb_encoder(void *cb, int kind, MTLRenderPassDescriptor *rp, void **at) {
    id<MTL4CommandBuffer> b = ((__bridge RnCB4 *)cb)->cb;
    if (!at) at = rn_spare_tables();
    if (kind == RN_ENC_RENDER) {
        MTL4RenderPassDescriptor *d = [MTL4RenderPassDescriptor new];
        for (int i = 0; i < 8; i++) if (rp.colorAttachments[i].texture) d.colorAttachments[i] = rp.colorAttachments[i];
        if (rp.depthAttachment.texture) d.depthAttachment = rp.depthAttachment;
        if (rp.stencilAttachment.texture) d.stencilAttachment = rp.stencilAttachment;
        d.renderTargetWidth = rp.renderTargetWidth; d.renderTargetHeight = rp.renderTargetHeight;
        d.defaultRasterSampleCount = rp.defaultRasterSampleCount;
        d.visibilityResultBuffer = rp.visibilityResultBuffer; d.visibilityResultType = rp.visibilityResultType;
        id<MTL4RenderCommandEncoder> e = [b renderCommandEncoderWithDescriptor:d];
        if (!e) return NULL;
        [e setArgumentTable:TABLE(at, RN_VERT) atStages:MTLRenderStageVertex];
        [e setArgumentTable:TABLE(at, RN_FRAG) atStages:MTLRenderStageFragment];
        return RN_RETAIN(e);
    }
    id<MTL4ComputeCommandEncoder> e = [b computeCommandEncoder];
    if (!e) return NULL;
    [e setArgumentTable:TABLE(at, RN_COMP)];
    return RN_RETAIN(e);
}

void rn_bind_address(void *enc, void **at, int stage, uint64_t address, uint32_t index) {
    [TABLE(at, stage) setAddress:address atIndex:index];
}

#define M4_WORK (MTLStageDispatch | MTLStageBlit)
void rn_enc_barrier(void *enc, int kind) {
    if (!enc) return;
    if (kind != RN_ENC_RENDER)
        [RN_OBJ(id<MTL4ComputeCommandEncoder>, enc) barrierAfterEncoderStages:M4_WORK beforeEncoderStages:M4_WORK visibilityOptions:MTL4VisibilityOptionDevice];
}

// Everything committed to the queue before this (compute or blit) encoder has finished, and is visible,
// before the encoder's work starts: the order fence only orders encoders within one command buffer.
void rn_enc_after_queue(void *enc) {
    if (!enc || getenv("RT_RN_NO_QUEUE_BARRIER")) return;
    [RN_OBJ(id<MTL4ComputeCommandEncoder>, enc) barrierAfterQueueStages:M4_WORK | MTLStageVertex | MTLStageFragment
                                                          beforeStages:M4_WORK visibilityOptions:MTL4VisibilityOptionDevice];
}

// ---------------- deferred release ----------------
// kept two seconds: far longer than any frame in flight
typedef struct { void *obj; uint64_t t, cb; bool resident; } Deferred;   // cb: every command buffer before this one has to be gone
static Deferred *dq; static uint32_t dq_head, dq_n, dq_cap;   // a ring that grows: never released early (a level's
static pthread_mutex_t dq_mu = PTHREAD_MUTEX_INITIALIZER;     // streaming retires thousands of structures a second)
static void defer(void *obj, bool resident) {
    if (!obj) return;
    uint64_t now = rn_now(), next, oldest = live_oldest(&next);
    pthread_mutex_lock(&dq_mu);
    while (dq_n && now - dq[dq_head].t > 2000000000ull && dq[dq_head].cb <= oldest) {
        if (dq[dq_head].resident) rn_resident(dq[dq_head].obj, false);
        CFRelease(dq[dq_head].obj); dq_head = (dq_head + 1) % dq_cap; dq_n--;
    }
    if (dq_n == dq_cap) {
        uint32_t cap = dq_cap ? dq_cap * 2 : 4096; Deferred *n = malloc(cap * sizeof *n);
        for (uint32_t i = 0; i < dq_n; i++) n[i] = dq[(dq_head + i) % dq_cap];
        free(dq); dq = n; dq_cap = cap; dq_head = 0;
        if (cap > 4096) RN_LOG("deferred releases: %u pending\n", dq_n);
    }
    dq[(dq_head + dq_n++) % dq_cap] = (Deferred){obj, now, next, resident};
    pthread_mutex_unlock(&dq_mu);
}
void rn_defer_release(void *obj) { defer(obj, false); }
// a resident allocation: it stays in the residency set until it is released too (in flight work may still use it)
void rn_defer_retire(void *obj) { defer(obj, true); }

// ---------------- waiting for the GPU ----------------
// vkDeviceWaitIdle(device): everything submitted has run. The engine calls it before it frees and reallocates its
// resources (settings changes); command buffers don't keep what they use alive,
// so returning early let the GPU read freed memory (and hang).
void rn_wait_idle(void) {
    static id<MTLSharedEvent> ev; static uint64_t v;
    static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
    pthread_mutex_lock(&mu);
    if (!ev) ev = [dev() newSharedEvent];
    rn_queue_signal((__bridge void *)ev, ++v);
    uint64_t t0 = rn_now();
    if (![ev waitUntilSignaledValue:v timeoutMS:5000]) RN_LOG("device wait idle: timed out\n");
    static uint64_t total; total += rn_now() - t0;
    if (v <= 5 || v % 100 == 0) RN_LOG("device wait idle: %llu calls, %.1f ms waited in all\n", (unsigned long long)v, total / 1e6);
    pthread_mutex_unlock(&mu);
}
void I_vulkan_1_dll_vkDeviceWaitIdle(CPU *c) { rn_wait_idle(); RET(VK_SUCCESS); }
