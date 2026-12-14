; jukebox.s - internet jukebox: fetch songs from the TI-99 musicbox server
; and play them, forever.
;
; Each file is http://harmlesslion.com/musicbox/RNDn. The body is a
; 128-byte TIFILES header, then a 6-byte header (big endian):
;   flag ($FFFF = more files follow, $0000 = last), size, TI load address
; then the data, padded to a 256-byte sector. Data is routed by load address:
;   $FF80       4 lines of 32-column text -> screen
;   $A000-$FF7F song data -> SONGBUF + (load - $A000)
;   other       discarded (the first, priming, file)

        .include "apple.inc"

        .export jukebox
        .import prstr, playsong
        .import net_setslot, net_detect, net_init, net_setup
        .import net_connect, net_send, net_getc, net_close
        .import mb_poll
        .importzp np

dst     = $FC                   ; copy destination (free under DOS/Monitor)

JE_HTTP  = $10                  ; server didn't answer 200
JE_FILE  = $11                  ; not a TIFILES file (e.g. "NO")
JE_SHORT = $12                  ; connection closed early
JE_BIG   = $13                  ; song data past the end of the buffer
JE_NONE  = $14                  ; last file arrived but no song data

        .code

jukebox:
        print msg_uslot
@key:   jsr RDKEY
        cmp #KEY_CR             ; Return = slot 3
        bne :+
        lda #$b3
:       cmp #$b1
        bcc @key
        cmp #$b8
        bcs @key
        jsr COUT
        and #7                  ; before CROUT, which loads A
        pha
        jsr CROUT
        pla
        jsr net_setslot
        jsr net_detect
        cmp #2
        bne :+
        print msg_nouth
        rts
:       pha
        jsr net_init
        pla
        beq restart             ; virtual W5100: nothing to set up
        jsr net_setup           ; real W5100: DHCP/manual, DNS
        bcc restart
        rts

restart:
        jsr HOME
        print msg_title
        lda #1
        sta index
        lda #0
        sta gotsong
nextfile:
        jsr fetch
        bcc @ok
        cmp #1                  ; Esc
        bne :+
        rts
:       jsr showerr
        jsr pause
        bcc restart
        rts
@ok:    lda flag
        beq @last
        inc index
        jmp nextfile
@last:  lda gotsong
        bne :+
        lda #JE_NONE
        jsr showerr
        jsr pause
        bcc restart
        rts
:       print msg_play
        sta KBDSTRB             ; drop keys pressed while downloading
        jsr playsong
        cmp #KEY_ESC
        bne restart
        rts

; fetch - download RND<index> and route its data.
; Carry set on error, A = code.
fetch:
        jsr buildreq
        lda #<hostname
        sta np
        lda #>hostname
        sta np+1
        jsr net_connect
        bcc :+
        rts
:       lda #<reqbuf
        sta np
        lda #>reqbuf
        sta np+1
        ldx reqlen
        jsr net_send
        bcs @err1

        ; status line: "HTTP/1.x 200 ..."
@sp:    jsr getc
        bcs @err1
        cmp #' '
        bne @sp
        ldx #0
:       jsr getc
        bcs @err1
        cmp str200,x
        bne @http1
        inx
        cpx #3
        bne :-
        ; skip header lines up to the empty one
@line:  ldx #0                  ; characters on this line
@hdr:   jsr getc
        bcs @err1
        cmp #13
        beq @hdr
        cmp #10
        beq :+
        inx
        bne @hdr
        ldx #1
        bne @hdr
:       cpx #0
        bne @line

        jmp @tifiles
@err1:  jmp @err
@http1: jmp @http
@tifiles:
        ; TIFILES header: check the signature, skip the rest
        ldx #0
:       jsr getc
        bcs @err
        cpx #8
        bcs @skip
        cmp tifsig,x
        bne @notti
@skip:  inx
        cpx #128
        bne :-
        ; 6-byte header
        ldx #0
:       jsr getc
        bcs @err
        sta hdr,x
        inx
        cpx #6
        bne :-
        lda hdr                 ; flag: nonzero = more
        ora hdr+1
        sta flag
        lda hdr+3
        sta count
        lda hdr+2
        sta count+1

        ; route by load address
        lda hdr+4
        cmp #$ff
        bne @notext
        lda hdr+5
        cmp #$80
        bne @notext
        jsr dotext
        jmp @drain
@notext:
        lda hdr+4
        cmp #$a0
        bcc @discard
        jsr dosong
        bcs @err
        jmp @drain
@discard:
        jsr skip
        bcs @err

        ; read whatever is left (sector padding) until the server closes
@drain: jsr net_getc
        bcc @drain
        cmp #0
        bne @err
        jsr net_close
        clc
        rts

@http:  lda #JE_HTTP
        bne @err
