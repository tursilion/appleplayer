# vgmcomp2 SN player for Apple II + Mockingboard

Port of the vgmcomp2 SBF player (SN76489 data only) to a 64K Apple II with a
Mockingboard Sound II, building a DOS 3.3 disk image. Ethernet comes later.

Source of the portable player: `/mnt/d/work/ti/vgmcomp2/players/CPlayer`
(`CPlayer.c`, `CPlayerCommon.c`, `CPlayer.h`, `CPlayerTest.c`). Copies live in
`ref/` and may be modified, as long as they read SBF data correctly.

## Decisions (agreed)

- **Language:** player core and UI in 6502 assembly (ca65/ld65). cc65 C is
  only used for host-side reference tools.
- **Chip layout:** AY #1 (`$Cn00` 6522) plays SN tones 1-3 on A/B/C, mixer
  fixed at `$38`. AY #2 (`$Cn80` 6522) plays only the SN noise channel, so a
  board with one AY just loses noise.
- **Tone conversion:** `AY_period = SN_period * 4/7` (SN period 0 = 1024).
  The song's own tone table is converted once at StartSong into page-aligned
  `toneLo`/`toneHi` tables; the source data is never modified.
- **Volume:** 16-entry SN-attenuation -> AY-level table (start with `15-n`,
  tune by ear).
