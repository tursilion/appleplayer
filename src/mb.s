; mb.s - Mockingboard Sound II driver
; Two 6522 VIAs at $Cn00 (AY1) and $Cn80 (AY2). Every slot I/O access is
; written as an absolute $C0xx operand and recorded in the PATCHTAB segment;
; mb_setslot patches the high bytes to $Cn.

        .export mb_setslot, mb_detect, mb_init, mb_mute
        .export mb_wr1, mb_wr2, mb_wait, mb_poll, mb_has2

; 6522 registers
V_ORB   = $00
V_ORA   = $01
V_DDRB   = $02
V_DDRA   = $03
V_T1CL   = $04
V_T1CH   = $05
V_ACR   = $0B
V_IFR   = $0D
V_IER   = $0E
V2      = $80

; AY control functions on V_ORB
AYRESET = $00
AYINACT = $04
AYWRITE = $06
AYLATCH = $07

; Timer 1 latch: one NTSC Apple II frame is 65*262 = 17030 cycles,
; and free-run mode adds 2 cycles per period.
FRAMECYC = 17030
T1LATCH = FRAMECYC - 2

; emit "op $C0xx" and remember the operand's high byte for patching
.macro  io op, reg
        .local here
here    = *
        op a:$C000+(reg)
        .pushseg
        .segment "PATCHTAB"
        .word here+2
        .popseg
.endmacro

        .import __PATCHTAB_LOAD__, __PATCHTAB_SIZE__

        .bss
mb_has2: .res 1                 ; nonzero if the second AY was found
cur_hi:  .res 1                 ; current patched high byte
dtmp:    .res 1

        .code

; mb_setslot - A = slot 1-7. Patches every I/O address.
mb_setslot:
        and #7
        ora #$C0
        sta cur_hi
        ldx #0
@lp:    lda __PATCHTAB_LOAD__,x
        sta @st+1
        lda __PATCHTAB_LOAD__+1,x
        sta @st+2
        lda cur_hi
@st:    sta $ffff               ; patched
        inx
        inx
        cpx #<__PATCHTAB_SIZE__
        bne @lp
        rts

; mb_detect - check for the 6522s. Returns carry clear if VIA1 is present,
; and sets mb_has2 if V2 is present too.
; Timer 1 is started at $FFFF and its low byte read twice, 8 cycles apart.
; A real 6522 gives a difference of 8 every time; the floating bus doesn't.
mb_detect:
        lda #$ff
        io sta, V_T1CL
        io sta, V_T1CH
        io sta, V2+V_T1CL
        io sta, V2+V_T1CH
        lda #0
        sta mb_has2

        ldx #8
det_lp1:   io lda, V_T1CL
        sta dtmp
        io lda, V_T1CL            ; read 8 cycles after the first
        jsr chkdelta
        bcs det_none
        dex
        bne det_lp1

        ldx #8
det_lp2:   io lda, V2+V_T1CL
        sta dtmp
        io lda, V2+V_T1CL
        jsr chkdelta
        bcs det_no2
        dex
        bne det_lp2
        inc mb_has2
det_no2:   clc
        rts
det_none:  sec
        rts

; carry clear if dtmp - A is 7..9
chkdelta:
        eor #$ff                ; A = dtmp - A = dtmp + ~A + 1
        sec
        adc dtmp
        sec
        sbc #7
        cmp #3                  ; carry clear if 0..2
        rts

; mb_init - set up both VIAs, reset both AYs, start the frame timer.
mb_init:
        lda #$ff
        io sta, V_DDRA
        io sta, V_DDRB
        io sta, V2+V_DDRA
        io sta, V2+V_DDRB
        lda #$7f                ; no interrupts
        io sta, V_IER
        io sta, V2+V_IER
        lda #AYRESET
        io sta, V_ORB
        io sta, V2+V_ORB
        lda #AYINACT
        io sta, V_ORB
        io sta, V2+V_ORB
        jsr mb_mute
        ; Timer 1 free-running, no PB7 output
        lda #$40
        io sta, V_ACR
        lda #<T1LATCH
        io sta, V_T1CL
        lda #>T1LATCH
        io sta, V_T1CH            ; loads the counter and starts it
        rts

; mb_mute - silence everything: mixers off, volumes 0
mb_mute:
        ldy #7
        lda #$3f
        jsr mb_wr1
        ldy #7
        lda #$3f
        jsr mb_wr2
        ldy #8
@lp:    lda #0
        jsr mb_wr1
        lda #0
        jsr mb_wr2
        iny
        cpy #11
        bne @lp
        rts

; mb_wr1 / mb_wr2 - write A to AY register Y. Preserves X and Y.
mb_wr1:
        io sty, V_ORA
        sty dtmp
        ldy #AYLATCH
        io sty, V_ORB
        ldy #AYINACT
        io sty, V_ORB
        io sta, V_ORA
        ldy #AYWRITE
        io sty, V_ORB
        ldy #AYINACT
        io sty, V_ORB
        ldy dtmp
        rts

mb_wr2:
        io sty, V2+V_ORA
        sty dtmp
        ldy #AYLATCH
        io sty, V2+V_ORB
        ldy #AYINACT
        io sty, V2+V_ORB
        io sta, V2+V_ORA
        ldy #AYWRITE
        io sty, V2+V_ORB
        ldy #AYINACT
        io sty, V2+V_ORB
        ldy dtmp
        rts

; mb_wait - wait for the next frame tick (Timer 1 underflow)
mb_wait:
:       io bit, V_IFR             ; V = bit 6 = Timer 1
        bvc :-
        io lda, V_T1CL            ; clear the flag
        rts

; mb_poll - carry set if a frame tick has passed since the last call
mb_poll:
        clc
        io bit, V_IFR
        bvc :+
        io lda, V_T1CL          ; clear the flag
        sec
:       rts
