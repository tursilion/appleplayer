; player.s - vgmcomp2 SBF player (SN76489 data) for the 6502
; Port of CPlayer.c / CPlayerCommon.c. SN register writes are translated
; directly to two AY-3-8910s (Mockingboard: AY1 = left, AY2 = right).
; Set 'layout' before sbf_start:
;   0 single-AY safe: AY1 plays SN tones 1-3 on A/B/C, AY2 the noise on A
;   1 balanced:       AY1 plays tones 1 and 3 on A/B,
;                     AY2 plays the noise on A and tone 2 on B
; The noise channel is white noise via the noise generator, or periodic
; noise as a square tone.
;
; The chip interface is two routines supplied by the platform:
;   mb_wr1 / mb_wr2 : write A to register Y of AY1 / AY2. Must preserve X,
;                     may clobber A and Y.

        .export sbf_start, sbf_loop, sbf_stop, songnum, layout
        .export _sbf_start, _sbf_loop, _songnum, _layout
        .export vplo, vphi, vvol, vnlo, vnhi, vnwht
        .import mb_wr1, mb_wr2

_sbf_start = sbf_start
_sbf_loop  = sbf_loop
_songnum   = songnum
_layout    = layout

NSTR    = 9                     ; 4 tone, 4 volume, 1 time

; per-stream zero page record, 8 bytes each, indexed by X = stream*8
CUR     = 0                     ; current data pointer (for (zp,X))
MAIN    = 2                     ; main stream pointer, hi byte 0 = stream ended
CNT     = 4                     ; bytes left in current block
TYP     = 5                     ; block type (see below)
FRM     = 6                     ; frames left on RLE (time and volume streams)

; block types
TYPRLE  = 0                     ; repeat one byte
TYPINL  = 1                     ; inline string (also back references)
                                ; 2,3,4 = repeat the last 2/3/4 bytes

TIMESTR = 8*8                   ; X of the time stream
VOLSTR  = 4*8                   ; X of the first volume stream
NOISESTR = 3*8                  ; X of the noise stream

        .segment "ZEROPAGE"
strp:   .res NSTR*8
ptr:    .res 2                  ; scratch pointer
tmp:    .res 2

        .bss
songnum:  .res 1                ; song number to start (set before sbf_start)
layout:   .res 1                ; channel layout (set before sbf_start)
chipsel:  .res 3                ; per SN tone channel: $00 AY1, $80 AY2
tregs:    .res 3                ;   AY tone fine register
tvols:    .res 3                ;   AY volume register
mixwhite: .res 1                ; AY2 mixer for white / periodic noise
mixper:   .res 1
cursel:   .res 1                ; chip for wrsel
curreg:   .res 1
active:   .res 1                ; nonzero while playing
outact:   .res 1
timebyte: .res 1
noisebyte:.res 1                ; SN noise control, low 3 bits
toneClo:  .res 1                ; current AY period of tone C (noise rate 3)
toneChi:  .res 1
; current channel state for the spectrum display, indexed by stream X
vplo:     .res 17               ; AY period of tone 0-2 (X = 0,8,16)
vphi:     .res 17
vvol:     .res 25               ; SN attenuation of channels 0-3 (X = 0..24)
vnlo:     .res 1                ; noise: white noise period, or periodic
vnhi:     .res 1                ;   noise tone period
vnwht:    .res 1                ; nonzero for white noise

        .segment "TONETAB"      ; page aligned
toneLo: .res 256
toneHi: .res 256

        .code

; ---------------------------------------------------------------------------
; getbyte - return the next byte of the stream at X in A.
; Preserves X, clobbers Y. If the stream ends, MAIN+1 becomes 0 and A=0.
getbyte:
        lda strp+CNT,x
        beq newblk
        dec strp+CNT,x
fetch:
        ldy strp+TYP,x
        beq fetchrle
        dey
        beq fetchinl
        ; repeating block: when cur reaches main, back up by the period.
        ; cur is always within 4 bytes of main, so the low bytes suffice.
        lda strp+CUR,x
        cmp strp+MAIN,x
        bne fetchinl
        sec
        sbc strp+TYP,x
        sta strp+CUR,x
        bcs fetchinl
        dec strp+CUR+1,x
fetchinl:
        lda (strp+CUR,x)
        inc strp+CUR,x
        bne :+
        inc strp+CUR+1,x
:       rts
fetchrle:
        lda (strp+CUR,x)
        rts

newblk:
        lda (strp+MAIN,x)       ; block header
        inc strp+MAIN,x
        bne :+
        inc strp+MAIN+1,x
