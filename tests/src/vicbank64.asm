; ======================================================================
; vicbank64.asm - VIC banks and RAM under the I/O window
; 64tass source.  Load address $2000, run with SYS 8192.
;
;   LOAD"VICBANK64",8,1
;   SYS 8192
;
; WHY THIS TEST EXISTS
;
; A C64 program that puts a bitmap in VIC bank 1 ($4000-$7FFF) or bank 3
; ($C000-$FFFF) is writing RAM that lives underneath the I/O window at
; $D000-$DFFF.  The CPU only reaches that RAM with I/O banked out ($01
; low bits %100, or %011 for write-through), while the VIC always fetches
; RAM there regardless of the CPU's banking.
;
; On an accelerator this is the single most fragile thing in the memory
; map, because the accelerator has to get those writes into the REAL
; machine's DRAM for the VIC to see them, and the CPU-visible copy is not
; the one displayed.  A failure shows up as a picture whose top half is
; correct and whose bottom half is stale - the bitmap crosses $D000
; partway down.
;
; This test does not need a picture.  It writes a known signature under
; the window, reads it back through several banking states, and reports
; each one, so a bench operator can tell "the write never landed" from
; "the write landed but reads come back as ROM".
;
; Output is paged - nothing scrolls without a keypress.
; ======================================================================

        .cpu "65816"

        * = $2000

start:
        lda #147                ; clear
        jsr CHROUT
        lda #0
        sta line_count

        lda #<msg_title
        ldy #>msg_title
        jsr prl
        jsr newline

        jsr save_port

        jsr test_ram_under_io
        jsr test_charrom_read
        jsr test_bank_signature
        jsr test_vic_bank_reg

        jsr restore_port

        jsr newline
        lda #<msg_done
        ldy #>msg_done
        jsr prl
        jsr wait_key
        rts

; ----------------------------------------------------------------------
; The processor port.  Every test below restores it, because leaving I/O
; banked out kills the KERNAL's IRQ handler and the machine with it.
; ----------------------------------------------------------------------
save_port:
        lda $01
        sta saved_01
        rts

restore_port:
        lda saved_01
        sta $01
        rts

; ----------------------------------------------------------------------
; TEST 1 - can the CPU write and read RAM under $D000-$DFFF at all?
;
; $01 = $34 is LORAM=0 HIRAM=0 CHAREN=1, which maps RAM over the whole
; window for reads AND writes.  With interrupts off, write a pattern at
; $D000 and read it straight back.
;
; This is the baseline.  If it fails, nothing else in the file can pass,
; and the fault is in the accelerator's own memory, not in mirroring.
; ----------------------------------------------------------------------
test_ram_under_io:
        lda #<msg_t1
        ldy #>msg_t1
        jsr prl

        ; SAVE THE VIC REGISTERS FIRST.  If the machine fails to bank
        ; I/O out - which is the very fault this test looks for - then
        ; the writes below land on $D000-$D02F instead of RAM, scribbling
        ; sprite coordinates, $D011, $D016 and $D018.  That can blank or
        ; scramble the screen the results are about to be printed on.
        ; Saving and restoring them means a failure is reported rather
        ; than merely witnessed.
        sei
        ldx #$2F
t1_savevic:
        lda $D000,x
        sta vic_save,x
        dex
        bpl t1_savevic

        lda #$34
        sta $01

        ldx #0
t1_write:
        txa
        eor #$5A                ; not a constant, and not the index
        sta $D000,x
        inx
        bne t1_write

        ldx #0
        ldy #0                  ; Y counts mismatches
t1_read:
        txa
        eor #$5A
        cmp $D000,x
        beq t1_next
        iny
t1_next:
        inx
        bne t1_read

        lda saved_01
        sta $01

        ldx #$2F
t1_restvic:
        lda vic_save,x
        sta $D000,x
        dex
        bpl t1_restvic
        cli

        sty t1_bad
        lda #<msg_mismatch
        ldy #>msg_mismatch
        jsr puts
        lda t1_bad
        jsr hex8
        jsr newline

        lda t1_bad
        cmp #1                  ; 0 -> carry clear -> pass
        lda #<msg_t1r           ; neither load touches carry
        ldy #>msg_t1r
        bcc t1_pass
        jmp prl_bad
t1_pass:
        jmp prl_ok

; ----------------------------------------------------------------------
; TEST 2 - with $01 = $33 (%011) a READ of $D000-$DFFF must return the
; CHARACTER ROM, while a WRITE still falls through to the RAM beneath.
;
; This distinguishes the two failure modes that look identical from a
; distance.  If a read-back here returns what test 1 wrote, the machine
; is not mapping chargen at all; if it returns the chargen pattern, the
; window behaves correctly and any missing picture is a mirroring
; problem rather than a banking one.
;
; $D000 holds character 0, the '@' glyph: 3C 66 6E 6E 60 62 3C 00.
; ----------------------------------------------------------------------
test_charrom_read:
        lda #<msg_t2
        ldy #>msg_t2
        jsr prl

        sei
        lda #$33
        sta $01

        ldx #0
t2_copy:
        lda $D000,x
        sta t2_buf,x
        inx
        cpx #8
        bne t2_copy

        lda saved_01
        sta $01
        cli

        lda #<msg_read
        ldy #>msg_read
        jsr puts
        ldx #0
t2_show:
        lda t2_buf,x
        jsr hex8
        jsr space
        inx
        cpx #8
        bne t2_show
        jsr newline

        ; Compare against the known '@' glyph.
        ldx #0
        ldy #0
t2_cmp:
        lda t2_buf,x
        cmp charrom_at,x
        beq t2_next
        iny
