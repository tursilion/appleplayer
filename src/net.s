; net.s - Uthernet II (WIZnet W5100) TCP client, one socket
; Socket 0 owns all of the W5100's buffer memory: 8K TX at $4000, 8K RX at
; $6000. On AppleWin's virtual W5100 the host name is resolved by the
; emulator (DNS offloading):
; https://github.com/a2retrosystems/uthernet2/wiki/Virtual-W5100-with-DNS
; On a real W5100, netcfg.s sets up the addresses and resolves hostip.
;
; Slot I/O at $C080+slot*16: +4 mode, +5 address hi, +6 address lo,
; +7 data. Every access is recorded in NETPATCH; net_setslot patches the
; operand low bytes.

        .include "apple.inc"

        .export net_setslot, net_detect, net_init
        .export net_connect, net_send, net_getc, net_close
        .export net_config, net_udp, tx_begin, tx_byte, tx_commit
        .export tmo_reset, tmo_set, waitstep
        .export vmode, mac, myip, netmask, gateway, dnssrv, hostip
        .export udpport, srcport
        .exportzp np
        .import mb_poll

; error codes (returned in A with carry set)
NE_END     = 0                  ; connection closed (end of data)
NE_ABORT   = 1                  ; Esc pressed
NE_TIMEOUT = 2
NE_CONNECT = 3
NE_UDP     = 4                  ; couldn't open a UDP socket

; W5100 slot registers
W_MR    = 4
W_ADH   = 5
W_ADL   = 6
W_DAT   = 7

; W5100 internal registers
GAR     = $0001
SUBR    = $0005
SHAR    = $0009
SIPR    = $000F
RMSR    = $001A
TMSR    = $001B
VDNSREG = $0028                 ; $00 on AppleWin's virtual W5100, else $28
CHKREG  = $0001                 ; gateway address byte, used for detection
S0_MR   = $0400
S0_CR   = $0401
S0_SR   = $0403
S0_PORT = $0404
S0_DIPR = $040C
S0_DPORT= $0410
S0_TXWR = $0424
S0_RXRSR= $0426
S0_RXRD = $0428
S0_DNS  = $042A                 ; virtual W5100: length-prefixed host name
TXBASE  = $4000
RXBASE  = $6000
BUFMASK = $1FFF

; socket commands and states
CMD_OPEN    = $01
CMD_CONNECT = $04
CMD_DISCON  = $08
CMD_CLOSE   = $10
CMD_SEND    = $20
CMD_RECV    = $40
SR_CLOSED   = $00
SR_INIT     = $13
SR_ESTAB    = $17
SR_UDP      = $22

TIMEOUT = 600                   ; frames (10 seconds)

.macro  nio op, reg
        .local here
here    = *
        op a:$C080+(reg)
        .pushseg
        .segment "NETPATCH"
        .word here+1
        .popseg
.endmacro

        .import __NETPATCH_LOAD__, __NETPATCH_SIZE__

np      = $FA                   ; pointer argument (free under DOS/Monitor)

        .bss
avail:    .res 2                ; bytes left in the current RX chunk
consumed: .res 2                ; bytes read since the last RECV
wtmp:     .res 2
srcport:  .res 2
tmo:      .res 2
slotlo:   .res 1
tmolen:   .res 2
txptr:    .res 2                ; TX write pointer at tx_begin
txcount:  .res 2
vmode:    .res 1                ; nonzero on AppleWin's virtual W5100
; network configuration, in W5100 register order
gateway:  .res 4
netmask:  .res 4
mac:      .res 6
myip:     .res 4
dnssrv:   .res 4
hostip:   .res 4                ; resolved server address (real W5100)
udpport:  .res 2                ; UDP destination port (big endian)
savex:    .res 1
savey:    .res 1

        .code

; net_setslot - A = slot 1-7
net_setslot:
        asl a
        asl a
        asl a
        asl a
        ora #$80
        sta slotlo
        ldx #0
net_setslot_lp:    lda __NETPATCH_LOAD__,x
        sta net_setslot_ld+1
        sta net_setslot_st+1
        lda __NETPATCH_LOAD__+1,x
        sta net_setslot_ld+2
        sta net_setslot_st+2
net_setslot_ld:    lda $ffff               ; patched: operand low byte
        and #$0f
        ora slotlo
