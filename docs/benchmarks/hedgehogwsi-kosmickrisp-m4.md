# HedgehogWSI v0.6.2 KosmicKrisp Evaluation & Benchmarks (Issue #22)

**24 December 2026** · Apple M4 Mac mini (10-core GPU, 16 GiB unified memory) · macOS 27.3.1 (Build 26C91, SDK 27.3, Metal 4) · 1920×1080 @ 60.00 Hz display

This report documents the opt-in `make kosmickrisp-hedgehog` build integrating [HedgehogWSI v0.6.2](https://github.com/masterhej/HedgehogWSI/tree/v0.6.2/upstream/kosmickrisp)'s decoupled Metal WSI presenter with DOOM Recomp's Recomp-Framework KosmicKrisp patches, together with Metal API validation and independent Apple M4 benchmarks on both real DOOM (2016) gameplay and controlled synthetic Vulkan/Metal workloads.

Raw sanitized measurements are stored in [data/m4_2026-12-24_results.json](data/m4_2026-12-24_results.json).

## Summary

- **Opt-in & zero overhead when disabled:** `make kosmickrisp` and `build/kosmickrisp` remain unchanged. `make kosmickrisp-hedgehog` stages into `build/kosmickrisp-hedgehog`, and the decoupled presenter defaults to `MESA_VK_WSI_METAL_DECOUPLED=false`. With `DECOUPLED=false`, throughput matches the matched stock Mesa build within noise (`72.5` vs `72.5` FPS at 1080p; `97.7` vs `98.0` FPS at 720p; `540.0` vs `539.9` FPS synthetic).
- **Compatibility fixes for DOOM (2016):**
  1. `0001-wsi-metal-legacy-present-compat.patch` (local): restores `#include <stdlib.h>`, disables framebuffer-only drawables under `MESA_KK_LEGACY_PRESENT`, and conservatively disables the decoupled presenter when `MESA_KK_LEGACY_PRESENT` is set (the variable `framework/runtime/vulkan.c` sets when Steam injects `gameoverlayrenderer.dylib`).
  2. **2-image decoupled swapchain support (upstreamed in HedgehogWSI v0.6.2):** During initial testing against HedgehogWSI v0.6.1, DOOM (2016) aborted on launch under `MESA_VK_WSI_METAL_DECOUPLED=true` (`FATAL ERROR: getSwapchainImagesKHR failed with error (VK_SUCCESS)`) because id Tech 6 requests `minImageCount = 2` and asserts `vkGetSwapchainImagesKHR == 2`, whereas v0.6.1 clamped decoupled swapchains to `[3, 8]`. That fix was upstreamed into HedgehogWSI `v0.6.2` (`CLAMP(..., 2u, WSI_METAL_MAX_IMAGES)`), which produces a **bit-for-bit identical** `libvulkan_kosmickrisp.dylib` (SHA-256 `99f7abae43300fd886f6ceab847654660564fe36a50fba6f071833323cafb065`) without needing a second local compatibility patch.
- **Real DOOM (2016) Campaign Level 1 ("The UAC") on base Apple M4 (10-core GPU):**
  - **1920×1080 Fullscreen, VSync Off (`IMMEDIATE`):** steady-state mean submitted FPS improves from `72.5` → **`74.0` FPS** (**+2.1%**, median `74.8` → **`77.2` FPS**, **+3.2%**, per-window gains up to **+4.0%**, keeping the heaviest W7 window above 60 FPS: `59.5` → `60.8` FPS).
  - **1280×720 Windowed, VSync Off (`IMMEDIATE`):** steady-state mean improves from `97.7` → **`101.2` FPS** (**+3.6%**, peak W5 window `113.8` → **`121.2` FPS**, **+6.5%**, max `122.8` FPS).
  - **1920×1080 Adaptive VSync (`+r_swapInterval -1`):** `59.1` → **`59.3` FPS** mean (median `60.0` FPS; late-frame floor `56.8` → `57.3` and `58.6` → `59.1`).
  - **1920×1080 VSync On (`+r_swapInterval 1`, `FIFO` control):** `59.0` FPS median (`51.2–51.5` mean, `30.0–60.0` range) — untouched across all three builds.
  - **Trade-off:** median worst single frame time per 5 s window rose slightly on GPU-bound real DOOM (`16.27` → `16.98 ms` at 1080p; `12.59` → `13.58 ms` at 720p) because the Metal 3 copy pass shares GPU time under load.
- **Why base M4 gains are smaller than the issue #22 M1 Max anecdote:** Synthetic fill-scaling on the same M4 proves the exact crossover. When WSI/`nextDrawable` waits dominate (`fill=1`), decoupling cuts `vkAcquireNextImageKHR` wait **15×–30×** and boosts submitted FPS **+36% to +147%** (`1% low` **+42% to +192%**). Under heavy GPU saturation (`fill=4` / `fill=8`), acquire wait still drops **90×+**, while net throughput levels off (`+0.8%` / `-1.6%`). On a 10-core M4, DOOM at 1080p (~75 FPS) is primarily GPU-bound; higher-core Apple Silicon GPUs running DOOM well above 100–140 FPS have more WSI headroom to gain.

## Build & Usage

### Build the opt-in driver

```bash
make kosmickrisp-hedgehog
```

This clones pinned upstream Mesa (`cad5ef5553b83009f6e5c805011b653bd72a46db`) and HedgehogWSI `v0.6.2` (`6e23634eb583f58debe2e1729dc7b5fba7b535d7`) into separate directories under `external/`, applies HedgehogWSI's 3 Metal WSI patches, all 5 Recomp-Framework Mesa patches, and the Steam-overlay compatibility patch in `scripts/kosmickrisp-hedgehog/`, compiles with `MACOS_MIN=26.0`, and stages into `build/kosmickrisp-hedgehog` without overwriting `build/kosmickrisp`.

### Run side-by-side against the standard build

Setting `VK_DRIVER_FILES` bypasses the runtime's automatic bundled loader and `drirc.d` discovery in `framework/runtime/vulkan.c`. Set `RT_VULKAN_LIB` and `DRIRC_CONFIGDIR` explicitly so both runs use the exact same Vulkan loader and driconf rules:

```bash
RT_VULKAN_LIB="$PWD/build/kosmickrisp-hedgehog/libvulkan.1.dylib" \
VK_DRIVER_FILES="$PWD/build/kosmickrisp-hedgehog/kosmickrisp_icd.json" \
DRIRC_CONFIGDIR="$PWD/build/kosmickrisp-hedgehog/drirc.d" \
MESA_VK_WSI_METAL_DECOUPLED=true \
./build/boot orig.exe "/path/to/DOOM" +com_skipIntroVideo 1
```

To bundle the driver into `build/DOOM.app` instead of `build/kosmickrisp`:

```bash
make kosmickrisp-hedgehog KK_HEDGEHOG_STAGE=build/kosmickrisp
make app
```

Even when bundled, the decoupled presenter remains **off by default** until `MESA_VK_WSI_METAL_DECOUPLED=true` is set at runtime (or configured in NSR via `python3 framework/tools/nsr.py set-env --appid 379720 MESA_VK_WSI_METAL_DECOUPLED=true`).

## Verified Revisions & Controls

| Component | Revision / Checksum |
| --- | --- |
| DOOM-Recomp base | `89546e9d9f38826052cea94bfa0afd82b21948d7` |
| Recomp-Framework submodule | `480b34a5f152b5fe9e796368ee479f5d0610a162` (unmodified) |
| Mesa (both Stock & Hedgehog builds) | `cad5ef5553b83009f6e5c805011b653bd72a46db` |
| HedgehogWSI (pinned in `make kosmickrisp-hedgehog`) | `v0.6.2` (`6e23634eb583f58debe2e1729dc7b5fba7b535d7`, upstreamed from `v0.6.1` + 2-image patch) |
| Deployment target | macOS `26.0` (`-mmacosx-version-min=26.0`) |
| Vulkan loader (`libvulkan.1.dylib`, identical across all runs) | SHA-256 `6453921b5e0562364d60a4d742fb2db12c3e4e8c2ac2fb6d5938b6453a644208` |
| Stock + 5 framework patches driver | SHA-256 `ae9d0a38dc67109ee2efdcc0e93933aeda7d50d8edd7ece136e8e663e331d232` |
| HedgehogWSI v0.6.2 + 5 framework + 1 compat driver (bit-for-bit identical to benchmarked binary) | SHA-256 `99f7abae43300fd886f6ceab847654660564fe36a50fba6f071833323cafb065` |
| Compiler warnings in touched KosmicKrisp / WSI files | `0` |

## Metal API Validation & Correctness (`MTL_DEBUG_LAYER=1`)

All validation tests ran on Apple M4 with `MTL_DEBUG_LAYER=1` enabled (disabled for timed runs):

| Test Suite | Configuration | Result | Key Assertions |
| --- | --- | --- | --- |
| `m4_wsi_torture` (48 resizes, 6 `IMM↔FIFO` switches, sRGB, `present_id2`/`wait2`, 10-bit, `two_image_immediate` 4 resizes / 55 frames, 6 teardowns) | Stock + 5 framework patches | **PASS** | `IMM max=3`, 0 Metal errors |
| `m4_wsi_torture` | Stock + `MESA_KK_LEGACY_PRESENT=1` | **PASS** | `IMM max=3`, 0 Metal errors |
| `m4_wsi_torture` | Hedgehog v0.6.2 (env unset / default) | **PASS** | `IMM max=3` (confirms default `false`), `images=2`, 0 Metal errors |
| `m4_wsi_torture` | Hedgehog v0.6.2 + `DECOUPLED=false` | **PASS** | `IMM max=3`, `images=2`, 0 Metal errors |
| `m4_wsi_torture` | Hedgehog v0.6.2 + `DECOUPLED=true` | **PASS** | `IMM max=8` via `surface_maintenance1`, `images=2`, 0 Metal errors |
| `m4_wsi_torture` | Hedgehog v0.6.2 + `DECOUPLED=true` + `MESA_KK_LEGACY_PRESENT=1` | **PASS** | `IMM max=3` (clean Steam overlay fallback), `images=2`, 0 Metal errors |
| DOOM-style 2-image `IMMEDIATE` test (`8 resizes × 40 frames = 320 frames`) | Hedgehog + `DECOUPLED=true` | **PASS** | Exact `vkGetSwapchainImagesKHR == 2`, 0 Metal errors |
| DOOM-style 2-image `IMMEDIATE` test | Hedgehog + `DECOUPLED=true` + `MESA_KK_LEGACY_PRESENT=1` | **PASS** | Exact `vkGetSwapchainImagesKHR == 2`, 0 Metal errors |
| `DOOM.app` bundle packaging & signing | Bundled Hedgehog driver (`codesign --verify --deep --strict`) | **PASS** | Auto-loads `Contents/Frameworks/kosmickrisp/` & `Contents/Resources/kosmickrisp/` |

## Real DOOM (2016) Benchmarks — Campaign Level 1 ("The UAC")

Verified GOG edition (`DOOMx64vk.exe` SHA-256 `a32df8ffa042090f14fe0a200f1c5d7dddf9c947fac223916c252f826f1ecf11`), default local settings (`r_shadowsDistanceFadeMultiplier 1`, `r_vmtrPhysicalPagesAspectRatio 2`), shader caches pre-warmed for both drivers, deterministic `RT_INPUT_SCRIPT` entry into `game/sp/intro/intro`. Each process ran in alternating order (`r1: stock → off → on`, `r2: on → off → stock`, `r3: off → stock → on`), collecting `RT_FPS=1` 5-second summaries strictly after `LoadMap(game/sp/intro/intro)` and averaging steady-state windows `W3–W7` (25 seconds per run, dropping transition windows `W1–W2`).

> **Note:** `RT_FPS=1` measures **submitted/rendered FPS** (`vkQueuePresentKHR` cadence). The test display scans out at **60.00 Hz**; submitted rates above 60 FPS reduce render-to-scanout age and supersede unshown frames rather than raising physical monitor refresh.

![Real DOOM (2016) Campaign Level 1 (The UAC) benchmark on Apple M4](doom_uac_m4_fps.png)

| Scene / Present Mode | Driver Config | Rounds | Steady Mean FPS | Steady Median FPS | Window Range (FPS) | Median Avg (ms) | Median Worst-in-5s (ms) | Delta vs Stock (Mean) |
| --- | --- | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| 1080p FS · VSync Off (`IMMEDIATE`) | Stock | 3 | 72.5 | 74.8 | 59.5–83.8 | 13.36 | 16.27 | baseline |
| 1080p FS · VSync Off (`IMMEDIATE`) | Hedgehog (`DECOUPLED=false`) | 3 | 72.5 | 75.0 | 59.4–83.5 | 13.34 | 16.50 | +0.1% |
| 1080p FS · VSync Off (`IMMEDIATE`) | **Hedgehog (`DECOUPLED=true`)** | 3 | **74.0** | **77.2** | **60.8–84.7** | **12.95** | 16.98 | **+2.1%** (+3.2% med) |
| 1080p FS · VSync Off (`LEGACY_PRESENT=1`) | Hedgehog (`DECOUPLED=true` + legacy) | 1 | 74.5 | 74.0 | 68.6–81.6 | 13.52 | 17.55 | fallback verified |
| 720p Win · VSync Off (`IMMEDIATE`) | Stock | 3 | 97.7 | 99.3 | 81.4–114.7 | 10.07 | 12.59 | baseline |
| 720p Win · VSync Off (`IMMEDIATE`) | Hedgehog (`DECOUPLED=false`) | 3 | 98.0 | 99.7 | 81.2–114.9 | 10.03 | 12.38 | +0.3% |
| 720p Win · VSync Off (`IMMEDIATE`) | **Hedgehog (`DECOUPLED=true`)** | 3 | **101.2** | **100.7** | **84.8–122.8** | **9.93** | 13.58 | **+3.6%** (+6.5% peak W5) |
| 1080p FS · Adaptive (`+r_swapInterval -1`) | Stock | 2 | 59.1 | 60.0 | 56.8–60.0 | 16.68 | 22.36 | baseline |
| 1080p FS · Adaptive (`+r_swapInterval -1`) | Hedgehog (`DECOUPLED=false`) | 2 | 59.1 | 60.0 | 56.6–60.0 | 16.67 | 22.06 | +0.0% |
| 1080p FS · Adaptive (`+r_swapInterval -1`) | Hedgehog (`DECOUPLED=true`) | 2 | 59.3 | 60.0 | 57.0–60.0 | 16.67 | 22.43 | +0.3% |
| 1080p FS · VSync On (`FIFO` control) | Stock | 2 | 51.2 | 59.0 | 30.0–60.0 | 16.95 | 33.41 | baseline |
| 1080p FS · VSync On (`FIFO` control) | Hedgehog (`DECOUPLED=false`) | 2 | 51.4 | 59.0 | 30.0–60.0 | 16.95 | 33.39 | untouched |
| 1080p FS · VSync On (`FIFO` control) | Hedgehog (`DECOUPLED=true`) | 2 | 51.5 | 59.0 | 30.0–60.0 | 16.95 | 33.39 | untouched |

## Synthetic Vulkan Scaling (`hedgehogwsi-bench`)

> **Synthetic workload (not DOOM gameplay):** `hedgehogwsi-bench` (1.5 s warmup, 5.0 s timed run, 3 alternating warmed rounds, identical Vulkan loader & `drirc.d`) isolates WSI acquire stalls across increasing fragment fill load (`fill-scale 1 → 4 → 8`).

![Synthetic Vulkan scaling and acquire wait elimination on Apple M4](synthetic_m4_scaling.png)

| Workload (Synthetic) | Config | Med Submitted FPS | 1% Low FPS | p50 (ms) | p99 (ms) | Mean Acquire (ms) | Delta vs Stock |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `win_720p_f1` (`IMMEDIATE`) | Stock | 540.0 | 335.8 | 1.523 | 2.931 | 1.190 | baseline |
| `win_720p_f1` (`IMMEDIATE`) | Hedgehog (`DECOUPLED=false`) | 539.9 | 335.0 | 1.524 | 2.932 | 1.218 | −0.0% |
| `win_720p_f1` (`IMMEDIATE`) | **Hedgehog (`DECOUPLED=true`)** | **1336.3** | **979.4** | **0.742** | **0.921** | **0.043** | **+147.5%** (28× less acq) |
| `win_720p_f1` (`LEGACY_PRESENT=1`) | Hedgehog (`DECOUPLED=true` + legacy) | 537.3 | 335.6 | 1.573 | 2.892 | 1.163 | fallback verified |
| `win_1080p_f1` (`IMMEDIATE`) | Stock | 505.7 | 336.2 | 1.823 | 2.916 | 1.224 | baseline |
| `win_1080p_f1` (`IMMEDIATE`) | Hedgehog (`DECOUPLED=false`) | 487.5 | 337.6 | 1.899 | 2.917 | 1.261 | −3.6% |
| `win_1080p_f1` (`IMMEDIATE`) | **Hedgehog (`DECOUPLED=true`)** | **688.1** | **478.3** | **1.491** | **1.917** | **0.083** | **+36.1%** (15× less acq) |
| `fs_1080p_f1` (`IMMEDIATE`) | Stock | 479.6 | 336.3 | 1.968 | 2.896 | 1.116 | baseline |
| `fs_1080p_f1` (`IMMEDIATE`) | Hedgehog (`DECOUPLED=false`) | 478.3 | 330.9 | 1.984 | 2.964 | 1.110 | −0.3% |
| `fs_1080p_f1` (`IMMEDIATE`) | **Hedgehog (`DECOUPLED=true`)** | **723.0** | **576.9** | **1.390** | **1.558** | **0.037** | **+50.7%** (30× less acq) |
| `win_1080p_f4` (`IMMEDIATE`) | Stock | 219.6 | 209.3 | 4.551 | 4.728 | 0.631 | baseline |
| `win_1080p_f4` (`IMMEDIATE`) | Hedgehog (`DECOUPLED=false`) | 219.6 | 210.3 | 4.550 | 4.713 | 0.627 | +0.0% |
| `win_1080p_f4` (`IMMEDIATE`) | Hedgehog (`DECOUPLED=true`) | 221.3 | 207.0 | 4.515 | 4.773 | **0.007** | +0.8% (90× less acq) |
| `win_1080p_f8` (`IMMEDIATE`) | Stock | 119.6 | 116.1 | 8.358 | 8.575 | 0.449 | baseline |
| `win_1080p_f8` (`IMMEDIATE`) | Hedgehog (`DECOUPLED=false`) | 119.6 | 115.5 | 8.352 | 8.579 | 0.453 | +0.0% |
| `win_1080p_f8` (`IMMEDIATE`) | Hedgehog (`DECOUPLED=true`) | 117.6 | 114.2 | 8.500 | 8.688 | **0.001** | −1.6% (449× less acq) |
| `fifo_720p` (`FIFO` control) | Stock / Off / On | 60.0 / 60.0 / 60.0 | 58.8 / 58.9 / 59.0 | 16.66 | 16.88 | 14.52 | untouched |

## Frame-Time Tails & Submitted vs Displayed Telemetry

KosmicKrisp does not expose `VK_GOOGLE_display_timing`, so we ran `hedgehogwsi-metal-bench` (`1920×1080`, `d=2`, `4` fill passes, 1.5 s warmup, 5.0 s measurement) directly on the same M4 display to inspect Apple Metal `MTLDrawable.presentedTime` callbacks (`presentedTime == 0.0` indicates a dropped drawable):

![Frame-time tails and submitted vs Metal presentedTime telemetry](frame_times_and_scanout.png)

| Metal Mode (`1920×1080`, `d=2`) | Producer Submit FPS | Metal `presentedTime` Callbacks/s | Submitted | Positive `presentedTime` | Dropped (`0.0`) | Superseded | Input→Display p50 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `direct-vsync` (FIFO) | 60.2 | 60.0 | 302 | 302 | 0 | 0 | 48.61 ms |
| `direct-immediate` (Stock-style) | 358.8 | 358.5\* | 1,795 | 1,795 | 0 | 0 | 10.21 ms |
| `async-immediate` (Decoupled) | 2,965.6 | 360.0\* | 14,829 | 1,802 | 0 | 13,027 | 9.08 ms |

\* In windowed immediate mode (`displaySyncEnabled = NO`), WindowServer reports positive `presentedTime` compositor latches near ~360 Hz while physical panel scanout remains bounded at **60.00 Hz**. Zero drawables were dropped (`presentedTime == 0.0`).

## Limitations & Notes

1. **Steam overlay verification scope:** Setting `MESA_KK_LEGACY_PRESENT=1` verifies that the combined driver cleanly disables the decoupled presenter, requests non-framebuffer-only drawables, and renders DOOM Level 1 and the torture suite through the Metal 3 blit fallback with zero Metal API validation errors. It does not substitute for live testing with Steam's `gameoverlayrenderer.dylib` injected via NotProton/NSR.
2. **Static vs Homebrew `SPIRV-Tools` portability:** `scripts/build_kosmickrisp_hedgehog.sh` prefers `/usr/local/lib/pkgconfig` (the LunarG Vulkan SDK's static SPIRV-Tools, matching `framework/kosmickrisp.mk`) and falls back to Homebrew `/opt/homebrew/lib/pkgconfig` for developer convenience. On a Homebrew-only machine, `otool -L` links `/opt/homebrew/opt/spirv-tools/lib/libSPIRV-Tools.dylib`; install the Vulkan SDK in `/usr/local` before building a portable redistributable `.dmg`.
3. **Hardware scope:** All measurements above are from a 10-core Apple M4 Mac mini on a 60 Hz 1080p display. Higher-core Apple Silicon GPUs (Pro/Max/Ultra) and ProMotion 120 Hz displays may exhibit larger real-game gains because they spend a higher fraction of frame time in WSI acquire rather than GPU fragment shading.