- **Noise:**
  - White noise -> AY #2 noise generator, channel A mixer = noise.
    Period 9 (SN /512), 18 (/1024), 31 clamped (/2048), or
    `toneC * 4/7` clamped 1..31 when the SN rate is "tone 3".
  - Periodic noise -> square tone on AY #2 channel A, mixer = tone, at
    `shift_period * 15 * 4/7` (SN's 15-bit LFSR period).
- **Timing:** 6522 Timer 1 of the first VIA in free-run mode, latch 17028
  (17030 cycles = one NTSC Apple frame, 59.92 Hz), polled via IFR bit 6 with
  interrupts disabled. No //e VBL bit. Faster rates = smaller latch.
- **Zero page:** stream pointers (9 streams x curPtr/mainPtr, interleaved, for
  `LDA (zp,X)`) live in a ZP block that is saved on entering play and restored
  on exit. No ROM calls during playback; keyboard read directly at `$C000`.
- **Emulator:** AppleWin on the Windows side, Mockingboard in slot 4.

## Memory map (64K, DOS 3.3, text page 1)

| Range | Use |
|---|---|
| `$0000-$00FF` | Zero page; player block saved/restored during play |
| `$0300-$03CF` | Spare scratch |
| `$0400-$07FF` | Text page 1 |
| `$0800-$1FFF` | Player program (BRUN), incl. 512 bytes of tone tables |
| `$2000-$95FF` | Song buffer, 30,208 bytes (`BLOAD name,A$2000`) |
| `$9600-$BFFF` | DOS 3.3 |
| `$C000-$CFFF` | I/O, Mockingboard |
| `$D000-$FFFF` | ROM; language card unused (possible Ethernet buffers later) |

## Program flow

1. Prompt for slot (default 4); detect the 6522 by watching T1 count at
   `$Cn04`; check for the second 6522 at `$Cn84`, warn if missing.
2. Init: DDRA/DDRB = `$FF` on both VIAs, reset both AYs, set mixers, mute.
3. Prompt for filename; `BLOAD name,A$2000` by printing Ctrl-D + command
   through COUT (`$FDED`). Empty name exits via `JMP $3D0`.
4. StartSong, then the timed loop; stop at song end or on Space.
5. Mute, restore ZP, return to the filename prompt.

## Toolchain

- cc65 2.19 (`/usr/bin`), including `sim65` for off-machine testing.
- AppleCommander (`tools/ac.jar`, Java 17) for the DOS 3.3 image.
- `../DOS3.3.bin` = DOS 3.3 boot tracks 0-2, fallback for a bootable image.

## Steps

1. Toolchain + Makefile producing `vgmplay.dsk` (HELLO -> `BRUN VGMPLAY`,
   player, sample song). Confirm the image boots.
2. Host reference: build CPlayer with `BUILD_PC`/`USE_SN_PSG` and a logging
   write macro -> per-frame SN write log for the sample song.
3. 6502 player core; verify under `sim65` against the `CPlayerTest.c` vectors
   and the frame-by-frame reference log.
4. Mockingboard driver + SN->AY translation (tone tables, volume, noise).
5. Timer loop + UI (slot, BLOAD, play, Space to skip).
6. AppleWin test, then real hardware.
7. Ethernet (plan to come).

## Cycle budget (worst case, estimated)

~15 AY register writes x ~36 cycles + 9 block-starting fetches x ~150 cycles
~= 2,000 cycles of 17,030 per frame (~12%).

## Status (2026-12-12)

- Steps 1-5 done, step 6 in AppleWin only: `make` builds `vgmplay.dsk`, which
  boots and plays in AppleWin. Not yet tried on real hardware.
- `make test`: the CPlayerTest decoder vectors pass, and the sample song
  matches the C reference frame for frame. Six more vgmcomp2 test songs
  (sm3_nes, city, tmnt_gb, smb_gb, tet_pokey, po_nes) also match.
- Noise coverage: `test/TursiGalaxyII.sbf` (first 2750 frames; custom white
  noise at the tone-3 rate) and `test/midi/phoenix/MIDDLE.sbf` (all 5444
  frames; periodic noise at the tone-3 rate) both match. Periodic noise at
  the fixed rates (/512, /1024, /2048) isn't covered by any test song yet.
- Loading uses the DOS File Manager (`$3D6`, X=1 = file must exist) with
  our own buffers, and refuses files over 30,208 bytes.
- Next: Ethernet (plan to come).

# Phase 2: Internet jukebox (Uthernet II)

Continuously download and play songs from the TI-99 jukebox server.

## Server protocol (checked against the live server 2026-12-12)

- Plain HTTP works: `http://harmlesslion.com/musicbox/RNDn`, no redirect.
  Responses are `HTTP/1.1 200`, `Content-Length` set, no cookies. The
  server tracks progress by client IP.
- Body = 128-byte TIFILES header (`$07 "TIFILES"`, stripped) + 6-byte header
  + data, padded to a 256-byte sector boundary (padding ignored).
- 6-byte header, big endian: flag, size, TI load address.
  **Flag `$FFFF` = more files follow, `$0000` = last file** (observed:
  RND1 `FFFF`, RND2 `FFFF`, RND3 `0000`, RND4 body is just `NO`).
- RND1: priming file, load ~`$2100`, discarded.
- RND2: 128 bytes = 4 lines x 32 columns of text, load `$FF80` -> screen.
- RND3+: song data, load `$A000` upward, at most 3 files / 23.5K.
  Stored at `SONGBUF + (load - $A000)` with bounds checking.
- After the last file, play; when the song ends or Space is pressed,
  start again at RND1. A body that isn't TIFILES also restarts at RND1.

## Uthernet II / W5100

- Slot I/O at `$C080+slot*16`: +4 mode, +5 address hi, +6 address lo,
  +7 data. Mode `$03` = indirect bus + auto-increment.
- Socket 0 only, given the full 8K TX and 8K RX (TMSR/RMSR = `$03`).
  RX ring `$6000-$7FFF`, TX ring `$4000-$5FFF`; wrap handled in software.
- One TCP connection per file, HTTP/1.0 so the server closes when done.
  The source port changes on every connection.
- Data is streamed straight from the W5100 RX buffer to its destination
  (discard / screen / song buffer), so there are no intermediate copies.
- Timeouts counted in Mockingboard Timer 1 frames; Esc aborts a download.

## Name resolution / IP setup

- **AppleWin (virtual W5100):** detected by register `$0028` reading `$00`
  (real chip: `$28`). IP/gateway/mask/MAC are ignored, so no DHCP. DNS is
  offloaded: set bit 3 of Sn_MR, write the length-prefixed hostname at
  Sn+`$2A`, issue OPEN; the resolved IP appears in Sn_DIPR (0 = failed).
  Reference implementation: oliverschmidt/A2Stream.
- **Real hardware:** needs IP configuration and a DNS lookup (UDP to the
  DNS server). DHCP or manual entry - to be decided.

## Program flow

1. Mockingboard slot (as now), then menu: play from disk / internet jukebox.
2. Jukebox: Uthernet slot (default 3), detect W5100, set up, resolve
   `harmlesslion.com` once.
3. Loop: fetch RND1 (discard), RND2 (print, lowercase folded to uppercase
   on a II/II+), RND3.. until flag `$0000`, play, repeat.

## Memory

Song data is at most 23.5K (`$2000-$7DFF`). Network code is estimated at
~1K for the AppleWin path and ~2K with DHCP and DNS, which should fit in
`$1600-$1FFF`. If not, `$7E00-$95FF` is free in jukebox mode.

## Phase 2 status (2026-12-12)

- AppleWin virtual-DNS path works (confirmed in AppleWin).
- Song buffer moved to `$3800-$95FF` (23.5K, the TI maximum; songs will
  never grow). Program may use `$0800-$37FF`; currently ends at `$25FF`.
- AY layout choice at startup (only with two AYs): single-AY safe, or
  balanced stereo (tones 1+3 left, tone 2 + noise right). Both layouts
  match the C reference (`make test` checks both).
- Real W5100 path written (`src/netcfg.s`), not yet run: MAC 00:08:DC +
  3 random bytes, DHCP (3 tries, 3 s each) with manual entry fallback,
  DNS A-record lookup over UDP, then TCP by IP. Confirmed in AppleWin with
  Virtual DNS off: manual entry, DNS and TCP-by-IP work; DHCP fails
  instantly there because AppleWin's host UDP socket can't broadcast.
- Manual settings can be saved to `NETCFG` (B file: IP, netmask, gateway,
  DNS server, 16 bytes) via the File Manager; offered when DHCP fails.
- Error codes shown as `NETWORK ERROR $xx`: 01 Esc, 02 timeout, 03 connect
  failed, 10 HTTP status not 200, 11 not TIFILES, 12 closed early,
  13 song too big, 14 last file but no song data.

## Spectrum display (2026-12-13)

- `src/spectro.s`: 40x12 text spectrum on rows 12-23 during playback; the
  text window (`WNDBTM`) is limited to rows 0-11 so prompts scroll above it.
- The player records per-channel AY period, SN attenuation and noise state
  (`vplo/vphi/vvol/vnlo/vnhi/vnwht`); chip writes are unchanged (`make test`).
- Column = log of AY period (`coltab`, 62 Hz-5.3 kHz); height from volume,
  3 steps per row ('.' ':' partial, '#' '*' '+' full), falls 1 step/frame.
  Tones spread over 5 columns, white noise is a flat 5-column band.
- Worst-case cost ~6K cycles/frame (all 40 columns redrawn), only changed
  columns are drawn. Checked by dumping the screen under sim65.
