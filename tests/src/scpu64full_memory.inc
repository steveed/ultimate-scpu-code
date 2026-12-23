; ======================================================================
; Extended C64 PLA, hidden RAM, private SRAM, and optimization tests
; Codes $21-$2F
; ======================================================================

test_memory_extended:
        lda #<msg_memory_ext
        ldy #>msg_memory_ext
        jsr puts

        lda #$A0
        sta mem_start_hi
        lda #$20
        sta mem_page_count
        jsr memory_test_hidden_range
        ldx #$21
        jsr record_test

        lda #$D0
        sta mem_start_hi
        lda #$10
        sta mem_page_count
        jsr memory_test_hidden_range
        ldx #$22
        jsr record_test

        lda #$E0
        sta mem_start_hi
        lda #$20
        sta mem_page_count
        jsr memory_test_hidden_range
        ldx #$23
        jsr record_test

        jsr memory_test_pla_table
        ldx #$24
        jsr record_test

        jsr memory_test_smc
        ldx #$25
        jsr record_test

        jsr memory_test_hw_gate
        ldx #$26
        jsr record_test

        jsr memory_test_private_sram
        ldx #$27
        jsr record_test

        jsr memory_test_enhanced_optim
        ldx #$28
        jsr record_test

        jsr memory_test_legacy_optim
        ldx #$29
        jsr record_test

        jsr memory_run_boundary_option
        rts

; A native 16-bit access spanning $78FF/$7900 is intentionally retained as
; a high-value core/address-generation test. A broken implementation can stop
; inside the instruction, where no software timeout can recover, so hardware
; runs must opt in. Automated runs skip it unless DANGEROUS=1 is supplied.
memory_run_boundary_option:
.if AUTOMATED
.if DANGEROUS
        jsr memory_test_boundaries
        ldx #$2A
        jmp record_test
.else
        lda #STATUS_SKIP
        ldx #$2A
        jmp record_test
.endif
.else
        lda #<msg_memory_boundary_warn
        ldy #>msg_memory_boundary_warn
        jsr puts
        jsr wait_fresh_key
        cmp #'B'
        beq mrbo_run
        lda #STATUS_SKIP
        ldx #$2A
        jmp record_test
mrbo_run:
        lda #$2A
        sta XR_LAST_CODE
        lda #<msg_memory_boundary_run
        ldy #>msg_memory_boundary_run
        jsr puts
        jsr memory_test_boundaries
        ldx #$2A
        jmp record_test
.endif

; Test every byte in the selected bank-$00 range while all ROM and I/O are
; banked out. Each byte is restored before advancing, so an early failure
; never leaves a damaged hidden-RAM image behind.
memory_test_hidden_range:
        jsr clear_test_detail
        php
        sei
        lda $00
        sta mem_saved_ddr
        ora #$07
        sta $00
        lda $01
        sta mem_saved_port
        and #$F8
        sta $01

        stz PTRLO
        lda mem_start_hi
        sta PTRHI
        lda mem_page_count
        sta mem_pages_left
mthr_page:
        ldy #0
mthr_byte:
        ; Keep emulation vectors intact. SEI protects the IRQ vector, but NMI
        ; is unmaskable and a RESTORE edge while $FFFA/$FFFB held a test
        ; pattern would jump through garbage. The safe sweep is $E000-$FFF9.
        lda PTRHI
        cmp #$FF
        bne mthr_test
        cpy #$FA
        bcs mthr_next
mthr_test:
        lda (PTRLO),y
        sta mem_saved_byte

        lda #$00
        jsr memory_write_verify
        bcc mthr_restore
        lda #$FF
        jsr memory_write_verify
        bcc mthr_restore
        lda #$AA
        jsr memory_write_verify
        bcc mthr_restore
        lda #$55
        jsr memory_write_verify
        bcc mthr_restore
        tya
        eor PTRHI
        eor #$A5
        jsr memory_write_verify
        bcc mthr_restore

        lda mem_saved_byte
        sta (PTRLO),y
mthr_next:
        iny
        bne mthr_byte
        inc PTRHI
        dec mem_pages_left
        bne mthr_page
        lda #STATUS_PASS
        bra mthr_leave

mthr_restore:
        lda mem_saved_byte
        sta (PTRLO),y
        lda #STATUS_FAIL
mthr_leave:
        sta mem_status
        lda mem_saved_port
        sta $01
        lda mem_saved_ddr
        sta $00
        plp
        lda mem_status
        rts