:       cmp #$40
        bcc blkinline
        cmp #$c0
        bcs blkbackref

        ; RLE family - data starts at main
        tay
        lda strp+MAIN,x
        sta strp+CUR,x
        lda strp+MAIN+1,x
        sta strp+CUR+1,x
        tya
        and #$1f
        sta tmp                 ; n
        tya
        and #$e0
        cmp #$40
        beq blkrle
        ldy #4
        cmp #$60
        beq blkrlep
        ldy #2
        cmp #$80
        beq blkrlep
        ldy #3                  ; $a0
blkrlep:
        ; period p in Y: main += p, count = (n+2)*p, type = p
        tya
        sta strp+TYP,x
        clc
        adc strp+MAIN,x
        sta strp+MAIN,x
        bcc :+
        inc strp+MAIN+1,x
:       lda tmp
        clc
        adc #2
        sta tmp
        lda #0
        clc
:       adc tmp
        dey
        bne :-
        sec                     ; store count-1, one byte is fetched now
        sbc #1
        sta strp+CNT,x
        jmp fetchinl            ; cur != main on the first fetch

blkrle:
        ; main += 1, count = n+3
        lda tmp
        clc
        adc #2
        sta strp+CNT,x          ; count-1
        lda #TYPRLE
        sta strp+TYP,x
        inc strp+MAIN,x
        bne fetchrle
        inc strp+MAIN+1,x
        jmp fetchrle

blkinline:
        ; count = (hdr&$3f)+1, cur = main, main += count
        and #$3f
        sta strp+CNT,x          ; count-1
        lda strp+MAIN,x
        sta strp+CUR,x
        sec
        adc strp+CNT,x
        sta strp+MAIN,x
        lda strp+MAIN+1,x
        sta strp+CUR+1,x
        adc #0
        sta strp+MAIN+1,x
        lda #TYPINL
        sta strp+TYP,x
        jmp fetchinl

blkbackref:
        ; count = (hdr&$3f)+4, signed 16-bit offset (big endian) follows,
        ; relative to its own address. Offset 0 = end of stream.
        and #$3f
        clc
        adc #3
        sta strp+CNT,x          ; count-1
        lda #TYPINL
        sta strp+TYP,x
        lda (strp+MAIN,x)
        sta tmp+1
        inc strp+MAIN,x
        bne :+
        inc strp+MAIN+1,x
:       lda (strp+MAIN,x)
        sta tmp
        ora tmp+1
        beq streamend
        ; cur = (main-1) + offset
        lda strp+MAIN,x
        clc
        adc tmp
        sta strp+CUR,x
        lda strp+MAIN+1,x
        adc tmp+1
        sta strp+CUR+1,x
        lda strp+CUR,x
        bne :+
        dec strp+CUR+1,x
:       dec strp+CUR,x
        ; main += 1 (past the offset)
        inc strp+MAIN,x
        bne :+
        inc strp+MAIN+1,x
:       jmp fetchinl

streamend:
        lda #0
        sta strp+MAIN+1,x
        rts

; ---------------------------------------------------------------------------
; sbf_start - prepare to play. A/X = SBF buffer address (lo/hi),
; songnum = song index.
sbf_start:
        sta ptr
        stx ptr+1

        ; stream table offset = BE word at 0, + 18*songnum
        ldy #0
        lda (ptr),y
        sta tmp+1
        iny
        lda (ptr),y
        sta tmp
        ldx songnum
        beq @nosong
@songlp:
        lda tmp
        clc
        adc #18
        sta tmp
        bcc :+
        inc tmp+1
:       dex
        bne @songlp
@nosong:
        ; tmp = absolute address of the stream table
        lda tmp
        clc
        adc ptr
        sta tmp
        lda tmp+1
        adc ptr+1
        sta tmp+1

        ldx #0                  ; X = stream*8
        ldy #0                  ; Y = stream*2
@strlp:
        lda #0
        sta strp+CNT,x
        sta strp+FRM,x
        sta strp+CUR,x
        sta strp+CUR+1,x
        lda (tmp),y
        sta strp+MAIN+1,x
        iny
        lda (tmp),y
        iny
        sta strp+MAIN,x
        ora strp+MAIN+1,x
        beq @null               ; offset 0 = no stream (hi already 0)
        lda strp+MAIN,x
        clc
        adc ptr
        sta strp+MAIN,x
        lda strp+MAIN+1,x
        adc ptr+1
        sta strp+MAIN+1,x
@null:
        txa
        clc
        adc #8
        tax
        cpx #NSTR*8
        bne @strlp

        jsr convtones

        lda #0
        sta noisebyte
        sta toneClo
        sta toneChi
        lda #15                 ; display: all channels silent
        sta vvol
        sta vvol+8
        sta vvol+16
        sta vvol+24

        ; channel layout
        lda layout
        beq :+
        lda #3
:       tax                     ; X = layout*3
        ldy #0
