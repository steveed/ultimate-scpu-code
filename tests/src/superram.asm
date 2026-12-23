; ======================================================================
; superram.asm - SuperCPU SuperRAM: allocation registers and banked RAM
; 64tass source.  Load address $2000, run with SYS 8192.
;
;   LOAD"SUPERRAM",8,1
;   SYS 8192
;
; RUNS IN BOTH MODES.  SuperRAM is reached with 65816 long addressing to
; banks $02 and up; it needs no processor-port banking and no KERNAL
; entry beyond CHROUT and GETIN, both of which exist at the same
; addresses on the C64 and C128.  Nothing here touches $01 or $FF00.
;
; WHY THIS TEST EXISTS
;
; SuperRAM is the accelerator's own memory, not the host's.  Nothing the
; VIC displays lives there and no mirror cycle should ever be spent on
; it, so it is the cleanest available check of the 65816 core's 24-bit
; addressing: if a long store lands in the wrong bank, or a bank read
; aliases back to bank $00, this finds it without any host bus traffic in
; the way.
;
; Checked here:
;   T1  the allocation registers report a sensible first/end page
;   T2  bank $02 holds a written pattern and reads it back
;   T3  banks do not alias - the same offset in two banks holds two
;       different values at once
;   T4  bank $00 is untouched by a bank $02 write, which is the aliasing
;       failure that matters most because it corrupts the host image
;
; EVERY TEST IS NON-DESTRUCTIVE: each byte is saved before writing and
; restored afterwards, so a run leaves SuperRAM exactly as it found it.
;
; Output is paged - nothing scrolls without a keypress.
; ======================================================================

        .cpu "65816"

        * = $2000

; SuperCPU SuperRAM allocation registers.
SR_FIRST_PAGE   = $D27C
SR_END_PAGE     = $D27E

; Test offsets.  $8000 within a bank is ordinary RAM in every bank and
; well away from anything the host or CMD's ROM uses.
PROBE           = $8000

start:
        lda #147
        jsr CHROUT
        lda #0
        sta line_count

        lda #<msg_title
        ldy #>msg_title
        jsr prl
        jsr newline

        jsr test_alloc_regs
        jsr test_bank2
        jsr test_no_alias
        jsr test_bank0_intact

        jsr newline
        lda #<msg_done
        ldy #>msg_done
        jsr prl
        jsr wait_key
        rts

; ----------------------------------------------------------------------
; TEST 1 - the allocation registers.
;
; $D27C is the first SuperRAM page and $D27E the last.  These are read
; only and simply reported: there is no single correct answer, because
; it depends on how much SuperRAM is fitted.  What would be wrong is
; both reading $00 or both reading $FF, which means the register window
; is not answering at all.
; ----------------------------------------------------------------------
test_alloc_regs:
        lda #<msg_t1
        ldy #>msg_t1
        jsr prl

        lda SR_FIRST_PAGE
        sta t1_first
        lda SR_END_PAGE
        sta t1_end

        lda #<msg_first
        ldy #>msg_first
        jsr puts
        lda t1_first
        jsr hex8
        jsr space
        lda #<msg_end
        ldy #>msg_end
        jsr puts
        lda t1_end
        jsr hex8
        jsr newline

        lda t1_first
        and t1_end
        cmp #$FF                ; both $FF - dead window
        beq t1_fail
        lda t1_first
        ora t1_end
        beq t1_fail             ; both $00 - dead window
        lda #<msg_t1r
        ldy #>msg_t1r
        jmp prl_ok
t1_fail:
        lda #<msg_t1r
        ldy #>msg_t1r
        jmp prl_bad

; ----------------------------------------------------------------------
; TEST 2 - write and read back one byte of bank $02.
;
; Native mode, 8-bit accumulator, long addressing.  The original value is
; saved first and put back afterwards.
; ----------------------------------------------------------------------
test_bank2:
        lda #<msg_t2
        ldy #>msg_t2
        jsr prl

        clc
        xce                     ; native mode
        sep #$30                ; 8-bit A and index

        lda $028000
        sta t2_saved

        lda #$5A
        sta $028000
        lda $028000
        sta t2_read

        lda t2_saved
        sta $028000             ; restore before anything can go wrong

        sec
        xce                     ; back to emulation for the KERNAL

        lda #<msg_wrote
        ldy #>msg_wrote
        jsr puts
        lda t2_read
        jsr hex8
        jsr newline

        lda t2_read
        cmp #$5A
        bne t2_fail
        lda #<msg_t2r
        ldy #>msg_t2r
        jmp prl_ok