net_setslot_st:    sta $ffff               ; patched
        inx
        inx
        cpx #<__NETPATCH_SIZE__
        bne net_setslot_lp
        rts

; net_detect - reset the W5100 and identify it.
; Returns A = 0 virtual W5100, 1 real W5100, 2 not found.
net_detect:
        lda #0
        sta vmode
        lda #$80                ; reset
        nio sta, W_MR
        ldx #0
:       dex                     ; give the reset a moment
        bne :-
        lda #$03                ; indirect bus, address auto-increment
        nio sta, W_MR
        nio lda, W_MR
        cmp #$03
        bne net_detect_none
        ; a register must read back what was written
        lda #>CHKREG
        ldx #<CHKREG
        ldy #$a5
        jsr putbyte
        lda #>CHKREG
        ldx #<CHKREG
        jsr getbyte
        cmp #$a5
        bne net_detect_none
        lda #>VDNSREG
        ldx #<VDNSREG
        jsr getbyte
        tay
        tya
        bne :+
        lda #1
        sta vmode
        lda #0                  ; A = 0: virtual
        rts
:
        cmp #$28
        bne net_detect_none
        lda #1
        rts
net_detect_none:  lda #2
        rts

; net_init - give socket 0 all of the buffer memory
net_init:
        lda #>RMSR
        ldx #<RMSR
        ldy #$03
        jsr putbyte
        lda #>TMSR
        ldx #<TMSR
        ldy #$03
        jsr putbyte
        lda $4e                 ; first source port: $C000 + random
        sta srcport             ; (Monitor key-wait counter)
        lda $4f
        ora #$c0
        sta srcport+1
        lda #<TIMEOUT
        ldx #>TIMEOUT
        jmp tmo_set

; net_config - load the address registers from gateway..myip
net_config:
        lda #>GAR
        ldx #<GAR
        jsr setadr
        ldx #0
:       lda gateway,x
        nio sta, W_DAT
        inx
        cpx #18                 ; gateway, netmask, mac, myip
        bne :-
        rts

; nextport - step the source port and write it to the socket
nextport:
        inc srcport
        bne :+
        inc srcport+1
        bne :+
        lda #$c0
        sta srcport+1
:       lda srcport+1
        ldx srcport
        ; fall through
; setport - socket 0 source port = A/X (hi/lo)
setport:
        pha
        txa
        pha
        lda #>S0_PORT
        ldx #<S0_PORT
        jsr setadr
        pla
        tax
        pla
        nio sta, W_DAT
        nio stx, W_DAT
        rts

; setdest - destination address from np (4 bytes) and port from udpport
setdest:
        lda #>S0_DIPR
        ldx #<S0_DIPR
        jsr setadr
        ldy #0
:       lda (np),y
        nio sta, W_DAT
        iny
        cpy #4
        bne :-
        lda udpport             ; S0_DPORT follows S0_DIPR
        nio sta, W_DAT
        lda udpport+1
        nio sta, W_DAT
        rts

; net_udp - open socket 0 for UDP to the address at np, port udpport,
; from source port A/X (hi/lo). Carry set on error.
net_udp:
        pha
        txa
        pha
        jsr shutsock
        lda #>S0_MR
        ldx #<S0_MR
        ldy #$02                ; UDP
        jsr putbyte
        pla
        tax
        pla
        jsr setport
        jsr setdest
        ldy #CMD_OPEN
        jsr command
        jsr cmdwait
        bcs net_udp_rts
        jsr getsr
        cmp #SR_UDP
        beq net_udp_ok
        lda #NE_UDP
        sec
net_udp_rts:
        rts
net_udp_ok:
        jsr rxreset
        clc
        rts

; shutsock - close anything left over on socket 0
shutsock:
        jsr getsr
        beq :+
        ldy #CMD_CLOSE
        jsr command
        jmp closesock
:       rts

rxreset:
        lda #0
        sta avail
        sta avail+1
        sta consumed
        sta consumed+1
        rts

; net_connect - TCP connect to port 80 of the host whose length-prefixed
; name is at np. Carry set on error (A = code).
net_connect:
        jsr shutsock
        jsr tmo_reset
        lda vmode
        bne net_connect_name
        ; real W5100: connect to hostip
        lda #>S0_MR
        ldx #<S0_MR
        ldy #$21                ; TCP, no delayed ACK
        jsr putbyte
        lda #<hostip
        sta np
        lda #>hostip
        sta np+1
        lda #0
        sta udpport
        lda #80
        sta udpport+1
        jsr setdest
        jmp net_connect_open