; A is the pattern. Carry set means success. Failure details are latched while
; the pointer still identifies the byte under test.
memory_write_verify:
        sta mem_pattern
        sta (PTRLO),y
        lda (PTRLO),y
        cmp mem_pattern
        beq mwv_ok
        sta test_actual
        lda mem_pattern
        sta test_expect
        tya
        clc
        adc PTRLO
        sta test_address
        lda PTRHI
        adc #0
        sta test_address+1
        stz test_address+2
        clc
        rts
mwv_ok:
        sec
        rts

; Verify all eight LORAM/HIRAM/CHAREN combinations against independently
; sampled ROM, character-ROM, I/O, and hidden-RAM bytes.
memory_test_pla_table:
        jsr clear_test_detail
        php
        sei
        lda $00
        sta mem_saved_ddr
        ora #$07
        sta $00
        lda $01
        sta mem_saved_port

        and #$F8
        ora #$07
        sta $01
        lda $A123
        sta mem_basic_byte
        lda $E123
        sta mem_kernal_byte
        lda $D800
        sta mem_color_byte
        lda #$0A
        sta $D800

        lda mem_saved_port
        and #$F8
        ora #$03
        sta $01
        lda $D800
        sta mem_char_byte

        lda mem_saved_port
        and #$F8
        sta $01
        lda $A123
        sta mem_save_a
        lda $E123
        sta mem_save_e
        lda $D800
        sta mem_save_d
        lda #$A5
        sta $A123
        lda #$5A
        sta $E123
        lda #$C3
        sta $D800

        ldx #0
mtpt_mode:
        lda mem_saved_port
        and #$F8
        sta mem_mode
        txa
        ora mem_mode
        sta $01

        ; BASIC ROM is visible only when LORAM and HIRAM are both one.
        txa
        and #$03
        cmp #$03
        bne mtpt_a_ram
        lda mem_basic_byte
        bra mtpt_a_expect
mtpt_a_ram:
        lda #$A5
mtpt_a_expect:
        sta mem_pattern
        lda $A123
        cmp mem_pattern
        bne mtpt_fail_a

        ; KERNAL ROM follows HIRAM.
        txa
        and #$02
        beq mtpt_e_ram
        lda mem_kernal_byte
        bra mtpt_e_expect
mtpt_e_ram:
        lda #$5A
mtpt_e_expect:
        sta mem_pattern
        lda $E123
        cmp mem_pattern
        bne mtpt_fail_e

        ; D000 is RAM if both ROM controls are low, I/O when CHAREN is set,
        ; and character ROM otherwise.
        txa
        and #$03
        beq mtpt_d_ram
        txa
        and #$04
        beq mtpt_d_char
        lda #$0A
        sta mem_pattern
        lda $D800
        and #$0F
        cmp mem_pattern
        bne mtpt_fail_d
        bra mtpt_next
mtpt_d_char:
        lda mem_char_byte
        sta mem_pattern
        lda $D800
        cmp mem_pattern
        bne mtpt_fail_d
        bra mtpt_next
mtpt_d_ram:
        lda #$C3
        sta mem_pattern
        lda $D800
        cmp mem_pattern
        bne mtpt_fail_d

mtpt_next:
        inx
        cpx #8
        bne mtpt_mode
        lda #STATUS_PASS
        bra mtpt_restore

mtpt_fail_a:
        sta test_actual
        lda #$23
        sta test_address
        lda #$A1
        bra mtpt_fail_common
mtpt_fail_e:
        sta test_actual
        lda #$23
        sta test_address
        lda #$E1
        bra mtpt_fail_common
mtpt_fail_d:
        sta test_actual
        lda #$00
        sta test_address
        lda #$D8
mtpt_fail_common:
        sta test_address+1
        stz test_address+2
        lda mem_pattern
        sta test_expect
        lda #STATUS_FAIL

mtpt_restore:
        sta mem_status
        lda mem_saved_port
        and #$F8
        sta $01
        lda mem_save_a
        sta $A123
        lda mem_save_e
        sta $E123
        lda mem_save_d
        sta $D800
        lda mem_saved_port
        and #$F8
        ora #$07
        sta $01
        lda mem_color_byte
        sta $D800
        lda mem_saved_port
        sta $01
        lda mem_saved_ddr
        sta $00
        plp
        lda mem_status
        rts

; Repeatedly modify an immediate operand and execute it. This catches stale
; instruction-cache lines and write/fetch ordering errors.
memory_test_smc:
        php
        sei
        lda smc_fetch+1
        sta mem_smc_backup
        ldx #0
mtsmc_loop:
        txa
        eor #$5A
        sta mem_pattern
        sta smc_fetch+1
        jsr smc_fetch
        cmp mem_pattern
        bne mtsmc_fail
        inx
        bne mtsmc_loop
        lda #STATUS_PASS
        bra mtsmc_restore