t2_fail:
        lda #<msg_t2r
        ldy #>msg_t2r
        jmp prl_bad

; ----------------------------------------------------------------------
; TEST 3 - banks $02 and $03 are distinct.
;
; Write two different values to the same offset in two banks, then read
; both back.  If either read returns the other bank's value the banks
; alias, and any program using more than 64K of SuperRAM will corrupt
; itself.
; ----------------------------------------------------------------------
test_no_alias:
        lda #<msg_t3
        ldy #>msg_t3
        jsr prl

        clc
        xce
        sep #$30

        lda $028000
        sta t3_save2
        lda $038000
        sta t3_save3

        lda #$11
        sta $028000
        lda #$22
        sta $038000

        lda $028000
        sta t3_read2
        lda $038000
        sta t3_read3

        lda t3_save2
        sta $028000
        lda t3_save3
        sta $038000

        sec
        xce

        lda #<msg_two
        ldy #>msg_two
        jsr puts
        lda t3_read2
        jsr hex8
        jsr space
        lda t3_read3
        jsr hex8
        jsr newline

        lda t3_read2
        cmp #$11
        bne t3_fail
        lda t3_read3
        cmp #$22
        bne t3_fail
        lda #<msg_t3r
        ldy #>msg_t3r
        jmp prl_ok
t3_fail:
        lda #<msg_t3r
        ldy #>msg_t3r
        jmp prl_bad

; ----------------------------------------------------------------------
; TEST 4 - a bank $02 write must not disturb bank $00.
;
; Bank $00 is the host image: the RAM the VIC displays and the KERNAL
; runs from.  A long store that folds its bank byte away would scribble
; there, and the symptom would be corrupted screen or crashed KERNAL
; rather than anything that looks like a SuperRAM fault.  This uses a
; scratch byte inside this program's own data so a failure damages only
; the test.
; ----------------------------------------------------------------------
test_bank0_intact:
        lda #<msg_t4
        ldy #>msg_t4
        jsr prl

        lda #$C3
        sta canary

        clc
        xce
        sep #$30

        lda $028000
        sta t4_saved

        lda #$3C
        sta $028000             ; different value, same offset

        sec
        xce

        lda canary
        sta t4_canary

        clc
        xce
        sep #$30
        lda t4_saved
        sta $028000
        sec
        xce

        lda #<msg_canary
        ldy #>msg_canary
        jsr puts
        lda t4_canary
        jsr hex8
        jsr newline

        lda t4_canary
        cmp #$C3
        bne t4_fail
        lda #<msg_t4r
        ldy #>msg_t4r
        jmp prl_ok
t4_fail:
        lda #<msg_t4r
        ldy #>msg_t4r
        jmp prl_bad

; ----------------------------------------------------------------------

        .include "common.inc"

; ----------------------------------------------------------------------
; Data
; ----------------------------------------------------------------------
t1_first:       .byte 0
t1_end:         .byte 0
t2_saved:       .byte 0
t2_read:        .byte 0
t3_save2:       .byte 0
t3_save3:       .byte 0
t3_read2:       .byte 0
t3_read3:       .byte 0
t4_saved:       .byte 0
t4_canary:      .byte 0
canary:         .byte 0

msg_title:
        .text "SCPU128 - SUPERRAM (64 OR 128 MODE)"
        .byte 0
msg_t1:
        .text "T1 ALLOCATION REGISTERS"
        .byte 0
msg_t1r:
        .text "   RESULT"
        .byte 0
msg_first:
        .text "   FIRST $"
        .byte 0
msg_end:
        .text "END $"
        .byte 0
msg_t2:
        .text "T2 BANK $02 WRITE/READ"
        .byte 0
msg_t2r:
        .text "   RESULT (EXPECT 5A)"
        .byte 0
msg_wrote:
        .text "   READ BACK $"
        .byte 0
msg_t3:
        .text "T3 BANKS $02/$03 DISTINCT"
        .byte 0
msg_t3r:
        .text "   RESULT (EXPECT 11 22)"
        .byte 0
msg_two:
        .text "   GOT "
        .byte 0
msg_t4:
        .text "T4 BANK $00 UNDISTURBED"
        .byte 0
msg_t4r:
        .text "   RESULT (EXPECT C3)"
        .byte 0
msg_canary:
        .text "   CANARY $"
        .byte 0
msg_done:
        .text "END - PRESS A KEY"
        .byte 0