net_connect_name:
        lda #>S0_MR
        ldx #<S0_MR
        ldy #$29                ; TCP, no delayed ACK, DNS offloading
        jsr putbyte
        lda #>S0_DNS
        ldx #<S0_DNS
        jsr setadr
        ldy #0
        lda (np),y
        tax
        inx                     ; length byte + name
:       lda (np),y
        nio sta, W_DAT
        iny
        dex
        bne :-
        lda #>S0_DPORT
        ldx #<S0_DPORT
        jsr setadr
        lda #0
        nio sta, W_DAT
        lda #80
        nio sta, W_DAT
net_connect_open:
        jsr nextport            ; a new source port each time
        ldy #CMD_OPEN
        jsr command
net_connect_init:  jsr getsr
        cmp #SR_INIT
        beq net_connect_conn
        jsr waitstep
        bcc net_connect_init
        rts
net_connect_conn:  ldy #CMD_CONNECT
        jsr command
net_connect_est:   jsr getsr
        cmp #SR_ESTAB
        beq net_connect_ok
        cmp #SR_CLOSED
        beq net_connect_fail
        jsr waitstep
        bcc net_connect_est
        rts
net_connect_fail:  lda #NE_CONNECT
        sec
        rts
net_connect_ok:
        jsr rxreset
        clc
        rts

; net_send - send X bytes (1-255) from np. Carry set on error.
net_send:
        stx savex
        jsr tx_begin
        ldy #0
:       lda (np),y
        jsr tx_byte
        iny
        cpy savex
        bne :-
        jmp tx_commit

; tx_begin - start writing a packet into the TX buffer
tx_begin:
        lda #>S0_TXWR
        ldx #<S0_TXWR
        jsr getword
        sta txptr+1
        lda wtmp
        sta txptr
        lda txptr+1
        and #>BUFMASK
        ora #>TXBASE
        ldx txptr
        jsr setadr
        lda #0
        sta txcount
        sta txcount+1
        rts

; tx_byte - append A to the packet. Preserves X and Y.
tx_byte:
        nio sta, W_DAT
        inc txcount
        bne :+
        inc txcount+1
:       nio lda, W_ADH          ; wrap at the end of the TX buffer
        cmp #>(TXBASE+BUFMASK+1)
        bne :+
        lda #>TXBASE
        nio sta, W_ADH
:       rts

; tx_commit - send the packet. Carry set on error.
tx_commit:
        lda txptr
        clc
        adc txcount
        sta wtmp
        lda txptr+1
        adc txcount+1
        pha
        lda #>S0_TXWR
        ldx #<S0_TXWR
        jsr setadr
        pla
        nio sta, W_DAT
        lda wtmp
        nio sta, W_DAT
        ldy #CMD_SEND
        jsr command
        jmp cmdwait

; net_getc - next received byte in A, carry clear.
; Carry set at the end of the data (A = NE_END) or on error (A = code).
net_getc:
        lda avail
        ora avail+1
        beq refill
getc1:  lda avail
        bne :+
        dec avail+1
:       dec avail
        inc consumed
        bne :+
        inc consumed+1
:       nio lda, W_DAT
        clc
        rts

; refill - get the next chunk of received data. Preserves X and Y, which
; callers use as loop counters around net_getc.
refill:
        stx savex
        sty savey
        jsr refill2
        ldx savex
        ldy savey
        rts

refill2:
        ; hand the bytes we have read back to the W5100
        lda consumed
        ora consumed+1
        beq refill2_wait
        lda #>S0_RXRD
        ldx #<S0_RXRD
        jsr getword
        tax
        lda wtmp
        clc
        adc consumed
        sta wtmp
        txa
        adc consumed+1
        sta wtmp+1
        lda #>S0_RXRD
        ldx #<S0_RXRD
        jsr setadr
        lda wtmp+1
        nio sta, W_DAT
        lda wtmp
        nio sta, W_DAT
        ldy #CMD_RECV
        jsr command
        lda #0
        sta consumed
        sta consumed+1
