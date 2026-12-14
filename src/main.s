; main.s - VGMPLAY: vgmcomp2 SBF player for Apple II + Mockingboard
; BRUN from DOS 3.3. Asks for the Mockingboard slot, then plays SBF files
; (song 0) from the current drive or from the internet jukebox.
; Space stops a song.

        .include "apple.inc"

        .export prstr, playsong, fm_load, fm_save
        .export fnp, fadr, flen, fquiet
        .import sbf_start, sbf_loop, songnum, layout
        .import mb_setslot, mb_detect, mb_init, mb_mute, mb_wait, mb_has2
        .import jukebox
        .import spec_clear, spec_frame
        .import __ZEROPAGE_RUN__, __ZEROPAGE_SIZE__

DOSWARM = $03D0
FMENTRY = $03D6                 ; DOS File Manager
FMPARMS = $03DC                 ; returns File Manager parameter list in Y/A
RWTSIOB = $03E3                 ; returns RWTS IOB address in Y/A

; File Manager parameter list offsets
FM_OP   = $00
FM_SUB  = $01
FM_RECL = $02                   ; OPEN: record length
FM_VOL  = $04
FM_DRV  = $05
FM_SLOT = $06
FM_TYPE = $07
FM_NAME = $08
FM_RLEN = $06                   ; READ: range length
FM_RADR = $08                   ; READ: range address
FM_RC   = $0A                   ; return code
FM_WORK = $0C                   ; 45-byte work area
FM_TSL  = $0E                   ; T/S list buffer
FM_DATA = $10                   ; data sector buffer

FMOPEN  = 1
FMCLOSE = 2
FMREAD  = 3
FMWRITE = 4
RDRANGE = 2

; zero page used only outside playback ($06-$09 are free under DOS/BASIC)
strp    = $06                   ; string pointer
fmp     = $08                   ; File Manager parameter list pointer

        .segment "STARTUP"
start:
        cld
        lda #$80                ; a prompt character DOS won't react to
        sta PROMPT
        jsr HOME
        lda #12                 ; text above, spectrum display below
        sta WNDBTM
        jsr spec_clear
        print msg_title

; --- slot ---
askslot:
        print msg_slot
@key:   jsr RDKEY
        cmp #$8d                ; Return = slot 4
        bne :+
        lda #$b4
:       cmp #$b1
        bcc @key
        cmp #$b8
        bcs @key
        jsr COUT
        and #7                  ; before CROUT, which loads A
        pha
        jsr CROUT
        pla
        sta slot
        jsr mb_setslot
        jsr mb_detect
        bcc @found
        print msg_noslot
        jmp askslot
@found:
        jsr mb_init
        lda #0
        sta layout
        lda mb_has2
        bne asklayout
        print msg_no2
        jmp menu

; --- AY layout (only with two AYs) ---
asklayout:
        print msg_layout
@key:   jsr RDKEY
        cmp #KEY_CR             ; Return = balanced
        bne :+
        lda #$b2
:       cmp #$b1
        beq :+
        cmp #$b2
        bne @key
:       jsr COUT
        and #1
        eor #1                  ; '1' -> 0, '2' -> 1
        sta layout
        jsr CROUT

; --- menu ---
menu:
        jsr CROUT
        print msg_menu
@key:   jsr RDKEY
        and #$df                ; uppercase
        cmp #'D'|$80
        beq @disk
        cmp #'I'|$80
        beq @net
        cmp #'Q'|$80
        bne @key
        jmp quit
@net:   jsr COUT
        jsr CROUT
        jsr jukebox
        jmp menu
@disk:  jsr COUT
        jsr CROUT

; --- file ---
askfile:
        jsr CROUT
        print msg_file
        jsr GETLN1
        cpx #0
        bne :+
        jmp menu
:       cpx #31
        bcc :+
        ldx #30
:       ; copy to the 30-byte, space padded name field, uppercased
        ldy #0
@cp:    cpy #30
        beq @cpdone
        lda #$a0
        dex
        bmi :+
        lda INBUF,y
        cmp #$e0                ; lowercase -> uppercase
        bcc :+
        and #$df
:       sta fname,y
        iny
        bne @cp
@cpdone:
        jsr loadsong
        bcs askfile

        print msg_play
        jsr playsong
        print msg_done
        jmp askfile

; playsong - play the song at SONGBUF until it ends or a key stops it.
; Returns A = the key (KEY_SPACE or KEY_ESC), or 0 if the song ended.
playsong:
        php
        sei
        jsr zpsave
        lda #0
        sta songnum
        sta stopkey
        jsr spec_clear
        lda #<SONGBUF
        ldx #>SONGBUF
        jsr sbf_start
