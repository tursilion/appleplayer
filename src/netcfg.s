; netcfg.s - network setup for a real W5100: MAC address, DHCP (with manual
; entry as the fallback), and the DNS lookup of the server's address.
; Not needed on AppleWin's virtual W5100, which ignores the addresses and
; resolves names itself.

        .include "apple.inc"

        .export net_setup
        .import prstr, fm_load, fm_save, fnp, fadr, flen, fquiet
        .import net_config, net_udp, net_getc, net_close
        .import tx_begin, tx_byte, tx_commit, tmo_set
        .import mac, myip, netmask, gateway, dnssrv, hostip, udpport, srcport
        .importzp np

NE_ABORT = 1
CFGLEN   = 16                   ; my IP, netmask, gateway, DNS server

; a space padded, high-bit DOS file name
.macro  dosname str
        .repeat .strlen(str), i
        .byte .strat(str, i) | $80
        .endrepeat
        .res 30 - .strlen(str), $a0
.endmacro

DHCP_DISCOVER = 1
DHCP_OFFER    = 2
DHCP_REQUEST  = 3
DHCP_ACK      = 5
DHCP_NAK      = 6

RXTIMEOUT = 180                 ; frames to wait for a reply (3 seconds)
TCPTIMEOUT = 600                ; net.s default, restored afterwards
TRIES     = 3

        .code

; net_setup - configure the W5100 and resolve the server.
; Carry set on failure (message printed), A = NE_ABORT if Esc was pressed.
net_setup:
        jsr setup2
        php
        pha
        lda #<TCPTIMEOUT
        ldx #>TCPTIMEOUT
        jsr tmo_set
        pla
        plp
        rts

setup2:
        ; MAC: WIZnet prefix + 3 bytes from the Monitor's key-wait counter
        lda #$00
        sta mac
        lda #$08
        sta mac+1
        lda #$dc
        sta mac+2
        lda $4e
        sta mac+3
        sta xid
        lda $4f
        sta mac+4
        sta xid+1
        eor $4e
        sta mac+5
        sta xid+2
        sta xid+3
        ldx #7                  ; gateway, netmask: 0.0.0.0 for now
        lda #0
:       sta gateway,x
        dex
        bpl :-
        sta myip
        sta myip+1
        sta myip+2
        sta myip+3
        jsr net_config

        print msg_dhcp
        jsr dhcp
        bcc @conf
        cmp #NE_ABORT
        bne :+
        rts
:       print msg_nodhcp
        jsr cfgload             ; saved addresses on the disk?
        bcs @ask
        print msg_saved
        lda #<myip
        ldy #>myip
        jsr prip
        jsr CROUT
        print msg_usesaved
        jsr RDKEY
        and #$df
        cmp #'N'|$80
        bne @conf
        jsr COUT
        jsr CROUT
@ask:   jsr manual
        print msg_save
        jsr RDKEY
        and #$df
        cmp #'Y'|$80
        bne @conf
        jsr COUT
        jsr CROUT
        jsr cfgsave
@conf:  jsr CROUT
        jsr net_config
        print msg_ip
        lda #<myip
        ldy #>myip
        jsr prip
        jsr CROUT

        print msg_dns
        jsr dnslookup
        bcc :+
        cmp #NE_ABORT
        beq @rts
        print msg_nodns
        sec
@rts:   rts
:       lda #<hostip
        ldy #>hostip
        jsr prip
        jsr CROUT
        clc
        rts

; --- DHCP ---------------------------------------------------------------

dhcp:
        lda #TRIES
        sta tries
@try:   lda #<bcast
        sta np
        lda #>bcast
        sta np+1
        lda #0
        sta udpport
        lda #67
        sta udpport+1
        lda #0                  ; from port 68
        ldx #68
        jsr net_udp
        bcs @fail
        lda #DHCP_DISCOVER
        jsr dhcpsend
        bcs @fail
        lda #DHCP_OFFER
        jsr dhcprecv
        bcs @fail
        ldx #3                  ; request the offered address
:       lda yiaddr,x
        sta reqip,x
        dex
        bpl :-
        lda #DHCP_REQUEST
        jsr dhcpsend
        bcs @fail
        lda #DHCP_ACK
        jsr dhcprecv
        bcs @fail
        jsr net_close
        ldx #3