refill2_wait:  jsr tmo_reset
refill2_lp:    jsr cmdwait
        bcs refill2_rts
        jsr getsr
        pha
        ; RX received size, re-read until it settles
refill2_rsr:   lda #>S0_RXRSR
        ldx #<S0_RXRSR
        jsr getword
        sta avail+1
        lda wtmp
        sta avail
        lda #>S0_RXRSR
        ldx #<S0_RXRSR
        jsr getword
        cmp avail+1
        bne refill2_rsr
        lda wtmp
        cmp avail
        bne refill2_rsr
        pla
        ldx avail
        bne refill2_data
        ldx avail+1
        bne refill2_data
        cmp #SR_ESTAB           ; nothing waiting: closed means done
        beq :+
        cmp #SR_UDP
        beq :+
        lda #NE_END
        sec
        rts
:       jsr waitstep
        bcc refill2_lp
refill2_rts:   rts

refill2_data:  ; chunk = min(size, end of RX buffer - read address)
        lda #>S0_RXRD
        ldx #<S0_RXRD
        jsr getword
        and #>BUFMASK
        ora #>RXBASE
        sta wtmp+1              ; wtmp = physical read address
        ldx wtmp
        jsr setadr
        lda #0                  ; room = $8000 - address
        sec
        sbc wtmp
        tax
        lda #>(RXBASE+BUFMASK+1)
        sbc wtmp+1
        cmp avail+1
        bcc refill2_room
        bne getc1j
        cpx avail
        bcs getc1j
refill2_room:  sta avail+1
        stx avail
getc1j: jmp getc1

; net_close - disconnect and wait (briefly) for the socket to close
net_close:
        jsr tmo_reset
        jsr cmdwait
        jsr getsr
        cmp #SR_UDP
        bne :+
        ldy #CMD_CLOSE
        jsr command
        jmp closesock
:       ldy #CMD_DISCON
        jsr command
        ; fall through
closesock:
        lda #60                 ; up to a second for a clean close
        sta tmo
        lda #0
        sta tmo+1
closesock_lp:    jsr getsr
        beq closesock_done
        jsr waitstep
        bcc closesock_lp
        ldy #CMD_CLOSE
        jsr command
closesock_done:  rts

; --- helpers ---

; command - write command Y to socket 0
command:
        lda #>S0_CR
        ldx #<S0_CR
        jmp putbyte

; cmdwait - wait for the socket command register to clear
cmdwait:
:       lda #>S0_CR
        ldx #<S0_CR
        jsr getbyte
        beq :+
        jsr waitstep
        bcc :-
        rts
:       clc
        rts

getsr:
        lda #>S0_SR
        ldx #<S0_SR
        ; fall through
; getbyte - A/X = W5100 address (hi/lo), returns the byte in A (flags set)
getbyte:
        jsr setadr
        nio lda, W_DAT
        rts

; getword - big endian word at A/X: returns hi in A, lo in wtmp
getword:
        jsr setadr
        nio lda, W_DAT
        pha
        nio lda, W_DAT
        sta wtmp
        pla
        rts

; putbyte - write Y to W5100 address A/X
putbyte:
        jsr setadr
        nio sty, W_DAT
        rts

setadr:
        nio sta, W_ADH
        nio stx, W_ADL
        rts

; tmo_reset - restart the timeout
tmo_reset:
        lda tmolen
        sta tmo
        lda tmolen+1
        sta tmo+1
        rts

; tmo_set - set the timeout to A/X (lo/hi) frames and restart it
tmo_set:
        sta tmolen
        stx tmolen+1
        jmp tmo_reset

; waitstep - call while waiting. Carry set (A = code) on Esc or timeout.
; Preserves X and Y.
waitstep:
        lda KBD
        bpl waitstep_tick
        sta KBDSTRB             ; other keys are ignored
        cmp #KEY_ESC
        bne waitstep_tick
        lda #NE_ABORT
        sec
        rts
waitstep_tick:
        jsr mb_poll
        bcc waitstep_ok
        lda tmo
        ora tmo+1
        beq waitstep_tmo        ; already expired
        lda tmo
        bne :+
        dec tmo+1
:       dec tmo
        lda tmo
        ora tmo+1
        bne waitstep_ok
waitstep_tmo:
        lda #NE_TIMEOUT
        sec
        rts
waitstep_ok:    clc
        rts