@frame: jsr mb_wait
        jsr sbf_loop
        beq @end
        jsr spec_frame
        lda KBD
        bpl @frame
        sta KBDSTRB
        cmp #KEY_SPACE
        beq :+
        cmp #KEY_ESC
        bne @frame
:       sta stopkey
@end:   jsr mb_mute
        jsr spec_clear
        jsr zprestore
        plp
        lda stopkey
        rts

quit:
        lda #$dd                ; restore the Applesoft prompt
        sta PROMPT
        lda #24                 ; and the full screen text window
        sta WNDBTM
        jmp DOSWARM

; --- zero page save/restore around playback ---
zpsave:
        ldx #<__ZEROPAGE_SIZE__-1
:       lda __ZEROPAGE_RUN__,x
        sta zpsavebuf,x
        dex
        bpl :-
        rts
zprestore:
        ldx #<__ZEROPAGE_SIZE__-1
:       lda zpsavebuf,x
        sta __ZEROPAGE_RUN__,x
        dex
        bpl :-
        rts

; --- loadsong: load binary file 'fname' to SONGBUF.
; Carry set on error (message already printed).
loadsong:
        lda #<fname
        sta fnp
        lda #>fname
        sta fnp+1
        lda #<SONGBUF
        sta fadr
        lda #>SONGBUF
        sta fadr+1
        lda #<SONGMAX
        sta flen
        lda #>SONGMAX
        sta flen+1
        lda #0
        sta fquiet
        jmp fm_load

; fm_load - load the binary file named at fnp (30 bytes, space padded) to
; fadr, at most flen bytes; flen is set to the file's length. Messages are
; suppressed when fquiet is nonzero. Carry set on error.
fm_load:
        ldx #1                  ; the file must already exist
        jsr fmopen
        bcc :+
        rts
:       ; read the 4-byte header (address, length)
        lda #<hdr
        ldx #>hdr
        ldy #4
        jsr fmread
        bcs fmclose
        lda hdr+2
        ora hdr+3
        beq @toobig
        lda flen                ; max - length must not go negative
        cmp hdr+2
        lda flen+1
        sbc hdr+3
        bcs @fits
@toobig:
        lda fquiet
        bne :+
        print msg_big
:       sec
        bcs fmclose
@fits:
        lda hdr+2
        sta rlen
        sta flen
        lda hdr+3
        sta rlen+1
        sta flen+1
        lda fadr
        ldx fadr+1
        ldy #0                  ; length from rlen
        jsr fmread
        ; fall through
fmclose:
        php                     ; keep the result
        pha
        jsr fmsetup
        ldy #FM_OP
        lda #FMCLOSE
        sta (fmp),y
        jsr FMENTRY
        pla
        plp
        rts

; fm_save - save flen bytes at fadr as the binary file named at fnp
; (created if needed). Carry set on error.
; Written a byte at a time: WRITE range was seen to write one byte more
; than asked, while byte writes are unambiguous. Fine for small files.
fm_save:
        ldx #0                  ; may create the file
        jsr fmopen
        bcs @rts
        lda fadr                ; header: address, length
        jsr fmwbyte
        bcs @close
        lda fadr+1
        jsr fmwbyte
        bcs @close
        lda flen
        jsr fmwbyte
        bcs @close
        lda flen+1
        jsr fmwbyte
        bcs @close
        lda fadr
        sta strp
        lda fadr+1
        sta strp+1
        lda flen
        sta rlen
        lda flen+1
        sta rlen+1
@lp:    lda rlen
        ora rlen+1
        beq @close              ; carry clear from the last write
        ldy #0
        lda (strp),y
        jsr fmwbyte
        bcs @close
        inc strp
        bne :+
        inc strp+1
:       lda rlen
        bne :+
        dec rlen+1
:       dec rlen
        jmp @lp
@close: jmp fmclose
@rts:   rts

; fmwbyte - WRITE one byte (A)
fmwbyte:
        pha
        jsr fmsetup
        ldy #FM_OP
        lda #FMWRITE
        sta (fmp),y
        iny
        lda #1                  ; one byte
        sta (fmp),y
        ldy #FM_RADR            ; the byte goes where the range address would
        pla
        sta (fmp),y
        jsr FMENTRY
        jmp fmerror

