// Metal 4 (rn_mtl.m): every Apple Silicon Mac with macOS 26 has it (MTLGPUFamilyMetal4).
//   command buffers   long-lived buffers over pooled allocators, committed to the Metal 4 queue; handlers run from
//                     the commit feedback.
//   encoders          render and compute encoders only: blits are on compute encoders.
//   bindings          argument tables (one per stage) by GPU address; bytes go through the argument ring; there is no
//                     useResource (everything is in the residency set).
// Metal 4 has no hazard tracking: encoders are ordered by the order fence (rn_order.m) and the engine's barriers
// become memory barriers.
#pragma once
#import <Metal/Metal.h>
#include <stdbool.h>
#include <stdint.h>

bool rn_mtl_init(void);                // when the GPU is opened: makes the Metal 4 queue (false: none)
void *rn_mtl_queue4(void);             // id<MTL4CommandQueue> (Metal 4)
void rn_mtl_residency(void *set);      // a residency set for the Metal 4 queue

// command buffers: retained handles (an RnCB4 wrapping an id<MTL4CommandBuffer>)
void *rn_cb_new(void);
void rn_cb_done(void *cb, void (^h)(double gpu_start, double gpu_end, NSError *err));   // when it has run, in order added
void rn_cb_commit(void *cb);           // commits and releases the handle
void rn_cb_drop(void *cb);
void rn_queue_signal(void *event, uint64_t value);   // once everything committed so far has run
// encoders (+1). kind: RN_ENC_*. at: three argument tables (vertex, fragment, compute) bound to the encoder on Metal 4,
// made on first use (NULL: the calling thread's spare set, for encoders that open and end in one place)
void *rn_cb_encoder(void *cb, int kind, MTLRenderPassDescriptor *rp, void **at);
void **rn_spare_tables(void);
// bindings (stage: RN_VERT, RN_FRAG, RN_COMP)
// (objects are passed unretained: these run several times per draw, on every draw thread)
void rn_bind_address(void *enc, void **at, int stage, uint64_t address, uint32_t index);
// a memory barrier inside a compute (or blit) encoder
void rn_enc_barrier(void *enc, int kind);
void rn_enc_after_queue(void *enc);   // after everything committed before (rn_mtl.m)
// an object the GPU may still use (command buffers don't retain): released some frames later
void rn_defer_release(void *obj);
// a resident allocation (+1) the GPU may still use: out of the residency set and released some frames later
void rn_defer_retire(void *obj);
