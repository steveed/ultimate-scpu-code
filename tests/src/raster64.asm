; ======================================================================
; raster64.asm - VIC raster counter, raster IRQs, and a visible split
; 64tass source.  Load address $2000, run with SYS 8192.
;
;   LOAD"RASTER64",8,1
;   SYS 8192
;
; WHY THIS TEST EXISTS
;
; Raster timing is where an accelerator's bus behaviour becomes visible.
; The shadow CPU runs far faster than 1 MHz, its host accesses are
; asynchronous to the raster, and any DMA it performs steals cycles the
; VIC would otherwise have.  A raster interrupt that fires late, twice,
; or not at all is the first symptom.
;
; Four things are checked:
;   T1  the raster counter actually counts, and bit 8 in $D011 works
;   T2  raster IRQs arrive at the expected rate (one per frame)
;   T3  $D019 is write-1-to-clear, not write-anything-to-clear
;   T4  a two-colour split is drawn and HELD, so it can be photographed
;
; T4 leaves the picture on screen until a key is pressed.  A clean split
; has one sharp horizontal boundary; a torn or jittering boundary means
; the interrupt latency varies, which is exactly what stolen cycles look
; like.
;
; Output is paged - nothing scrolls without a keypress.
; ======================================================================

        .cpu "65816"

        * = $2000

RASTER          = $D012
D011            = $D011
D019            = $D019
D01A            = $D01A
D020            = $D020
IRQVEC          = $0314
CIA1_ICR        = $DC0D

start:
        lda #147
        jsr CHROUT
        lda #0
        sta line_count

        lda #<msg_title
        ldy #>msg_title
        jsr prl
        jsr newline

        jsr test_counter
        jsr test_irq_rate
        jsr test_d019_w1c
        jsr test_split

        jsr newline
        lda #<msg_done
        ldy #>msg_done
        jsr prl
        jsr wait_key
        rts

; ----------------------------------------------------------------------
; TEST 1 - the raster counter moves, and covers lines above 255.
;
; Sample $D012 repeatedly and watch for it changing, then watch $D011
; bit 7 (raster bit 8) toggle.  A PAL frame is 312 lines, so bit 8 must
; be seen both set and clear; if it never sets, either the counter is
; stuck below 256 or the register read is not live.
; ----------------------------------------------------------------------
test_counter:
        lda #<msg_t1
        ldy #>msg_t1
        jsr prl

        lda RASTER
        sta t1_first
        ldx #0
        ldy #0                  ; Y bit0 = saw hi set, bit1 = saw hi clear
t1_loop:
        lda RASTER
        cmp t1_first
        beq t1_same
        inx                     ; X counts changes, saturating below
        beq t1_saturate
t1_same:
        lda D011
        and #$80
        beq t1_hi_clear
        tya
        ora #$01
        tay
        bra t1_next
t1_hi_clear:
        tya
        ora #$02
        tay
t1_next:
        lda t1_count
        bne t1_dec
        dec t1_count+1
t1_dec:
        dec t1_count
        lda t1_count
        ora t1_count+1
        bne t1_loop
t1_saturate:
        sty t1_flags

        lda #<msg_moved
        ldy #>msg_moved
        jsr puts
        txa
        jsr hex8
        jsr space
        lda #<msg_hibit
        ldy #>msg_hibit
        jsr puts
        lda t1_flags
        jsr hex8
        jsr newline

        ; Pass needs both: the counter moved, and bit 8 was seen both ways.
        cpx #0
        beq t1_fail
        lda t1_flags
        cmp #$03
        bne t1_fail
        lda #<msg_t1r
        ldy #>msg_t1r
        jmp prl_ok
t1_fail:
        lda #<msg_t1r
        ldy #>msg_t1r
        jmp prl_bad

; ----------------------------------------------------------------------
; TEST 2 - raster IRQ rate.
;
; Install a raster interrupt on the KERNAL vector at $0314, count the
; entries over roughly one second of jiffy time, and expect one per
; frame: 50 on PAL, 60 on NTSC.  Anything far above that means the
; handler is re-entering because the acknowledge is not sticking;
; anything near zero means the interrupt never arms.
; ----------------------------------------------------------------------
test_irq_rate:
        lda #<msg_t2
        ldy #>msg_t2
        jsr prl

        sei
        lda IRQVEC
        sta saved_irq
        lda IRQVEC+1
        sta saved_irq+1
        lda D01A
        sta saved_d01a

        lda #0
        sta irq_count
        sta irq_count+1

        lda #<raster_isr
        sta IRQVEC
        lda #>raster_isr
        sta IRQVEC+1

        lda D011
        and #$7F                ; raster compare line 100, bit 8 clear
        sta D011
        lda #100
        sta RASTER
        lda #$01
        sta D01A                ; enable raster IRQ
        lda D019
        sta D019                ; clear anything pending
        cli

        ; One second of jiffies.  $A2 is the low byte of the KERNAL clock
        ; and ticks every frame, so this is frame-locked rather than
        ; CPU-speed dependent - which matters on an accelerator.
        lda $A2
        sta t2_start
t2_wait:
        lda $A2
        sec
        sbc t2_start
        cmp #60
        bcc t2_wait

        sei
        lda saved_d01a
        sta D01A
        lda saved_irq
        sta IRQVEC
        lda saved_irq+1
        sta IRQVEC+1
        lda D019
        sta D019
        cli

        lda #<msg_irqs
        ldy #>msg_irqs
        jsr puts
        ldx irq_count+1
        lda irq_count
        jsr hex16
        jsr newline

        ; Accept 40-75: covers PAL and NTSC plus jiffy quantisation.
        lda irq_count+1
        bne t2_fail             ; over 255, far too many
        lda irq_count
        cmp #40
        bcc t2_fail
        cmp #76
        bcs t2_fail
        lda #<msg_t2r
        ldy #>msg_t2r
        jmp prl_ok