:       lda yiaddr,x
        sta myip,x
        dex
        bpl :-
        clc
        rts
@fail:  pha
        jsr net_close
        pla
        cmp #NE_ABORT
        beq @err
        dec tries
        bne @try
@err:   sec
        rts

; dhcpsend - send a DHCP message of type A (broadcast)
dhcpsend:
        sta msgtype
        jsr tx_begin
        ldx #0
:       lda bootphdr,x          ; op, htype, hlen, hops
        jsr tx_byte
        inx
        cpx #4
        bne :-
        ldx #0
:       lda xid,x
        jsr tx_byte
        inx
        cpx #4
        bne :-
        lda #0                  ; secs
        jsr tx_byte
        jsr tx_byte
        lda #$80                ; flags: please broadcast the reply
        jsr tx_byte
        lda #0
        jsr tx_byte
        ldx #16                 ; ciaddr, yiaddr, siaddr, giaddr
        jsr txzero
        ldx #0
:       lda mac,x               ; chaddr
        jsr tx_byte
        inx
        cpx #6
        bne :-
        ldx #10                 ; rest of chaddr
        jsr txzero
        ldx #64                 ; sname
        jsr txzero
        ldx #128                ; file
        jsr txzero
        ldx #0
:       lda dhcpopts,x          ; magic cookie, option 53 header
        jsr tx_byte
        inx
        cpx #6
        bne :-
        lda msgtype
        jsr tx_byte
        lda msgtype             ; (tx_byte doesn't keep A)
        cmp #DHCP_REQUEST
        bne @plist
        lda #50                 ; requested IP
        jsr tx_byte
        lda #4
        jsr tx_byte
        ldx #0
:       lda reqip,x
        jsr tx_byte
        inx
        cpx #4
        bne :-
        lda #54                 ; server identifier
        jsr tx_byte
        lda #4
        jsr tx_byte
        ldx #0
:       lda serverid,x
        jsr tx_byte
        inx
        cpx #4
        bne :-
@plist: ldx #0
:       lda dhcpplist,x         ; parameter request list, end
        jsr tx_byte
        inx
        cpx #6
        bne :-
        jmp tx_commit

txzero:
        lda #0
:       jsr tx_byte
        dex
        bne :-
        rts

; dhcprecv - wait for a DHCP reply of type A for our xid. Fills yiaddr,
; serverid, netmask, gateway and dnssrv. Carry set on timeout/NAK/Esc.
dhcprecv:
        sta want
        lda #<RXTIMEOUT
        ldx #>RXTIMEOUT
        jsr tmo_set
        lda #20                 ; give up after this many other packets
        sta pkts
@pkt:   jsr udphdr
        bcc :+
        rts
:
        lda #0
        sta bad
        sta msgtype
        jsr pgetc               ; op must be 2 (reply)
        cmp #2
        beq :+
        inc bad
:       ldx #3                  ; htype, hlen, hops
        jsr pskip
        ldx #0
:       jsr pgetc               ; xid
        cmp xid,x
        beq :+
        inc bad
:       inx
        cpx #4
        bne :--
        ldx #8                  ; secs, flags, ciaddr
        jsr pskip
        ldx #0
:       jsr pgetc
        sta tmpip,x             ; yiaddr
        inx
        cpx #4
        bne :-
        ldx #8+16+64            ; siaddr, giaddr, chaddr, sname
        jsr pskip
        ldx #128+4              ; file, magic cookie
        jsr pskip
@opt:   jsr pgetc
        bcs @end
        cmp #255
        beq @end
        cmp #0
        beq @opt
        sta code
        jsr pgetc
        sta optlen
        lda code
        cmp #53
        bne :+
        jsr pgetc
        sta msgtype
        dec optlen
        jmp @skip
:       ldx #3                  ; is it one of the addresses we want?
:       cmp optcodes,x
        beq @addr
        dex
        bpl :-
        bmi @skip
@addr:  lda optlen
        cmp #4
        bcc @skip
        lda addrlo,x
        sta np
        lda addrhi,x
        sta np+1
        ldy #0
:       jsr pgetc
        sta (np),y
        iny
        cpy #4
        bne :-
        lda optlen
        sec
        sbc #4
        sta optlen
@skip:  ldx optlen
        beq @opt
        jsr pskip
        jmp @opt
@end:   jsr pdrain
        bcs @rts
        lda bad
        bne @next
        lda msgtype
        cmp #DHCP_NAK
        beq @nak
        cmp want
        bne @next
        ldx #3
:       lda tmpip,x
        sta yiaddr,x
        dex
        bpl :-
        clc
@rts:   rts
@next:  dec pkts
        beq :+
        jmp @pkt
:
@nak:   lda #2
        sec
        rts

; --- DNS ----------------------------------------------------------------

dnslookup:
        lda #TRIES
        sta tries
@try:   lda #<dnssrv
        sta np
        lda #>dnssrv
        sta np+1
        lda #0
        sta udpport
        lda #53
        sta udpport+1
        lda srcport+1           ; a port away from the TCP ones
        eor #$20
        ldx srcport
        jsr net_udp
        bcs @fail
        jsr tx_begin
        lda xid                 ; query id
        jsr tx_byte
        lda xid+1
        jsr tx_byte
        ldx #0
:       lda dnsquery,x
        jsr tx_byte
        inx
        cpx #dnsquery_len
        bne :-
        jsr tx_commit
        bcs @fail
        jsr dnsrecv
        bcs @fail
        jsr net_close
        clc
        rts
@fail:  pha
        jsr net_close
        pla
        cmp #NE_ABORT
        beq @err
        dec tries
        bne @try
@err:   sec
        rts

; dnsrecv - wait for the answer and take the first A record into hostip
dnsrecv:
        lda #<RXTIMEOUT
        ldx #>RXTIMEOUT
        jsr tmo_set
        lda #10
        sta pkts
@pkt:   jsr udphdr
        bcc :+
        rts
:
        lda #0
        sta bad
        jsr pgetc               ; id
        cmp xid
        beq :+
        inc bad
:       jsr pgetc
        cmp xid+1
        beq :+
        inc bad
:       jsr pgetc               ; QR must be set
        and #$80
        bne :+
        inc bad
:       jsr pgetc               ; RCODE must be 0
        and #$0f
        beq :+
        inc bad
:       ldx #2                  ; QDCOUNT
        jsr pskip
        jsr pgetc               ; ANCOUNT
        jsr pgetc
        sta ancount
        ldx #4                  ; NSCOUNT, ARCOUNT
        jsr pskip
        lda bad
        bne @drain
        jsr skipname            ; the question
        ldx #4
        jsr pskip
@ans:   lda ancount
        beq @drain
        dec ancount
        jsr skipname
        jsr pgetc               ; type
        sta code
        jsr pgetc
        sta code+1
        ldx #6                  ; class, TTL
        jsr pskip
        jsr pgetc               ; RDLENGTH
        sta optlen+1
        jsr pgetc
        sta optlen
        lda code                ; type A with 4 bytes?
        bne @skiprd
        lda code+1
        cmp #1
        bne @skiprd
        lda optlen+1
        bne @skiprd
        lda optlen
        cmp #4
        bne @skiprd
        ldx #0
:       jsr pgetc
        sta hostip,x
        inx
        cpx #4
        bne :-
        jsr pdrain
        bcs @rts
        clc
@rts:   rts
@skiprd:
        ldx optlen
        beq @ans
        jsr pskip
        jmp @ans
@drain: jsr pdrain
        bcs @rts
        dec pkts
        beq :+
        jmp @pkt
:       lda #2
        sec
        rts

; skipname - skip a (possibly compressed) DNS name
skipname:
        jsr pgetc
        bcs @rts
        cmp #0
        beq @rts
        cmp #$c0
        bcs @ptr
        tax
        jsr pskip
        jmp skipname
@ptr:   jsr pgetc
@rts:   rts

; --- UDP packet reading -------------------------------------------------

; udphdr - read the 8-byte header the W5100 puts before each UDP packet
; (peer address, peer port, data size). Carry set on error.
udphdr:
        lda #0
        sta perr
        ldx #6
:       jsr net_getc
        bcs @rts
        dex
        bne :-
        jsr net_getc
        bcs @rts
        sta plen+1
        jsr net_getc
        sta plen
@rts:   rts

; pgetc - next byte of the current packet; past its end returns 0 with
; carry set. A real error (timeout, Esc) also returns carry set.
pgetc:
        lda perr                ; after an error, fail at once
        bne @err
        lda plen
        ora plen+1
        bne :+
        sec
        rts
:       lda plen
        bne :+
        dec plen+1
:       dec plen
        jsr net_getc
        bcc @rts
        cmp #0                  ; socket closed: treat as a timeout
        bne :+
        lda #2
:       sta perr
@err:   sec
@rts:   rts

; pskip - skip X bytes (1-255) of the packet
pskip:
:       jsr pgetc
        dex
        bne :-
        rts

; pdrain - discard the rest of the packet. Carry set on a real error.
pdrain:
        lda perr
        beq :+
        sec
        rts
:       lda plen
        ora plen+1
        beq @done
        jsr pgetc
        bcc pdrain
        rts
@done:  clc
        rts

; --- manual entry -------------------------------------------------------

manual:
        print msg_manual
        ldx #0
:       stx field
        jsr askip
        ldx field
        inx
        cpx #4
        bne :-
        rts

; askip - prompt for field X (0 my IP, 1 netmask, 2 gateway, 3 DNS server)
; and read a dotted address into it.
askip:
        lda fieldlo,x
        sta np
        lda fieldhi,x
        sta np+1
        lda promptlo,x
        ldy prompthi,x
        jsr prstr
        jsr GETLN1
        cpx #0
        bne @parse
        ; empty line: use the default for netmask / DNS server
        ldy field
        lda defidx,y
        bmi @bad
        tax
        ldy #0
:       lda defaults,x
        sta (np),y
        inx
        iny
        cpy #4
        bne :-
        rts
@parse: ldx #0                  ; input index
        ldy #0                  ; octet
@octet: lda #0
        sta val
        sta digits
@ch:    lda INBUF,x
        inx
        and #$7f
        cmp #'0'
        bcc @sep
        cmp #'9'+1
        bcs @bad
        and #$0f
        sta dig
        lda val                 ; val = val*10 + digit, max 255
        cmp #26
        bcs @bad
        asl a
        sta tmp10
        asl a
        asl a
        adc tmp10
        adc dig
        bcs @bad
        sta val
        inc digits
        jmp @ch
@sep:   pha
        lda digits
        beq @badp
        lda val
        sta (np),y
        pla
        iny
        cpy #4
        beq @last
        cmp #'.'
        beq @octet
        bne @bad
@last:  cmp #13                 ; must end the line
        bne @bad
        rts
@badp:  pla
@bad:   ldx field
        jmp askip

; cfgload - load NETCFG into the four address fields. Carry set if there
; is no usable file.
cfgload:
        jsr cfgargs
        lda #1
        sta fquiet
        jsr fm_load
        bcs @rts
        lda flen                ; must be exactly the right size
        cmp #CFGLEN
        bne @bad
        lda flen+1
        bne @bad
        ldx #0                  ; cfgbuf -> fields
@fld:   lda fieldlo,x
        sta np
        lda fieldhi,x
        sta np+1
        txa
        asl a
        asl a
        tax
        ldy #0
:       lda cfgbuf,x
        sta (np),y
        inx
        iny
        cpy #4
        bne :-
        txa
        lsr a
        lsr a
        tax
        cpx #4
        bne @fld
        clc
@rts:   rts
@bad:   sec
        rts

; cfgsave - save the four address fields as NETCFG
cfgsave:
        ldx #0                  ; fields -> cfgbuf
@fld:   lda fieldlo,x
        sta np
        lda fieldhi,x
        sta np+1
        txa
        asl a
        asl a
        tax
        ldy #0
:       lda (np),y
        sta cfgbuf,x
        inx
        iny
        cpy #4
        bne :-
        txa
        lsr a
        lsr a
        tax
        cpx #4
        bne @fld
        jsr cfgargs
        lda #0
        sta fquiet
        jsr fm_save
        bcs :+
        print msg_saveok
:       rts

cfgargs:
        lda #<cfgname
        sta fnp
        lda #>cfgname
        sta fnp+1
        lda #<cfgbuf
        sta fadr
        lda #>cfgbuf
        sta fadr+1
        lda #CFGLEN
        sta flen
        lda #0
        sta flen+1
        rts

; prip - print the 4-byte address at A/Y as a.b.c.d
prip:
        sta np
        sty np+1
        ldy #0
@lp:    lda (np),y
        jsr prdec
        iny
        cpy #4
        beq @done
        lda #'.'|$80
        jsr COUT
        bne @lp
@done:  rts

; prdec - print A (0-255) in decimal. Preserves Y.
prdec:
        sty savey
        ldx #0                  ; nonzero once a digit has been printed
        stx digits
        ldx #2
@lp:    ldy #'0'|$80
@sub:   cmp pow10,x
        bcc @out
        sbc pow10,x
        iny
        bne @sub
@out:   pha
        tya
        cmp #'0'|$80
        bne @pr
        cpx #0
        beq @pr
        bit digits
        bmi @pr
        bpl @next
@pr:    jsr COUT
        lda #$80
        sta digits
@next:  pla
        dex
        bpl @lp
        ldy savey
        rts

        .rodata
bcast:      .byte 255,255,255,255
cfgname:    dosname "NETCFG"
defaults:   .byte 255,255,255,0, 8,8,8,8
defidx:     .byte $ff, 0, $ff, 4    ; per field: offset in defaults, or none
optcodes:   .byte 1, 3, 6, 54       ; DHCP options: mask, router, DNS, server
addrlo:     .byte <netmask, <gateway, <dnssrv, <serverid
addrhi:     .byte >netmask, >gateway, >dnssrv, >serverid
fieldlo:    .byte <myip, <netmask, <gateway, <dnssrv
fieldhi:    .byte >myip, >netmask, >gateway, >dnssrv
promptlo:   .byte <msg_myip, <msg_mask, <msg_gw, <msg_dnssrv
prompthi:   .byte >msg_myip, >msg_mask, >msg_gw, >msg_dnssrv
bootphdr:   .byte 1,1,6,0
dhcpopts:   .byte 99,130,83,99, 53,1
dhcpplist:  .byte 55,3, 1,3,6, 255
dnsquery:   .byte $01,$00           ; recursion desired
            .byte 0,1, 0,0, 0,0, 0,0
            .byte 12,"harmlesslion",3,"com",0
            .byte 0,1, 0,1          ; type A, class IN
dnsquery_len = * - dnsquery
pow10:      .byte 1,10,100
msg_dhcp:   .byte "GETTING ADDRESS (DHCP)...",13,0
msg_nodhcp: .byte "NO DHCP ANSWER",13,0
msg_manual: .byte "ENTER ADDRESSES AS 192.168.1.10",13,0
msg_myip:   .byte "MY IP: ",0
msg_mask:   .byte "NETMASK (RETURN=255.255.255.0): ",0
msg_gw:     .byte "GATEWAY: ",0
msg_dnssrv: .byte "DNS SERVER (RETURN=8.8.8.8): ",0
msg_ip:     .byte "IP ",0
msg_saved:  .byte "SAVED SETTINGS: IP ",0
msg_usesaved: .byte "USE THEM (RETURN=YES, N=ENTER NEW)? ",0
msg_save:   .byte "SAVE TO DISK (Y/N)? ",0
msg_saveok: .byte "SAVED AS NETCFG",13,0
msg_dns:    .byte "LOOKING UP HARMLESSLION.COM: ",0
msg_nodns:  .byte 13,"DNS LOOKUP FAILED",13,0

        .bss
xid:      .res 4
tries:    .res 1
pkts:     .res 1
want:     .res 1
msgtype:  .res 1
bad:      .res 1
code:     .res 2
optlen:   .res 2
ancount:  .res 1
plen:     .res 2
yiaddr:   .res 4
tmpip:    .res 4
reqip:    .res 4
serverid: .res 4
field:    .res 1
cfgbuf:   .res CFGLEN
perr:     .res 1
val:      .res 1
dig:      .res 1
digits:   .res 1
tmp10:    .res 1
savey:    .res 1
