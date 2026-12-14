; apple.inc - shared Apple II / program definitions

SONGBUF = $3800                 ; song load address (23.5K up to DOS)
SONGMAX = $9600 - SONGBUF       ; DOS 3.3 starts at $9600

WNDBTM  = $23                   ; text window bottom + 1
PROMPT  = $33                   ; GETLN prompt character
INBUF   = $0200
KBD     = $C000
KBDSTRB = $C010
HOME    = $FC58
RDKEY   = $FD0C
GETLN1  = $FD6F                 ; read a line without printing the prompt
CROUT   = $FD8E
PRBYTE  = $FDDA
COUT    = $FDED
MACHID  = $FBB3                 ; $06 on a //e or //c

KEY_SPACE = $A0
KEY_ESC   = $9B
KEY_CR    = $8D

.macro  print str
        lda #<str
        ldy #>str
        jsr prstr
.endmacro