t2_fail:
        lda #<msg_t2r
        ldy #>msg_t2r
        jmp prl_bad

raster_isr:
        inc irq_count
        bne isr_ack
        inc irq_count+1
isr_ack:
        lda #$01
        sta D019                ; write 1 to the raster latch bit
        jmp $EA31               ; on to the KERNAL handler

; ----------------------------------------------------------------------
; TEST 3 - $D019 is write-1-to-clear.
;
; Arm the raster latch, wait for it to set, then write a ZERO to $D019.
; A correct VIC leaves the bit set: only a 1 in that position clears it.
; A model that clears on any write fails here, and that difference breaks
; every interrupt handler that acknowledges by writing back what it read.
; ----------------------------------------------------------------------
test_d019_w1c:
        lda #<msg_t3
        ldy #>msg_t3
        jsr prl

        sei
        lda D01A
        sta saved_d01a
        lda #0
        sta D01A                ; latch still sets; no IRQ generated

        lda D011
        and #$7F
        sta D011
        lda #100
        sta RASTER
        lda #$FF
        sta D019                ; clear all latches

t3_arm:
        lda D019
        and #$01
        beq t3_arm              ; wait until the raster latch sets

        lda #$00
        sta D019                ; a zero must NOT clear it
        lda D019
        and #$01
        sta t3_after_zero

        lda #$01
        sta D019                ; a one must clear it
        lda D019
        and #$01
        sta t3_after_one

        lda saved_d01a
        sta D01A
        cli

        lda #<msg_after
        ldy #>msg_after
        jsr puts
        lda t3_after_zero
        jsr hex8
        jsr space
        lda t3_after_one
        jsr hex8
        jsr newline

        lda t3_after_zero
        beq t3_fail             ; zero cleared it - wrong
        lda t3_after_one
        bne t3_fail             ; one did not clear it - wrong
        lda #<msg_t3r
        ldy #>msg_t3r
        jmp prl_ok
t3_fail:
        lda #<msg_t3r
        ldy #>msg_t3r
        jmp prl_bad

; ----------------------------------------------------------------------
; TEST 4 - a visible split, held for the camera.
;
; Two raster compares alternate the border colour, giving one sharp
; horizontal boundary.  This is a picture, not a pass/fail: photograph
; it.  A clean edge means interrupt latency is consistent.  A ragged or
; wandering edge means it is not, which on this design points at DMA
; cycles landing at varying raster positions.
; ----------------------------------------------------------------------
test_split:
        lda #<msg_t4
        ldy #>msg_t4
        jsr prl
        lda #<msg_t4b
        ldy #>msg_t4b
        jsr prl
        jsr wait_key

        sei
        lda IRQVEC
        sta saved_irq
        lda IRQVEC+1
        sta saved_irq+1
        lda D01A
        sta saved_d01a
        lda D020
        sta saved_d020

        lda #<split_isr
        sta IRQVEC
        lda #>split_isr
        sta IRQVEC+1

        lda #0
        sta split_phase
        lda D011
        and #$7F
        sta D011
        lda #80
        sta RASTER
        lda #$01
        sta D01A
        lda D019
        sta D019
        cli

        jsr wait_key            ; hold the picture until the operator is done

        sei
        lda saved_d01a
        sta D01A
        lda saved_irq
        sta IRQVEC
        lda saved_irq+1
        sta IRQVEC+1
        lda saved_d020
        sta D020
        lda D019
        sta D019
        cli
        rts

split_isr:
        lda split_phase
        bne split_lower
        lda #6                  ; blue above
        sta D020
        lda #160
        sta RASTER
        lda #1
        sta split_phase
        bra split_done
split_lower:
        lda #2                  ; red below
        sta D020
        lda #80
        sta RASTER
        lda #0
        sta split_phase
split_done:
        lda #$01
        sta D019
        jmp $EA31

; ----------------------------------------------------------------------

        .include "common.inc"

; ----------------------------------------------------------------------
; Data
; ----------------------------------------------------------------------
saved_irq:      .word 0
saved_d01a:     .byte 0
saved_d020:     .byte 0
t1_first:       .byte 0
t1_flags:       .byte 0
t1_count:       .word $2000     ; sample budget for test 1
t2_start:       .byte 0
t3_after_zero:  .byte 0
t3_after_one:   .byte 0
irq_count:      .word 0
split_phase:    .byte 0

msg_title:
        .text "SCPU128 - RASTER AND RASTER IRQ"
        .byte 0
msg_t1:
        .text "T1 RASTER COUNTER"
        .byte 0
msg_t1r:
        .text "   RESULT"
        .byte 0
msg_moved:
        .text "   CHANGES $"
        .byte 0
msg_hibit:
        .text "HI-BIT $"
        .byte 0
msg_t2:
        .text "T2 RASTER IRQ RATE (1 SEC)"
        .byte 0
msg_t2r:
        .text "   RESULT (EXPECT $32-$3C)"
        .byte 0
msg_irqs:
        .text "   COUNT $"
        .byte 0
msg_t3:
        .text "T3 $D019 WRITE-1-TO-CLEAR"
        .byte 0
msg_t3r:
        .text "   RESULT"
        .byte 0
msg_after:
        .text "   AFTER 0 / AFTER 1: "
        .byte 0
msg_t4:
        .text "T4 VISIBLE SPLIT - PHOTOGRAPH IT"
        .byte 0
msg_t4b:
        .text "   EDGE SHOULD BE SHARP AND STILL"
        .byte 0
msg_done:
        .text "END - PRESS A KEY"
        .byte 0
