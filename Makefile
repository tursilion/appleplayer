# VGMPLAY - vgmcomp2 SBF player for Apple II + Mockingboard

DOSBIN  = ./tools/DOS3.3.bin
SONGS   = CONTRA=contra_gb.vgz.sbf
SRCS    = src/main.s src/player.s src/mb.s src/net.s src/netcfg.s src/jukebox.s src/spectro.s

all: vgmplay.dsk

build/vgmplay.bin: $(SRCS) src/apple.inc src/vgmplay.cfg
	@mkdir -p build
	cl65 -t none -C src/vgmplay.cfg --asm-include-dir src -o $@ -m build/vgmplay.map -Ln build/vgmplay.lbl $(SRCS)

vgmplay.dsk: build/vgmplay.bin src/hello.bas $(DOSBIN) tools/mkdisk.sh $(wildcard *.sbf)
	tools/mkdisk.sh $@ $(DOSBIN) src/hello.bas build/vgmplay.bin $(SONGS)

# --- tests: 6502 player under sim65 vs the portable C player ---

ref/reflog: ref/reflog.c ref/CPlayer.c ref/CPlayerCommon.c ref/CPlayer.h
	gcc -O2 -Wall -DBUILD_PC -DUSE_SN_PSG -o $@ ref/reflog.c ref/CPlayerCommon.c

build/simtest.prg: test/simtest.c test/simay.s src/player.s test/sim.cfg
	@mkdir -p build
	cl65 -t sim6502 -C test/sim.cfg -O -o $@ test/simtest.c test/simay.s src/player.s

build/dectest.prg: test/dectest.c test/simay.s src/player.s test/sim.cfg
	@mkdir -p build
	cl65 -t sim6502 -C test/sim.cfg -O --asm-define SIMTEST -o $@ test/dectest.c test/simay.s src/player.s

TESTSONG = contra_gb.vgz.sbf

test: ref/reflog build/simtest.prg build/dectest.prg
	sim65 build/dectest.prg
	for l in 0 1; do \
	  ref/reflog $(TESTSONG) 0 $$l > build/ref.txt && \
	  sim65 build/simtest.prg $(TESTSONG) 0 $$l > build/sim.txt && \
	  cmp build/ref.txt build/sim.txt && \
	  echo "$(TESTSONG) layout $$l: $$(wc -l < build/ref.txt) frames match" || exit 1; \
	done

clean:
	rm -rf build vgmplay.dsk ref/reflog test/*.o test/*.prg src/*.o ref/*.o

.PHONY: all test clean