mtsmc_fail:
        sta test_actual
        lda mem_pattern
        sta test_expect
        lda #<smc_fetch+1
        sta test_address
        lda #>smc_fetch+1
        sta test_address+1
        stz test_address+2
        lda #STATUS_FAIL
mtsmc_restore:
        sta mem_status
        lda mem_smc_backup
        sta smc_fetch+1
        plp
        lda mem_status
        rts
smc_fetch:
        lda #$00
        rts

; Closed writes must not change D0B3; open writes must, and closing the bank
; must not change the selected optimization mode.
memory_test_hw_gate:
        php
        sei
        lda SCPU_OPT
        sta mem_optim_old
        stz SCPU_HW_DISABLE
        lda mem_optim_old
        eor #$C7
        and #$C7
        sta mem_pattern
        sta SCPU_OPT
        lda SCPU_OPT
        cmp mem_optim_old
        beq mthg_open
        sta test_actual
        lda mem_optim_old
        sta test_expect
        bra mthg_fail_detail

mthg_open:
        stz SCPU_HW_ENABLE
        lda mem_optim_old
        and #$38
        ora #$85
        sta mem_pattern
        lda #$85
        sta SCPU_OPT
        stz SCPU_HW_DISABLE
        lda SCPU_OPT
        cmp mem_pattern
        bne mthg_fail
        lda #STATUS_PASS
        bra mthg_restore
mthg_fail:
        sta test_actual
        lda mem_pattern
        sta test_expect
mthg_fail_detail:
        lda #$B3
        sta test_address
        lda #$D0
        sta test_address+1
        stz test_address+2
        lda #STATUS_FAIL
mthg_restore:
        sta mem_status
        stz SCPU_HW_ENABLE
        lda mem_optim_old
        sta SCPU_OPT
        stz SCPU_HW_DISABLE
        plp
        lda mem_status
        rts

; Test the complete 512-byte private SRAM aperture except D27C-D27F, whose
; reads are the live SuperRAM allocation registers. Reads must work closed;
; writes must be ignored closed and accepted open.
memory_test_private_sram:
        jsr clear_test_detail
        php
        sei
        lda $00
        sta mem_saved_ddr
        ora #$07
        sta $00
        lda $01
        sta mem_saved_port
        and #$F8
        ora #$07
        sta $01
        stz SCPU_HW_DISABLE
        stz PTRLO
        lda #$D2
        sta PTRHI
        lda #2
        sta mem_pages_left
mtps_page:
        ldy #0
mtps_byte:
        lda PTRHI
        cmp #$D2
        bne mtps_test
        cpy #$7C
        bcc mtps_test
        cpy #$80
        bcc mtps_next
mtps_test:
        lda (PTRLO),y
        sta mem_saved_byte
        eor #$FF
        sta mem_pattern
        sta (PTRLO),y
        lda (PTRLO),y
        cmp mem_saved_byte
        bne mtps_closed_fail

        stz SCPU_HW_ENABLE
        lda mem_pattern
        sta (PTRLO),y
        stz SCPU_HW_DISABLE
        lda (PTRLO),y
        cmp mem_pattern
        bne mtps_open_fail

        stz SCPU_HW_ENABLE
        lda mem_saved_byte
        sta (PTRLO),y
        stz SCPU_HW_DISABLE
mtps_next:
        iny
        bne mtps_byte
        inc PTRHI
        dec mem_pages_left
        bne mtps_page
        lda #STATUS_PASS
        bra mtps_leave

mtps_closed_fail:
        sta test_actual
        lda mem_saved_byte
        sta test_expect
        bra mtps_fail_restore
mtps_open_fail:
        sta test_actual
        lda mem_pattern
        sta test_expect
mtps_fail_restore:
        tya
        sta test_address
        lda PTRHI
        sta test_address+1
        stz test_address+2
        stz SCPU_HW_ENABLE
        lda mem_saved_byte
        sta (PTRLO),y
        stz SCPU_HW_DISABLE
        lda #STATUS_FAIL
mtps_leave:
        sta mem_status
        stz SCPU_HW_DISABLE
        lda mem_saved_port
        sta $01
        lda mem_saved_ddr
        sta $00
        plp
        lda mem_status
        rts

; Exercise all sixteen meaningful v2 selector combinations. Store every
; observed readback in XR_RAW+$00..$0F for direct VICE/hardware comparison.
memory_test_enhanced_optim:
        php
        sei
        lda SCPU_OPT
        sta mem_optim_old
        ldx #0
mteo_loop:
        stz SCPU_HW_ENABLE
        lda optim_values,x
        sta SCPU_OPT
        stz SCPU_HW_DISABLE
        lda SCPU_OPT
        sta XR_RAW+$00,x
        and #$C7
        cmp optim_values,x
        bne mteo_fail
        inx
        cpx #16
        bne mteo_loop
        lda #STATUS_PASS
        bra mteo_restore