@notti: lda #JE_FILE
@err:   pha
        jsr net_close
        pla
        sec
        rts

; getc - net_getc, but an early end of data is an error
getc:
        jsr net_getc
        bcc :+
        cmp #0
        bne :+
        lda #JE_SHORT
        sec
:       rts

; skip - discard count bytes
skip:
        jsr getc
        bcs @rts
        jsr deccount
        bne skip
        clc
@rts:   rts

; dotext - print count bytes as 32-column lines (carry set on error)
dotext:
        jsr CROUT
@line:  ldx #32
@lp:    jsr getc
        bcs @rts
        and #$7f
        cmp #$20
        bcs :+
        lda #$20
:       cmp #$60                ; fold lowercase on a II/II+
        bcc :+
        ldy MACHID
        cpy #$06
        beq :+
        and #$df
:       ora #$80
        stx xsave
        jsr COUT
        ldx xsave
        jsr deccount
        beq @done
        dex
        bne @lp
        jsr CROUT
        jmp @line
@done:  jsr CROUT
        clc
@rts:   rts

; dosong - copy count bytes to SONGBUF + (load - $A000)
dosong:
        lda hdr+4               ; offset hi = load hi - $A0
        sec
        sbc #$a0
        sta offhi
        ; end offset = offset + count must not pass SONGMAX
        lda hdr+5
        clc
        adc count
        sta dst
        lda offhi
        adc count+1
        bcs @big
        sta dst+1
        lda #<SONGMAX
        sec
        sbc dst
        lda #>SONGMAX
        sbc dst+1
        bcc @big
        ; dst = SONGBUF + offset
        lda hdr+5
        clc
        adc #<SONGBUF
        sta dst
        lda offhi
        adc #>SONGBUF
        sta dst+1
        lda count
        ora count+1
        beq @done
        ldy #0
@lp:    jsr getc
        bcs @rts
        sta (dst),y
        iny
        bne :+
        inc dst+1
:       jsr deccount
        bne @lp
@done:  lda #1
        sta gotsong
        clc
@rts:   rts
@big:   lda #JE_BIG
        sec
        rts

; deccount - count -= 1, Z set when it reaches 0. Preserves X and Y.
deccount:
        lda count
        bne :+
        dec count+1
:       dec count
        lda count
        ora count+1
        rts

; buildreq - reqbuf = "GET /musicbox/RND<index> HTTP/1.0\r\nHost: ...\r\n\r\n"
buildreq:
        ldx #0
        ldy #0
:       lda req1,y
        beq :+
        sta reqbuf,x
        inx
        iny
        bne :-
:       ; decimal index, no leading zeros
        lda index
        ldy #0                  ; hundreds
:       cmp #100
        bcc :+
        sbc #100
        iny
        bne :-
:       sta xsave
        tya
        beq :+
        ora #'0'
        sta reqbuf,x
        inx
        lda #1
:       sta tens                ; nonzero once a digit has been written
        lda xsave
        ldy #0
:       cmp #10
        bcc :+
        sbc #10
        iny
        bne :-
:       sta xsave
        tya
        bne :+
        lda tens
        beq :++
        lda #0
:       ora #'0'
        sta reqbuf,x
        inx
:       lda xsave
        ora #'0'
        sta reqbuf,x
        inx
        ldy #0
:       lda req2,y
        beq :+
        sta reqbuf,x
        inx
        iny
        bne :-
:       stx reqlen
        rts

; showerr - print an error code
showerr:
        pha
        print msg_err
        pla
        jsr PRBYTE
        jmp CROUT

; pause - wait about 2 seconds before retrying. Carry set if Esc pressed.
pause:
        ldx #120
@lp:    lda KBD
        cmp #KEY_ESC
        bne :+
        sta KBDSTRB
        sec
        rts
:       jsr mb_poll
        bcc @lp
        dex
        bne @lp
        clc
        rts

        .rodata
hostname:   .byte 16,"harmlesslion.com"
req1:       .byte "GET /musicbox/RND",0
req2:       .byte " HTTP/1.0",13,10,"Host: harmlesslion.com",13,10,13,10,0
str200:     .byte "200"
tifsig:     .byte 7,"TIFILES"
msg_uslot:  .byte "UTHERNET II SLOT (1-7, RETURN=3)? ",0
msg_nouth:  .byte "NO UTHERNET II FOUND IN THAT SLOT",13,0
msg_title:  .byte "VGMCOMP2 JUKEBOX - SPACE=NEXT, ESC=MENU",13,0
msg_play:   .byte 13,"PLAYING",13,0
msg_err:    .byte "NETWORK ERROR $",0

        .bss
index:   .res 1
flag:    .res 1
gotsong: .res 1
hdr:     .res 6
count:   .res 2
xsave:   .res 1
tens:    .res 1
offhi:   .res 1
reqlen:  .res 1
reqbuf:  .res 80
