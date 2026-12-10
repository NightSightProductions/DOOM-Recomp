# Native Metal renderer

DOOM 2016 runs on a native Metal renderer (`src/render`): the game's Vulkan calls are implemented on Metal, with no
Vulkan loader or driver. It replaces the KosmicKrisp driver this port used before; the framework's own Vulkan layer
(`framework/runtime/vulkan.c`) is left out of the build.

## How it works

DOOM 2016 calls 96 Vulkan commands, all imported statically (no `vkGet*ProcAddr`). It records plain Vulkan 1.0:
render passes with one subpass, `vkCmdBindVertexBuffers`, `vkCmdDrawIndexed`, `vkCmdDrawIndexedIndirect`, and
dynamic viewport, scissor, stencil and depth bias. So the renderer works at the API level: it reads the standard
Vulkan structs and needs no engine address or engine structure.

- **From DOOM Eternal Recomp's renderer** (`ee26950`), cut down to what DOOM 2016 runs (a coverage run took out
  Eternal's engine hooks, ray tracing, sparse buffers, MetalFX and HDR): instance, physical device, device,
  memory, buffers, images, samplers, descriptors, fences, query pools, the surface on a `CAMetalLayer`, shader
  capture and conversion, and the pipeline builder. The device offers Vulkan 1.0 with the surface, win32_surface
  and swapchain extensions, which is all the exe can use.
- **New for DOOM 2016** (`rn_vk.m`): render passes and framebuffers with load and store ops and clears; shader
  modules, pipeline layouts, graphics and compute pipelines; command buffers submitted in order, with fences;
  bound state (pipeline, descriptor sets with dynamic offsets, vertex and index buffers, dynamic state); draws,
  indirect draws, dispatches, buffer and image copies; and a swapchain of our own textures, copied into the
  layer's drawable at `vkQueuePresentKHR`.
- **Occlusion queries count samples** (`rn_query.m`, Metal visibility results). DOOM 2016 drops a light from its
  clustered light lists when its query counts few samples, so a query that only says "visible" loses lights.
- **Vertex inputs** a shader reads but its pipeline leaves out read zeros from a small buffer (`RN_ZERO_VB`, index
  14), as MoltenVK does. Vulkan drivers tolerate that; Metal refuses the pipeline otherwise.
- **The surface extent** is the window's client size in guest pixels, as on Windows, so the engine's startup
  asserts on it (`RenderSystem_Vulkan_PC.cpp(597/598)`, which KosmicKrisp also hits) don't fire.
- Any Vulkan command without a native logs once (`rn_trap.c`); none is reached in the game. `rn_vk_names.h` lists
  the exe's Vulkan commands (`tools/vk_names.py`).

It runs on Metal 4, which every Mac the game runs on has (Apple Silicon with macOS 26). On a GPU without it the
renderer offers no device, and the game reports that Vulkan could not start.

## Shaders

The engine's shaders are SPIR-V, created at startup (647 of them). They're collected from the user's own copy of
the game and converted to Metal source by `tools/shaders.py` with SPIRV-Cross. SPIRV-Cross is built from the
framework's copy (`framework/third_party/spirv-cross`) with `clang++` alone, so Apple's Command Line Tools are still
all a build needs. The app compiles the Metal source when it starts (about 3 s cold; macOS keeps the result).

A shader the engine creates after the capture is converted when it's first needed (`rn_shader_late`): the app carries
the converter in `Contents/Resources/shadertools` and keeps the result in
`~/Library/Application Support/doom-recomp-metal/shaders-late`. This needs only `python3`, not Apple's offline
Metal compiler.

## Building

`scripts/build.sh <game dir>` (and so the installer) builds the game, starts it once (its window opens for about
15 seconds) to collect the shaders, converts them, and makes `build/DOOM.app`.

By hand:

    make -j10 boot
    RT_RN_SHADER_DUMP=1 ./build/boot orig.exe <game dir>    # once: collects the SPIR-V
    make shaders                                            # converts it to Metal source
    make app                                                # build/DOOM.app, with the shaders
    ./build/boot orig.exe <game dir> +com_skipIntroVideo 1

## Switches

| Variable | Effect |
|---|---|
| `RT_RN_SHADER_DUMP=1` | Write the engine's SPIR-V to `~/Library/Caches/DOOM-recomp-metal/spirv` |
| `RT_RN_SHADER_CAPTURE=dir` | Write the SPIR-V to *dir* and quit once no new shader has come for a while (the installer's capture run) |
| `RT_RN_SHADERS_MSL=1` | Compile the Metal source even where a precompiled `doom.metallib` is found |
| `RT_RN_TRACE=1` | Log the renderer's Vulkan calls |
| `RT_RN_STRICT=1` | Stop, with a backtrace, at the first Vulkan call without a native |
| `RT_RN_LOG_PIPE=text` | Log the state of pipelines whose name contains *text* |

## Testing (GOG release, M3 Pro, macOS 26 and 27)

Every run: no Vulkan call without a native, no GPU error, no shader missing from the library, no failed pipeline
(all 200 made).

- **Against KosmicKrisp**, the driver this port used before, the same scripted run on both builds, with screenshots: menu, loading screen and
  gameplay match (mean difference under 0.2/255 per channel; the remaining differences are the weapon's bob and
  the anti-aliasing jitter).
- **The game:** all 14 campaign maps and the 12 Rune trials, a mission-to-mission transition, levels played by
  hand; a new campaign from the start (checkpoint, death, reload); every anti-aliasing mode, post-processing
  effects off one by one, fullscreen; the Bink intro videos.
- **Memory:** 8 minutes in a level, the footprint stayed flat at 5.41-5.42 GB.

**Performance** against KosmicKrisp, first corridor of Resource Operations at 1275x825, vsync off on both
(`+r_swapInterval 0`), no frame cap, three runs each, alternating, 25 s measured in each. Frame and GPU times from
Apple's Metal Performance HUD log (`MTL_HUD_ENABLED=1 MTL_HUD_LOG_ENABLED=1`), CPU time from the process's CPU
seconds, memory from `footprint`. M3 Pro, macOS 27.2.

| | Metal | KosmicKrisp | |
|---|---|---|---|
| frame rate | 196 fps (192-200) | 183 fps (181-186) | +7% |
| GPU time per frame | 3.34 ms | 4.60 ms | -27% |
| CPU time per frame (all threads) | 18.1 ms | 21.0 ms | -14% |
| 99th percentile frame time | 5.4-9.0 ms | 8.2-8.3 ms | about the same |
| memory footprint | 5.50 GB | 5.21 GB | +0.3 GB |

Both builds are CPU-bound in this scene; 78% of the busy CPU time is the game's own translated code on both, and
the graphics stack is a few percent on either. The lower GPU time most likely comes from the shader path
(SPIRV-Cross and Apple's Metal compiler, against Mesa's compiler in KosmicKrisp). The extra 0.3 GB is CPU-visible
memory: the HUD's GPU allocation differs by 288 MB (3,051 against 2,763 MB), exactly the renderer's "engine shared"
figure, most likely the game sizing a pool differently from how the memory types are described. It's not a leak.

Not covered yet: the Steam release, busier scenes and higher resolutions in the benchmark, power draw, and other Macs.
