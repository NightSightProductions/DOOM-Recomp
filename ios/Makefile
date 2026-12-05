# iOS build of the translated game: static libraries for the Xcode target in ios/app.
#   make -f ios/Makefile libs -j8   libgame.a + the two rebased DLL libraries + the patched rt.c
# Translate first: `make gen` (exe), and for the DLLs rebased into the claimed strip (see ios/README.md):
#   .venv/bin/python framework/tools/recomp64.py orig_superscript.dll gen_superscript_ios --module superscriptx64 --rebase 155000000
#   .venv/bin/python framework/tools/recomp64.py orig_bink.dll gen_bink_ios --module bink2w64 --rebase 156000000 --no-abi-trim
FW     = framework
OUT    = ios/build
SDK   := $(shell xcrun --sdk iphoneos --show-sdk-path)
CC     = xcrun clang -target arm64-apple-ios26.0 -isysroot $(SDK)
GEN_CFLAGS = -O2 -g0 -Wno-unused-variable -Wno-unused-but-set-variable -Wno-unused-label -DRT_RELAX_FP -I$(FW)/runtime

# fixes to the translated game code, applied before make looks at file times (only the patched file is rewritten)
PATCH_GEN := $(shell python3 ios/scripts/patch_gen.py . || echo FAILED)
ifneq ($(PATCH_GEN),)
$(error ios/scripts/patch_gen.py failed, see above)
endif

define LIB
$(1)_SRC = $$(sort $$(wildcard $(2)/code_*.c)) $(2)/tables.c
$(1)_OBJ = $$(patsubst %.c,$$(OUT)/%.o,$$($(1)_SRC))
$$(OUT)/$(2)/%.o: $(2)/%.c $(FW)/runtime/cpu.h $(FW)/runtime/tables.h
	@mkdir -p $$(dir $$@)
	$$(CC) $$(GEN_CFLAGS) $(3) -c $$< -o $$@
$$(OUT)/lib$(1).a: $$($(1)_OBJ)
	rm -f $$@; ar rcs $$@ $$^
endef
$(eval $(call LIB,game,gen,))
$(eval $(call LIB,superscriptx64,gen_superscript_ios,))
$(eval $(call LIB,bink2w64,gen_bink_ios,-DRT_TSO=0))

libs: $(OUT)/libgame.a $(OUT)/libsuperscriptx64.a $(OUT)/libbink2w64.a $(OUT)/rt.c $(OUT)/steam.c $(OUT)/kernel32.c $(OUT)/files.c $(OUT)/xaudio2.c
# framework/runtime/rt.c with the iOS guest-strip patch applied (the framework submodule stays pristine)
$(OUT)/rt.c: $(FW)/runtime/rt.c ios/patches/framework/0001-ios-claim-guest-strip.patch
	@mkdir -p $(OUT)
	cp $(FW)/runtime/rt.c $@
	patch $@ < ios/patches/framework/0001-ios-claim-guest-strip.patch
# steam.c with a short offline-failure delay: the stubbed Steam ticket request otherwise takes 10 s per attempt (30 s of
# title-storage login retries at startup). DOOM_ONLINE_LOGIN=1 restores the original delay.
$(OUT)/steam.c: $(FW)/runtime/steam.c
	@mkdir -p $(OUT)
	sed 's|^\#define OFFLINE_DELAY_MS 10000.*|static int offline_delay_ms(void) { const char *e = getenv("DOOM_ONLINE_LOGIN"); return e \&\& *e == 0x31 ? 10000 : 300; }\n\#define OFFLINE_DELAY_MS offline_delay_ms()|' $< > $@
# kernel32.c with decommit fixed for 16 KB host pages (patches/framework/0002), a 65536-entry region table: the framework's 4096 fills during play, frees of untracked regions are then ignored, and the leaked memory gets the app killed and reporting an 8 GB machine: the framework claims 16 GB, so the game sizes its caches for it and grows past the
# ~6 GB an iPhone app may use (footprint climbed to 5.9 GB and the game then crashed on a failed allocation).
$(OUT)/kernel32.c: $(FW)/runtime/kernel32.c ios/patches/framework/0002-ios-decommit-host-pages.patch ios/Makefile
	@mkdir -p $(OUT)
	sed -e 's|total = 16ull << 30, avail = 12ull << 30|total = 8ull << 30, avail = 5ull << 30|' -e 's|wr64(b + 8, 16ull << 30); wr64(b + 16, 12ull << 30); wr64(b + 24, 32ull << 30); wr64(b + 32, 24ull << 30)|wr64(b + 8, 8ull << 30); wr64(b + 16, 5ull << 30); wr64(b + 24, 16ull << 30); wr64(b + 32, 10ull << 30)|' -e 's|static Region regions\[4096\]|static Region regions[65536]|' -e 's|if (nregions < 4096) regions\[nregions++\] = (Region){ G(p), size };|if (nregions < 65536) regions[nregions++] = (Region){ G(p), size }; else { static int full; if (full++ % 256 == 0) rt_log("[vm] region table full, allocation %d not tracked\\n", full); }|' $< > $@
	patch $@ < ios/patches/framework/0002-ios-decommit-host-pages.patch
	@printf '%s\n' 'void rt_ios_vm_stats(int *n, unsigned long long *bytes) { unsigned long long t = 0; pthread_mutex_lock(&vmu); *n = nregions; for (int i = 0; i < nregions; i++) t += regions[i].size; pthread_mutex_unlock(&vmu); *bytes = t; }' >> $@
# files.c with logging of the audio files the game streams (voice-overs): patches/framework/0003
$(OUT)/files.c: $(FW)/runtime/files.c ios/patches/framework/0003-ios-audio-io-log.patch
	@mkdir -p $(OUT)
	cp $(FW)/runtime/files.c $@
	patch $@ < ios/patches/framework/0003-ios-audio-io-log.patch
# xaudio2.c: a new mastering voice restarts the stopped engine (silent in-game video audio otherwise) (patches/framework/0004)
$(OUT)/xaudio2.c: $(FW)/runtime/xaudio2.c ios/patches/framework/0004-xaudio2-restart-on-mastering-voice.patch
	@mkdir -p $(OUT)
	cp $(FW)/runtime/xaudio2.c $@
	patch $@ < ios/patches/framework/0004-xaudio2-restart-on-mastering-voice.patch
ios/runtime/display_ios.c: $(FW)/runtime/display.c ios/scripts/gen_display_ios.py
	python3 ios/scripts/gen_display_ios.py .
.PHONY: libs
