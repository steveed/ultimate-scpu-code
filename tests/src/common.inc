; ======================================================================
; common.inc - shared output helpers for the SCPU128 test programs
; 64tass source, included by each test
;
; THE POINT OF THIS FILE IS THE PAGING.
;
; Test output that scrolls is useless on a bench: the interesting line has
; already gone off the top by the time a camera is pointed at the screen.
; Every routine here that emits a newline counts it, and at PAGE_ROWS lines
; the program stops, prints a prompt, and waits for a key. Nothing scrolls
; unless the operator lets it.
;
; Use prl / prl_ok / prl_bad rather than calling CHROUT with #13 directly,
; or the line counter drifts and a page will scroll after all.
; ======================================================================

CHROUT          = $FFD2
GETIN           = $FFE4

PTRLO           = $FB
PTRHI           = $FC

PAGE_ROWS       = 20            ; 25-row screen, leaving room for the prompt

; ----------------------------------------------------------------------
; puts - print the string at Y:A (hi:lo), zero terminated. No newline, so
; this does not touch the line count.
; ----------------------------------------------------------------------
puts:
        sta PTRLO
        sty PTRHI
        ldy #0
puts_loop:
        lda (PTRLO),y
        beq puts_done
        jsr CHROUT
        iny
        bne puts_loop
        inc PTRHI
        bra puts_loop
puts_done:
        rts

; ----------------------------------------------------------------------
; newline - emit CR and count it, pausing at the bottom of a page.
; ----------------------------------------------------------------------
newline:
        lda #13
        jsr CHROUT
        inc line_count
        lda line_count
        cmp #PAGE_ROWS
        bcc newline_done
        jsr page_pause
newline_done:
        rts

; ----------------------------------------------------------------------
; page_pause - prompt, wait for a key, clear, reset the counter.
; Also reachable directly when a test wants the screen held after a
; visual result (a bitmap, a sprite arrangement) rather than after text.
; ----------------------------------------------------------------------
page_pause:
        lda #<msg_more
        ldy #>msg_more
        jsr puts
        jsr wait_key
        lda #147                ; clear screen
        jsr CHROUT
        lda #0
        sta line_count
        rts

; ----------------------------------------------------------------------
; wait_key - drain, then block for a fresh keypress.
; ----------------------------------------------------------------------
wait_key:
wk_drain:
        jsr GETIN
        bne wk_drain
wk_wait:
        jsr GETIN
        beq wk_wait
        rts

; ----------------------------------------------------------------------
; prl - print the string at Y:A then a counted newline.
; ----------------------------------------------------------------------
prl:
        jsr puts
        jmp newline

; ----------------------------------------------------------------------
; prl_ok / prl_bad - print a label then a verdict, one counted line.
; Call with Y:A pointing at the label.
; ----------------------------------------------------------------------
prl_ok:
        jsr puts
        lda #<msg_ok
        ldy #>msg_ok
        jmp prl

prl_bad:
        jsr puts
        lda #<msg_bad
        ldy #>msg_bad
        jmp prl

; ----------------------------------------------------------------------
; verdict - Y:A is the label, carry set = pass. Keeps the caller from
; branching around two nearly identical calls.
; ----------------------------------------------------------------------
verdict:
        bcc verdict_bad
        jmp prl_ok
verdict_bad:
        jmp prl_bad

; ----------------------------------------------------------------------
; hex8 - print A as two hex digits. Does not count a line.
; ----------------------------------------------------------------------
hex8:
        pha
        lsr
        lsr
        lsr
        lsr
        jsr hex_nibble
        pla
        and #$0F
hex_nibble:
        cmp #10
        bcc hex_digit
        adc #6                  ; carry set: +7 total, '9'+1 -> 'A'
hex_digit:
        adc #$30
        jmp CHROUT

; ----------------------------------------------------------------------
; hex16 - print X:A as four hex digits (X high).
; ----------------------------------------------------------------------
hex16:
        pha
        txa
        jsr hex8
        pla
        jmp hex8

; ----------------------------------------------------------------------
; div_by - dec_val / A -> quot, remainder in rem.  Restoring division,
; 16 bits, which is plenty for a jiffy count or a prime count.
; ----------------------------------------------------------------------
div_by:
        sta divisor
        lda #0
        sta rem
        sta quot
        sta quot+1
        ldx #16
div_loop:
        asl dec_val
        rol dec_val+1
        rol rem
        lda rem
        cmp divisor
        bcc div_skip
        sbc divisor
        sta rem
        sec
        bra div_bit
div_skip:
        clc
div_bit:
        rol quot
        rol quot+1
        dex
        bne div_loop
        rts

; ----------------------------------------------------------------------
; print_dec - unsigned 16-bit decimal from dec_val, no leading zeros.
; Uncounted: callers decide where the line ends.
; ----------------------------------------------------------------------
print_dec:
        lda #0
        sta pd_started
        ldx #0
pd_digit:
        lda pow10_lo,x
        sta divisor10
        lda pow10_hi,x
        sta divisor10+1
        lda #0
        sta pd_count
pd_sub:
        sec
        lda dec_val
        sbc divisor10
        tay
        lda dec_val+1
        sbc divisor10+1
        bcc pd_emit
        sty dec_val
        sta dec_val+1
        inc pd_count
        bra pd_sub
pd_emit:
        lda pd_count
        bne pd_show
        lda pd_started
        bne pd_show
        cpx #4                  ; always print the units digit
        bne pd_next
pd_show:
        lda #1
        sta pd_started
        lda pd_count
        clc
        adc #$30
        jsr CHROUT
pd_next:
        inx
        cpx #5
        bne pd_digit
        rts

; ----------------------------------------------------------------------
; print_dec_tenths - dec_val is tenths; print as N.N
; ----------------------------------------------------------------------
print_dec_tenths:
        lda #10
        jsr div_by
        lda rem
        sta pdt_frac
        lda quot
        sta dec_val
        lda quot+1
        sta dec_val+1
        jsr print_dec
        lda #'.'
        jsr CHROUT
        lda pdt_frac
        clc
        adc #$30
        jmp CHROUT

; ----------------------------------------------------------------------
; read_jiffy - 16 bits of the KERNAL clock into jiffy_hi:jiffy_lo, read
; twice so a tick landing between the two bytes cannot tear the value.
; $A1/$A2 are the same addresses on the C64 and the C128.
; ----------------------------------------------------------------------
read_jiffy:
rj_retry:
        lda $A1
        sta jiffy_hi
        lda $A2
        sta jiffy_lo
        lda $A1
        cmp jiffy_hi
        bne rj_retry
        rts

; ----------------------------------------------------------------------
; space - one space, uncounted.
; ----------------------------------------------------------------------
space:
        lda #32
        jmp CHROUT

; ----------------------------------------------------------------------
; Data
; ----------------------------------------------------------------------
line_count:
        .byte 0
dec_val:        .word 0
quot:           .word 0
rem:            .byte 0
divisor:        .byte 0
divisor10:      .word 0
pd_count:       .byte 0
pd_started:     .byte 0
pdt_frac:       .byte 0
jiffy_lo:       .byte 0
jiffy_hi:       .byte 0

pow10_lo:       .byte <10000, <1000, <100, <10, <1
pow10_hi:       .byte >10000, >1000, >100, >10, >1

msg_more:
        .text "  -- PRESS A KEY --"
        .byte 0
msg_ok:
        .text " OK"
        .byte 0
msg_bad:
        .text " ** FAIL"
        .byte 0