:       lda lchip,x
        sta chipsel,y
        lda ltreg,x
        sta tregs,y
        lda ltvol,x
        sta tvols,y
        inx
        iny
        cpy #3
        bne :-
        ldx layout
        lda lmixw,x
        sta mixwhite
        lda lmixp,x
        sta mixper

        ; initial chip state: everything silent
        lda lmix1,x
        ldy #7
        jsr mb_wr1
        lda lmix2,x
        ldy #7
        jsr mb_wr2
        ldy #8
:       lda #0
        jsr mb_wr1
        lda #0
        jsr mb_wr2
        iny
        cpy #11
        bne :-

        lda #1
        sta active
        rts

; convtones - convert the song's SN tone table into AY periods.
; SN N = ((b1&$3f)<<4) | (b0&$0f), 0 means 1024. AY = (8N+7)/14.
; All 256 entries are converted; unused ones are harmless garbage.
convtones:
        ; ptr = buffer + BE word at 2
        ldy #2
        lda (ptr),y
        tax
        iny
        lda (ptr),y
        clc
        adc ptr
        sta ptr
        txa
        adc ptr+1
        sta ptr+1
        ldx #0
@lp:
        ldy #0
        lda (ptr),y             ; b0: low 4 bits of N
        and #$0f
        sta tmp
        iny                     ; b1: high 6 bits of N
        ; tmp+1:tmp = N = ((b1&$3f)<<4) | b0
        lda (ptr),y
        and #$3f
        lsr a
        lsr a
        lsr a
        lsr a
        sta tmp+1               ; high byte of N = b1>>4
        lda (ptr),y
        asl a
        asl a
        asl a
        asl a
        ora tmp
        sta tmp                 ; low byte of N
        ora tmp+1
        bne :+
        lda #>1024              ; N=0 -> 1024
        sta tmp+1
:
        ; tmp = 8N+7 (N <= 1024, fits in 14 bits)
        asl tmp
        rol tmp+1
        asl tmp
        rol tmp+1
        asl tmp
        rol tmp+1
        lda tmp
        ora #7
        sta tmp
        ; divide tmp by 14 -> quotient in tmp, remainder in A
        lda #0
        ldy #16
@div:
        asl tmp
        rol tmp+1
        rol a
        cmp #14
        bcc :+
        sbc #14
        inc tmp
:       dey
        bne @div
        lda tmp
        sta toneLo,x
        lda tmp+1
        sta toneHi,x
        ; next entry
        lda ptr
        clc
        adc #2
        sta ptr
        bcc :+
        inc ptr+1
:       inx
        bne @lp
        rts

; ---------------------------------------------------------------------------
; sbf_stop - stop playing (does not silence the chips)
sbf_stop:
        lda #0
        sta active
        rts

; ---------------------------------------------------------------------------
; sbf_loop - process one frame. Returns A = nonzero while still playing.
sbf_loop:
        lda active
        bne :+
        ldx #0
        rts
:       lda #0
        sta outact

        ldx #TIMESTR
        lda strp+MAIN+1,x
        beq dovols
        lda strp+FRM,x
        beq @tread
        dec strp+FRM,x
        inc outact
        jmp dovols
@tread:
        jsr getbyte
        ldy strp+MAIN+1,x
        beq dovols
        inc outact
        sta timebyte
        and #$0f
        sta strp+FRM,x
        asl timebyte
        bcc :+
        ldx #0*8
        jsr dotone
:       asl timebyte
        bcc :+
        ldx #1*8
        jsr dotone
:       asl timebyte
        bcc :+
        ldx #2*8
        jsr dotone
:       asl timebyte
        bcc dovols
        jsr donoise

dovols:
        ldx #VOLSTR
@vlp:
        lda strp+MAIN+1,x
        beq @vnext
        lda strp+FRM,x
        beq @vread
        dec strp+FRM,x
        inc outact
        jmp @vnext
@vread:
        jsr getbyte
        ldy strp+MAIN+1,x
        beq @vend
        inc outact
        tay
        and #$0f
        sta strp+FRM,x
        tya
        lsr a
        lsr a
        lsr a
        lsr a
        tay
        sta vvol-VOLSTR,x
        lda voltab,y
        jmp @vwrite
@vend:
        lda #15
        sta vvol-VOLSTR,x
        lda voltab+15
@vwrite:
        cpx #VOLSTR+3*8
        beq @vnoise
        pha
        txa
        sec
        sbc #VOLSTR
        lsr a
        lsr a
        lsr a                   ; SN channel 0-2
        tay
        lda chipsel,y
        sta cursel
        lda tvols,y
        tay
        pla
        jsr wrsel
        jmp @vnext
@vnoise:
        ldy #8
        jsr mb_wr2
@vnext:
        txa
        clc
        adc #8
        tax
        cpx #VOLSTR+4*8
        bne @vlp

        lda outact
        bne :+
        sta active
:       ldx #0
        lda active              ; Z flag reflects the result
        rts