t2_next:
        inx
        cpx #8
        bne t2_cmp

        cpy #1
        lda #<msg_t2r
        ldy #>msg_t2r
        bcc t2_pass
        jmp prl_bad
t2_pass:
        jmp prl_ok

; ----------------------------------------------------------------------
; TEST 3 - write a distinct signature into the RAM under the window in
; each of the four 16K VIC banks, then read all four back and check none
; has disturbed another.
;
; Only banks 1 and 3 actually overlap $D000-$DFFF; banks 0 and 2 are
; included as controls, because a mirroring bug that ignores banking
; entirely will corrupt those too and that is worth seeing.
;
; The addresses chosen are inside each bank and outside the I/O window
; except for the $D000 one, so a failure localises to the window rather
; than to "writes are broken".
; ----------------------------------------------------------------------
test_bank_signature:
        lda #<msg_t3
        ldy #>msg_t3
        jsr prl

        sei
        lda #$34                ; RAM everywhere for the CPU
        sta $01

        ldx #0
t3_write:
        lda sig_lo,x
        sta PTRLO
        lda sig_hi,x
        sta PTRHI
        txa
        eor #$A5
        ldy #0
        sta (PTRLO),y
        inx
        cpx #4
        bne t3_write

        ldx #0
t3_read:
        lda sig_lo,x
        sta PTRLO
        lda sig_hi,x
        sta PTRHI
        ldy #0
        lda (PTRLO),y
        sta t3_got,x
        inx
        cpx #4
        bne t3_read

        lda saved_01
        sta $01
        cli

        ldx #0
t3_report:
        lda #<msg_bank
        ldy #>msg_bank
        jsr puts
        txa
        jsr hex8
        jsr space
        lda sig_hi,x
        pha
        lda sig_lo,x
        tay
        pla
        phx
        tax
        tya
        jsr hex16               ; X:A = hi:lo
        plx
        jsr space
        lda t3_got,x
        jsr hex8
        jsr space
        txa
        eor #$A5
        cmp t3_got,x
        bne t3_fail
        lda #<msg_ok
        ldy #>msg_ok
        jsr prl
        bra t3_next
t3_fail:
        lda #<msg_bad
        ldy #>msg_bad
        jsr prl
t3_next:
        inx
        cpx #4
        bne t3_report
        rts

; ----------------------------------------------------------------------
; TEST 4 - the VIC bank select itself, $DD00 bits 0-1, inverted.
;
; Read it, walk it through all four banks, read back each time, restore.
; CIA2 port A also carries the serial bus lines in bits 3-7, so only the
; low two bits are touched and the rest are preserved - getting this
; wrong takes the drive offline.
; ----------------------------------------------------------------------
test_vic_bank_reg:
        lda #<msg_t4
        ldy #>msg_t4
        jsr prl

        sei
        lda $DD00
        sta saved_dd00
        lda $DD02
        sta saved_dd02

        lda saved_dd02
        ora #$03                ; bits 0-1 must be outputs to drive them
        sta $DD02

        ldx #0
t4_loop:
        lda saved_dd00
        and #$FC
        stx t4_tmp
        ora t4_tmp
        eor #$03                ; the register is inverted
        sta $DD00
        lda $DD00
        and #$03
        eor #$03
        sta t4_got,x
        inx
        cpx #4
        bne t4_loop

        lda saved_dd00
        sta $DD00
        lda saved_dd02
        sta $DD02
        cli

        ldx #0
        ldy #0
t4_check:
        txa
        cmp t4_got,x
        beq t4_next
        iny
t4_next:
        inx
        cpx #4
        bne t4_check

        cpy #1
        lda #<msg_t4r
        ldy #>msg_t4r
        bcc t4_pass
        jmp prl_bad
t4_pass:
        jmp prl_ok

; ----------------------------------------------------------------------

        .include "common.inc"

; ----------------------------------------------------------------------
; Data
; ----------------------------------------------------------------------
saved_01:       .byte 0
saved_dd00:     .byte 0
saved_dd02:     .byte 0
t1_bad:         .byte 0
t4_tmp:         .byte 0
t2_buf:         .fill 8, 0
t3_got:         .fill 4, 0
t4_got:         .fill 4, 0
vic_save:       .fill 48, 0

; Character 0 ('@') from 901225-01, the first eight bytes at $D000.
charrom_at:
        .byte $3C, $66, $6E, $6E, $60, $62, $3C, $00

; One probe address per VIC bank.  Bank 1 and bank 3 land under the I/O
; window; banks 0 and 2 are controls in ordinary RAM.
sig_lo: .byte $00, $00, $00, $00
sig_hi: .byte $20, $50, $90, $D0

msg_title:
        .text "SCPU128 - VIC BANKS / RAM UNDER I/O"
        .byte 0
msg_t1:
        .text "T1 RAM UNDER $D000 (PORT $34)"
        .byte 0
msg_t1r:
        .text "   RESULT"
        .byte 0
msg_t2:
        .text "T2 CHARGEN ON READ (PORT $33)"
        .byte 0
msg_t2r:
        .text "   RESULT"
        .byte 0
msg_t3:
        .text "T3 PER-BANK SIGNATURE"
        .byte 0
msg_t4:
        .text "T4 $DD00 VIC BANK SELECT"
        .byte 0
msg_t4r:
        .text "   RESULT"
        .byte 0
msg_mismatch:
        .text "   MISMATCHES $"
        .byte 0
msg_read:
        .text "   GOT "
        .byte 0
msg_bank:
        .text "   BANK "
        .byte 0
msg_done:
        .text "END - PRESS A KEY"
        .byte 0
