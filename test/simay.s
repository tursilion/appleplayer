; simay.s - sim65 stand-in for the Mockingboard: AY register shadows
        .export mb_wr1, mb_wr2, _ay1, _ay2

        .bss
_ay1:   .res 16
_ay2:   .res 16

        .code
; write A to register Y, preserve X
mb_wr1: sta _ay1,y
        rts
mb_wr2: sta _ay2,y
        rts