; dotone - X = channel*8 (0,8,16). Read a note and write it to AY1.
dotone:
        lda strp+MAIN+1,x
        beq @done
        jsr getbyte
        ldy strp+MAIN+1,x
        beq @silent
        tay
        lda toneHi,y
        sta tmp+1
        lda toneLo,y
        jmp @write
@silent:
        lda #0                  ; stream ended: period 1 (inaudible)
        sta tmp+1
        lda #1
@write:
        sta tmp
        sta vplo,x
        lda tmp+1
        sta vphi,x
        txa
        lsr a
        lsr a
        lsr a                   ; SN channel 0-2
        tay
        lda chipsel,y
        sta cursel
        lda tregs,y
        sta curreg
        tay
        lda tmp
        jsr wrsel
        ldy curreg
        iny
        lda tmp+1
        jsr wrsel
        cpx #2*8
        bne @done
        ; tone C: remember it and follow it with the noise if needed
        lda tmp
        sta toneClo
        lda tmp+1
        sta toneChi
        lda noisebyte
        and #3
        cmp #3
        beq updnoise
@done:
        rts

; donoise - read a noise command (no 'else' - there is no silent noise)
donoise:
        ldx #NOISESTR
        lda strp+MAIN+1,x
        beq @done
        jsr getbyte
        ldy strp+MAIN+1,x
        bne :+
@done:  rts
:       and #7
        sta noisebyte
        ; fall through

; updnoise - program AY2 from noisebyte (and tone C for rate 3).
; Preserves X.
updnoise:
        lda noisebyte
        and #3
        tay
        lda noisebyte
        and #4
        beq @periodic
        ; white noise
        cpy #3
        beq @wr3
        lda nptab,y
        jmp @wrnp
@wr3:   lda toneChi
        bne @np31
        lda toneClo
        beq @np1
        cmp #31
        bcc @wrnp
@np31:  lda #31
        bne @wrnp
@np1:   lda #1
@wrnp:  sta vnlo
        ldy #0
        sty vnhi
        iny
        sty vnwht
        ldy #6
        jsr mb_wr2
        lda mixwhite            ; noise on A
        ldy #7
        jmp mb_wr2

@periodic:
        cpy #3
        beq @pr3
        lda perhi,y
        sta tmp+1
        lda perlo,y
        sta tmp
        jmp @wrper
@pr3:   ; 15*toneC = 16*toneC - toneC, clamped to 4095
        lda toneClo
        sta tmp
        lda toneChi
        sta tmp+1
        .repeat 4
        asl tmp
        rol tmp+1
        .endrepeat
        lda tmp
        sec
        sbc toneClo
        sta tmp
        lda tmp+1
        sbc toneChi
        sta tmp+1
        cmp #$10
        bcc @wrper
        lda #$ff
        sta tmp
        lda #$0f
        sta tmp+1
@wrper: lda tmp+1
        sta vnhi
        lda #0
        sta vnwht
        lda tmp
        sta vnlo
        ldy #0
        jsr mb_wr2
        lda tmp+1
        ldy #1
        jsr mb_wr2
        lda mixper              ; tone on A
        ldy #7
        jmp mb_wr2

; wrsel - write A to register Y of the chip selected by cursel
wrsel:
        bit cursel
        bmi :+
        jmp mb_wr1
:       jmp mb_wr2

        .rodata
; SN attenuation (0=loud) -> AY level (15=loud)
voltab: .byte 15,14,13,12,11,10,9,8,7,6,5,4,3,2,1,0
; white noise periods for SN rates /512, /1024, /2048
nptab:  .byte 9,18,31
; periodic noise tone periods for SN rates /512, /1024, /2048 (15*N*4/7)
perlo:  .byte <137, <274, <549
perhi:  .byte >137, >274, >549
; channel layouts: single-AY safe, balanced
lchip:  .byte $00,$00,$00, $00,$80,$00
ltreg:  .byte 0,2,4,       0,2,2
ltvol:  .byte 8,9,10,      8,9,9
lmix1:  .byte $38, $3c          ; AY1 mixer
lmix2:  .byte $3f, $3d          ; AY2 mixer before any noise
lmixw:  .byte $37, $35          ; AY2 mixer, white noise
lmixp:  .byte $3e, $3c          ; AY2 mixer, periodic noise

.ifdef SIMTEST
; test hooks for the decoder: stream 0 only
        .export _test_stream, _test_get, _test_ended
        .code
_test_stream:                   ; A/X = stream data
        sta strp+MAIN
        stx strp+MAIN+1
        lda #0
        sta strp+CNT
        rts
_test_get:
        ldx #0
        jsr getbyte
        ldx #0
        rts
_test_ended:                    ; returns 1 when the stream has ended
        ldx #0
        lda strp+MAIN+1
        beq :+
        lda #0
        rts
:       lda #1
        rts
.endif