; fmopen - open the binary file at fnp on the last used slot/drive.
; X = 0 to allow creating it, 1 if it must exist. Carry set on error.
fmopen:
        stx fmx
        ; slot and drive of the last disk access
        jsr RWTSIOB
        sty strp
        sta strp+1
        ldy #1
        lda (strp),y            ; slot*16
        lsr a
        lsr a
        lsr a
        lsr a
        sta lslot
        iny
        lda (strp),y
        sta ldrive

        jsr fmsetup
        ldy #FM_OP
        lda #FMOPEN
        sta (fmp),y
        ldy #FM_RECL
        lda #1
        sta (fmp),y
        iny
        lda #0
        sta (fmp),y
        ldy #FM_VOL
        sta (fmp),y             ; any volume
        iny
        lda ldrive
        sta (fmp),y
        iny
        lda lslot
        sta (fmp),y
        iny
        lda #4                  ; binary
        sta (fmp),y
        iny
        lda fnp
        sta (fmp),y
        iny
        lda fnp+1
        sta (fmp),y
        ldx fmx
        jsr FMENTRY
        jmp fmerror

; fmread - READ range: A/X = address, Y = length (0 = use rlen).
fmread:
        cpy #0
        beq :+
        sty rlen
        ldy #0
        sty rlen+1
:       ldy #FMREAD
        ; fall through
; fmrange - READ or WRITE (Y) rlen bytes at A/X
fmrange:
        sty fmop
        pha
        txa
        pha
        jsr fmsetup
        ldy #FM_OP
        lda fmop
        sta (fmp),y
        iny
        lda #RDRANGE
        sta (fmp),y
        ldy #FM_RLEN
        lda rlen
        sta (fmp),y
        iny
        lda rlen+1
        sta (fmp),y
        ldy #FM_RADR+1
        pla
        sta (fmp),y
        dey
        pla
        sta (fmp),y
        jsr FMENTRY
        jmp fmerror

; fmsetup - point fmp at the parameter list and fill in our buffers
fmsetup:
        jsr FMPARMS
        sty fmp
        sta fmp+1
        ldy #FM_WORK
        lda #<fmwork
        sta (fmp),y
        iny
        lda #>fmwork
        sta (fmp),y
        iny
        lda #<fmtsl
        sta (fmp),y
        iny
        lda #>fmtsl
        sta (fmp),y
        iny
        lda #<fmdata
        sta (fmp),y
        iny
        lda #>fmdata
        sta (fmp),y
        rts

; fmerror - after a File Manager call: if it failed, print a message and
; return carry set.
fmerror:
        bcs :+
        rts
:       ldy #FM_RC
        lda (fmp),y
        ldx fquiet
        beq :+
        sec
        rts
:       cmp #6
        bne :+
        print msg_notfound
        sec
        rts
:       cmp #13
        bne :+
        print msg_type
        sec
        rts
:       cmp #5
        bne :+
        print msg_empty
        sec
        rts
:       pha
        print msg_err
        pla
        jsr PRBYTE
        jsr CROUT
        sec
        rts

; prstr - print the zero terminated string at A/Y (lo/hi)
prstr:
        sta strp
        sty strp+1
        ldy #0
:       lda (strp),y
        beq :+
        ora #$80
        jsr COUT
        iny
        bne :-
:       rts

        .rodata
msg_title:  .byte "VGMCOMP2 PLAYER FOR MOCKINGBOARD",13,13,0
msg_slot:   .byte "MOCKINGBOARD SLOT (1-7, RETURN=4)? ",0
msg_noslot: .byte "NO MOCKINGBOARD FOUND IN THAT SLOT",13,0
msg_no2:    .byte "NO SECOND AY FOUND - NOISE DISABLED",13,0
msg_layout: .byte "1=SINGLE AY SAFE (NOISE RIGHT)",13
            .byte "2=BALANCED STEREO",13
            .byte "AY LAYOUT (RETURN=2)? ",0
msg_menu:   .byte "D=PLAY FROM DISK, I=INTERNET, Q=QUIT: ",0
msg_file:   .byte "FILE TO PLAY (RETURN FOR MENU): ",0
msg_play:   .byte "PLAYING - SPACE OR ESC TO STOP",13,0
msg_done:   .byte "DONE",13,0
msg_big:    .byte "FILE TOO BIG",13,0
msg_notfound: .byte "FILE NOT FOUND",13,0
msg_type:   .byte "NOT A BINARY FILE",13,0
msg_empty:  .byte "FILE IS EMPTY",13,0
msg_err:    .byte "DOS ERROR $",0

        .bss
slot:   .res 1
fnp:    .res 2                  ; fm_load / fm_save arguments
fadr:   .res 2
flen:   .res 2
fquiet: .res 1
fmx:    .res 1
fmop:   .res 1
stopkey: .res 1
lslot:  .res 1
ldrive: .res 1
rlen:   .res 2
hdr:    .res 4
fname:  .res 30
zpsavebuf: .res 128
fmwork: .res 45
fmtsl:  .res 256
fmdata: .res 256
