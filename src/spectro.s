; spectro.s - spectrum display on the bottom half of text page 1
; (rows 12-23, 40 columns). The text window is limited to rows 0-11 so
; normal output scrolls above it.
;
; Each SN channel is shown at the column of its pitch (log scale, about
; 6 columns per octave from 62 Hz to 5.3 kHz) with a height from its
; volume. Tones are a peak spread over 5 columns; white noise is a flat
; band 5 columns wide at its noise rate; periodic noise is drawn as a tone.
; Bars fall one step per frame. A bar has 3 steps per row: the top cell
; is '.' or ':' when partly filled, and full cells shade from '#' at the
; bottom through '*' to '+' at the top.

        .export spec_clear, spec_frame
        .import vplo, vphi, vvol, vnlo, vnhi, vnwht

SPCOLS  = 40
SPROWS  = 12
SPTOP   = 24 - SPROWS           ; first screen row of the display
SPSTEP  = 3                     ; steps per row
SPLEV   = SPROWS*SPSTEP         ; highest level
SIDE1   = 6                     ; drop 1 and 2 columns from a tone's peak
SIDE2   = 14

; address of text page 1 row r
.define rowaddr(r) $400 + ((r) .mod 8)*$80 + ((r)/8)*$28

        .bss
level:  .res SPCOLS             ; level on screen
target: .res SPCOLS             ; level for this frame
hgt:    .res 1
pctmp:  .res 1

        .code

; spec_clear - blank the display area and forget the bars
spec_clear:
        ldx #SPCOLS-1
@lp:    lda #0
        sta level,x
        lda #$a0
        .repeat SPROWS, r
        sta rowaddr(SPTOP+r),x
        .endrepeat
        dex
        bpl @lp
        rts

; spec_frame - update the display from the player's channel state.
spec_frame:
        lda #0
        ldx #SPCOLS-1
:       sta target,x
        dex
        bpl :-

        ; tones 0-2 (X = channel*8)
        ldx #0
@tone:  ldy vvol,x
        lda voltohgt,y
        beq @tnext
        sta hgt
        txa
        pha
        ldy vphi,x
        lda vplo,x
        jsr pcol
        jsr peak
        pla
        tax
@tnext: txa
        clc
        adc #8
        tax
        cpx #3*8
        bne @tone

        ; noise
        ldy vvol+3*8
        lda voltohgt,y
        beq @draw
        sta hgt
        ldy vnhi
        lda vnlo
        jsr pcol
        ldy vnwht
        bne @white
        jsr peak
        jmp @draw
@white: tax                     ; flat band, columns col-2 .. col+2
        dex
        dex
        ldy #5
:       lda hgt
        sec
        jsr setmax
        inx
        dey
        bne :-

        ; move the bars towards the targets and redraw the changed ones
@draw:  ldx #SPCOLS-1
@col:   lda target,x
        cmp level,x
        bcs :+                  ; rising: jump straight up
        lda level,x             ; falling: one step
        sbc #0                  ; carry is clear, so this subtracts 1
:       cmp level,x
        beq :+
        sta level,x
        jsr drawcol
:       dex
        bpl @col
        rts

; pcol - A/Y = AY period (lo/hi) -> A = display column
pcol:   cpy #4
        bcs @low                ; 1024 or more: the lowest column
        sty pctmp
        lsr pctmp
        ror a
        lsr pctmp
        ror a                   ; A = period / 4
        tay
        lda coltab,y
        rts
@low:   lda #0
        rts

; peak - raise target around column A to a peak of height hgt
peak:   tax
        lda hgt
        sec
        jsr setmax
        dex
        lda hgt
        sec
        sbc #SIDE1
        jsr setmax
        dex
        lda hgt
        sec
        sbc #SIDE2
        jsr setmax
        inx
        inx
        inx
        lda hgt
        sec
        sbc #SIDE1
        jsr setmax
        inx
        lda hgt
        sec
        sbc #SIDE2
        ; fall through
; setmax - target[X] = max(target[X], A). Does nothing if carry is clear
; (a negative height) or X is off the display. Preserves X and Y.
setmax: bcc @rts
        cpx #SPCOLS
        bcs @rts
        cmp target,x
        bcc @rts
        sta target,x
@rts:   rts

; drawcol - draw column X at level A. Preserves X.
drawcol:
        tay
        .repeat SPROWS, k
        lda chars + k*(SPLEV+1),y
        sta rowaddr(23-k),x
        .endrepeat
        rts

        .rodata
; SN attenuation -> bar height
voltohgt:
        .byte 36,34,31,29,26,24,22,19,17,14,12,10,7,5,2,0

; character for row k (0 = bottom) of a bar at level l, one table per row
chars:
        .repeat SPROWS, k
        .repeat SPLEV+1, l
        .if l >= (k+1)*SPSTEP
        .if k < 5
        .byte '#'|$80
        .elseif k < 9
        .byte '*'|$80
        .else
        .byte '+'|$80
        .endif
        .elseif l = k*SPSTEP+2
        .byte ':'|$80
        .elseif l = k*SPSTEP+1
        .byte '.'|$80
        .else
        .byte ' '|$80
        .endif
        .endrepeat
        .endrepeat

; AY period / 4 -> column: round(39 * ln(1023/P) / ln(1023/12)), P = 4i+2,
; clamped to 0-39. 1 MHz AY: column 0 = 62 Hz, column 39 = 5.3 kHz.
coltab:
        .byte 39,39,39,38,35,34,32,31,30,29,28,27,26,26,25,25
        .byte 24,24,23,23,22,22,21,21,21,20,20,20,19,19,19,18
        .byte 18,18,18,17,17,17,17,16,16,16,16,16,15,15,15,15
        .byte 15,14,14,14,14,14,14,13,13,13,13,13,13,13,12,12
        .byte 12,12,12,12,12,11,11,11,11,11,11,11,11,10,10,10
        .byte 10,10,10,10,10,10,10, 9, 9, 9, 9, 9, 9, 9, 9, 9
        .byte  9, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 7, 7, 7
        .byte  7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 6, 6, 6, 6, 6, 6
        .byte  6, 6, 6, 6, 6, 6, 6, 6, 6, 5, 5, 5, 5, 5, 5, 5
        .byte  5, 5, 5, 5, 5, 5, 5, 5, 5, 4, 4, 4, 4, 4, 4, 4
        .byte  4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 3, 3, 3, 3
        .byte  3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3
        .byte  2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2
        .byte  2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1
        .byte  1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1
        .byte  1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
