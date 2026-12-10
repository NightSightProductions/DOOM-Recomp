// Encoders: ending them, and their order on the GPU.
#import <Metal/Metal.h>
#include "rn.h"
#include "rn_objects.h"
#include "rn_mtl.h"

bool rn_pass_pending_clears(RnCmd *cmd);
void rn_enc_end(RnCmd *cmd) {
    if (cmd->pend_rp) {   // a render pass never started: encode it only for its clears
        if (rn_pass_pending_clears(cmd)) rn_render_enc(cmd);
        else RN_RELEASE(cmd->pend_rp);
    }
    if (!cmd->enc) { cmd->enc_kind = RN_ENC_NONE; return; }
    rn_order_end(cmd->enc, cmd->enc_kind);
    [RN_OBJ(id<MTLCommandEncoder>, cmd->enc) endEncoding];
    RN_RELEASE(cmd->enc);
    cmd->enc_kind = RN_ENC_NONE;
}

// ---------------- GPU ordering between encoders ----------------
// The engine aliases memory (transient targets and buffer views placed over the same heap range through different
// objects) and orders that with pipeline barriers. Metal 4 tracks no hazards, so aliased writes and reads would be
// free to overlap. Every engine encoder waits for the previous one through one MTLFence and updates it when done:
// passes run in submission order on the GPU (the CPU never waits). RT_RN_NO_ORDER=1 turns it off.
static int order_live = -1;
static id<MTLFence> order_fence(void) {
    static id<MTLFence> f; static dispatch_once_t once;
    dispatch_once(&once, ^{
        f = [RN_OBJ(id<MTLDevice>, rn_gpu.mtl) newFence];
        if (order_live < 0) order_live = getenv("RT_RN_NO_ORDER") == NULL;
        RN_LOG("encoder ordering %s\n", order_live ? "on" : "off (RT_RN_NO_ORDER)");
    });
    return order_live ? f : nil;
}
#define M4_WORK (MTLStageDispatch | MTLStageBlit)
void rn_order_begin(void *enc, int kind) {
    id<MTLFence> f = order_fence(); if (!f || !enc) return;
    if (kind == RN_ENC_RENDER) [(__bridge id<MTL4RenderCommandEncoder>)enc waitForFence:f beforeEncoderStages:MTLStageVertex | MTLStageObject | MTLStageMesh];
    else { [(__bridge id<MTL4ComputeCommandEncoder>)enc waitForFence:f beforeEncoderStages:M4_WORK];
           rn_enc_after_queue(enc); }   // (and after everything committed before: the fence alone doesn't hold across command buffers)
}
void rn_order_end(void *enc, int kind) {
    id<MTLFence> f = order_fence(); if (!f || !enc) return;
    if (kind == RN_ENC_RENDER) [(__bridge id<MTL4RenderCommandEncoder>)enc updateFence:f afterEncoderStages:MTLStageFragment];
    else [(__bridge id<MTL4ComputeCommandEncoder>)enc updateFence:f afterEncoderStages:M4_WORK];
}