mteo_fail:
        sta test_actual
        lda optim_values,x
        sta test_expect
        txa
        sta test_address
        lda #$D0
        sta test_address+1
        stz test_address+2
        lda #STATUS_FAIL
mteo_restore:
        sta mem_status
        stz SCPU_HW_ENABLE
        lda mem_optim_old
        sta SCPU_OPT
        stz SCPU_HW_DISABLE
        plp
        lda mem_status
        rts

memory_test_legacy_optim:
        php
        sei
        lda SCPU_OPT
        sta mem_optim_old
        ldx #0
mtlo_loop:
        stz SCPU_HW_ENABLE
        lda legacy_optim_lo,x
        sta PTRLO
        lda #$D0
        sta PTRHI
        lda #0
        sta (PTRLO)
        stz SCPU_HW_DISABLE
        lda SCPU_OPT
        and #$C0
        sta XR_RAW+$10,x
        cmp legacy_optim_expected,x
        bne mtlo_fail
        inx
        cpx #4
        bne mtlo_loop
        lda #STATUS_PASS
        bra mtlo_restore
mtlo_fail:
        sta test_actual
        lda legacy_optim_expected,x
        sta test_expect
        lda legacy_optim_lo,x
        sta test_address
        lda #$D0
        sta test_address+1
        stz test_address+2
        lda #STATUS_FAIL
mtlo_restore:
        sta mem_status
        stz SCPU_HW_ENABLE
        lda mem_optim_old
        sta SCPU_OPT
        stz SCPU_HW_DISABLE
        plp
        lda mem_status
        rts

; Native 16-bit accesses that straddle an ordinary page boundary. This is a
; compact check for carry propagation in address generation and write data.
memory_test_boundaries:
        jsr clear_test_detail
        php
        sei
        lda $78FF
        sta mem_boundary_backup
        lda $7900
        sta mem_boundary_backup+1
        clc
        xce
        rep #$20
        .al
        lda #$A55A
        sta $78FF
        lda $78FF
        cmp #$A55A
        bne mtb_fail
        lda #STATUS_PASS
        bra mtb_save_status
mtb_fail:
        sta mem_boundary_actual
        sep #$20
        .as
        lda mem_boundary_actual
        sta test_actual
        cmp #$5A
        bne mtb_fail_low
        lda mem_boundary_actual+1
        sta test_actual
        lda #$A5
        sta test_expect
        stz test_address
        lda #$79
        bra mtb_fail_address
mtb_fail_low:
        lda #$5A
        sta test_expect
        lda #$FF
        sta test_address
        lda #$78
mtb_fail_address:
        sta test_address+1
        stz test_address+2
        lda #STATUS_FAIL
        bra mtb_restore_8
mtb_save_status:
        and #$00FF
        sta mem_status_word
        sep #$20
        .as
        lda mem_status_word
mtb_restore_8:
        sta mem_status
        lda mem_boundary_backup
        sta $78FF
        lda mem_boundary_backup+1
        sta $7900
        sec
        xce
        plp
        lda mem_status
        rts

msg_memory_ext:
        .text 13,"MEMORY/PLA/OPT RESULTS",13,0
msg_memory_boundary_warn:
        .text "$2A CROSS-PAGE WORD MAY HARD-HANG",13
        .text "PRESS B TO RUN, OTHER KEY SKIPS",13,0
msg_memory_boundary_run:
        .text "$2A RUNNING $78FF WORD ACCESS",13,0

optim_values:
        .byte $00,$01,$04,$05,$40,$41,$44,$45
        .byte $80,$81,$84,$85,$C0,$C1,$C4,$C5
legacy_optim_lo:
        .byte $74,$75,$76,$77
legacy_optim_expected:
        .byte $00,$40,$80,$C0

mem_status:          .byte 0
mem_status_word:     .word 0
mem_saved_ddr:       .byte 0
mem_saved_port:      .byte 0
mem_start_hi:        .byte 0
mem_page_count:      .byte 0
mem_pages_left:      .byte 0
mem_saved_byte:      .byte 0
mem_pattern:         .byte 0
mem_mode:            .byte 0
mem_basic_byte:      .byte 0
mem_kernal_byte:     .byte 0
mem_char_byte:       .byte 0
mem_color_byte:      .byte 0
mem_save_a:          .byte 0
mem_save_e:          .byte 0
mem_save_d:          .byte 0
mem_smc_backup:      .byte 0
mem_optim_old:       .byte 0
mem_boundary_backup: .fill 2,0
mem_boundary_actual: .fill 2,0
