; ======================================================================
; Extended 65816 tests, codes $12-$1F
; ======================================================================

test_cpu_extended:
        lda #<msg_cpu_ext
        ldy #>msg_cpu_ext
        jsr puts

        jsr cpu_test_widths
        ldx #$12
        jsr record_test

        jsr cpu_test_direct_page
        ldx #$13
        jsr record_test

        jsr cpu_test_stack
        ldx #$14
        jsr record_test

        jsr cpu_test_jsl
        ldx #$15
        jsr record_test

        jsr cpu_test_mvn
        ldx #$16
        jsr record_test

        jsr cpu_test_mvp
        ldx #$17
        jsr record_test

        jsr cpu_test_rmw
        ldx #$18
        jsr record_test

        jsr cpu_test_bits
        ldx #$19
        jsr record_test

        jsr cpu_test_decimal16
        ldx #$1A
        jsr record_test

        jsr cpu_test_long_address
        ldx #$1B
        jsr record_test
        rts

; Native mode, 16-bit A/X/Y, transfers, XBA, and width restoration.
cpu_test_widths:
        php
        sei
        clc
        xce
        rep #$30
        .al
        .xl
        lda #$1234
        ldx #$BEEF
        ldy #$0FED
        pha
        plx
        cpx #$1234
        bne ctw_fail
        tya
        cmp #$0FED
        bne ctw_fail
        lda #$3412
        xba
        cmp #$1234
        bne ctw_fail
        lda #STATUS_PASS
        bra ctw_leave
ctw_fail:
        lda #STATUS_FAIL
ctw_leave:
        sta cpu_status_word
        sep #$30
        .as
        .xs
        sec
        xce
        plp
        lda cpu_status_word
        rts

; Relocate direct page to $0100 and prove an 8-bit DP operand follows D.
cpu_test_direct_page:
        lda $0134
        sta cpu_dp_backup
        php
        sei
        clc
        xce
        rep #$20
        .al
        tdc
        sta cpu_saved_d
        lda #$0100
        tcd
        sep #$20
        .as
        lda #$5A
        sta $0134
        lda $34
        cmp #$5A
        bne ctdp_fail
        lda #STATUS_PASS
        bra ctdp_save_status
ctdp_fail:
        lda #STATUS_FAIL
ctdp_save_status:
        sta cpu_status_byte
        rep #$20
        .al
        lda cpu_saved_d
        tcd
        sep #$20
        .as
        sec
        xce
        plp
        lda cpu_dp_backup
        sta $0134
        lda cpu_status_byte
        rts

; Native 16-bit stack, TCS/TSC and the always-16-bit PEA instruction.
cpu_test_stack:
        lda $1FEF
        sta cpu_stack_backup
        lda $1FF0
        sta cpu_stack_backup+1
        php
        sei
        clc
        xce
        rep #$30
        .al
        .xl
        tsc
        sta cpu_saved_s
        lda #$1FF0
        tcs
        tsc
        cmp #$1FF0
        bne cts_fail
        pea $A55A
        pla
        cmp #$A55A
        bne cts_fail
        lda #STATUS_PASS
        bra cts_leave
cts_fail:
        lda #STATUS_FAIL
cts_leave:
        and #$00FF
        sta cpu_status_word
        lda cpu_saved_s
        tcs
        sep #$30
        .as
        .xs
        sec
        xce
        plp
        lda cpu_stack_backup
        sta $1FEF
        lda cpu_stack_backup+1
        sta $1FF0
        lda cpu_status_word
        rts

cpu_test_jsl:
        stz cpu_jsl_marker
        jsl cpu_far_sub
        lda cpu_jsl_marker
        cmp #$A5
        bne ctj_fail
        lda #STATUS_PASS
        rts
ctj_fail:
        lda #STATUS_FAIL
        rts

cpu_far_sub:
        lda #$A5
        sta cpu_jsl_marker
        rtl

cpu_test_mvn:
        ldx #31
ctmvn_init:
        txa
        eor #$A5
        sta cpu_block_src,x
        stz cpu_block_dst,x
        dex
        bpl ctmvn_init
        php
        sei
        clc
        xce
        rep #$30
        .al
        .xl
        lda #31
        ldx #cpu_block_src
        ldy #cpu_block_dst
        mvn $00,$00
        sep #$30
        .as
        .xs
        sec
        xce
        plp
        ldx #31
ctmvn_verify:
        txa
        eor #$A5
        cmp cpu_block_dst,x
        bne ctmvn_fail
        dex
        bpl ctmvn_verify
        lda #STATUS_PASS
        rts
ctmvn_fail:
        lda #STATUS_FAIL
        rts

cpu_test_mvp:
        ldx #31
ctmvp_init:
        txa
        eor #$3C
        sta cpu_block_src,x
        stz cpu_block_dst,x
        dex
        bpl ctmvp_init
        php
        sei
        clc
        xce
        rep #$30
        .al
        .xl
        lda #31
        ldx #cpu_block_src+31
        ldy #cpu_block_dst+31
        mvp $00,$00
        sep #$30
        .as
        .xs
        sec
        xce
        plp
        ldx #31
ctmvp_verify:
        txa
        eor #$3C
        cmp cpu_block_dst,x
        bne ctmvp_fail
        dex
        bpl ctmvp_verify
        lda #STATUS_PASS
        rts
ctmvp_fail:
        lda #STATUS_FAIL
        rts

; Recreate the Mario loader's dangerous geometry: code in $02xx, its bit
; buffer in direct page, and output beginning at $0801. Run it repeatedly so
; a cache/prefetch handoff cannot hide behind one favorable entry phase.
cpu_test_rmw:
        php
        sei
        ldx #cpu_rmw_kernel_end-cpu_rmw_kernel-1
ctr_save_kernel:
        lda $0260,x
        sta cpu_rmw_backup,x
        lda cpu_rmw_kernel,x
        sta $0260,x
        dex
        bpl ctr_save_kernel

        ldx #6
ctr_save_zp:
        lda $F9,x
        sta cpu_rmw_zp_backup,x
        dex
        bpl ctr_save_zp
        lda $0801
        sta cpu_rmw_out_backup
        lda $0802
        sta cpu_rmw_out_backup+1

        lda #<$0801
        sta $F9
        lda #>$0801
        sta $FA
        lda #$08
        sta $FC
        lda #$0F
        sta $FE
        lda #$E9
        sta $FF

        lda #64
        sta cpu_rmw_runs
ctr_run:
        ldy #0
        jsr $0260
        lda $0801
        cmp #$96
        bne ctr_fail_1
        lda $0802
        cmp #$69
        bne ctr_fail_2
        lda $FC
        cmp #$08
        bne ctr_neighbor_fail
        lda $FE
        cmp #$0F
        bne ctr_neighbor_fail
        lda $FF
        cmp #$E9
        bne ctr_neighbor_fail
        dec cpu_rmw_runs
        bne ctr_run
        lda #STATUS_PASS
        bra ctr_restore
ctr_fail_1:
        sta test_actual
        lda #$96
        sta test_expect
        lda #<$0801
        sta test_address
        lda #>$0801
        sta test_address+1
        lda #STATUS_FAIL
        bra ctr_restore
ctr_fail_2:
        sta test_actual
        lda #$69
        sta test_expect
        lda #<$0802
        sta test_address
        lda #>$0802
        sta test_address+1
        lda #STATUS_FAIL
        bra ctr_restore
ctr_neighbor_fail:
        sta test_actual
        lda #STATUS_FAIL
        bra ctr_restore
ctr_restore:
        sta cpu_status_byte
        lda cpu_rmw_out_backup
        sta $0801
        lda cpu_rmw_out_backup+1
        sta $0802
        ldx #6
ctr_restore_zp:
        lda cpu_rmw_zp_backup,x
        sta $F9,x
        dex
        bpl ctr_restore_zp
        ldx #cpu_rmw_kernel_end-cpu_rmw_kernel-1
ctr_restore_kernel:
        lda cpu_rmw_backup,x
        sta $0260,x
        dex
        bpl ctr_restore_kernel
        plp
        lda cpu_status_byte
        rts

; This byte image executes at $0260. It shifts two complete bit buffers and
; stores the reconstructed bytes through an indirect pointer, matching the
; operation that first diverges in Mario.
cpu_rmw_kernel:
        .byte $A9,$96,$85,$FD,$18,$A9,$00
        .byte $06,$FD,$2A,$06,$FD,$2A,$06,$FD,$2A,$06,$FD,$2A
        .byte $06,$FD,$2A,$06,$FD,$2A,$06,$FD,$2A,$06,$FD,$2A
        .byte $91,$F9,$C8
        .byte $A9,$69,$85,$FD,$18,$A9,$00
        .byte $06,$FD,$2A,$06,$FD,$2A,$06,$FD,$2A,$06,$FD,$2A
        .byte $06,$FD,$2A,$06,$FD,$2A,$06,$FD,$2A,$06,$FD,$2A
        .byte $91,$F9,$60
cpu_rmw_kernel_end:

; TSB/TRB/STZ and their required memory/Z-flag behavior.
cpu_test_bits:
        lda #$55
        sta cpu_bits_byte
        lda #$0F
        tsb cpu_bits_byte
        lda cpu_bits_byte
        cmp #$5F
        bne ctb_fail
        lda #$03
        trb cpu_bits_byte
        lda cpu_bits_byte
        cmp #$5C
        bne ctb_fail
        stz cpu_bits_byte
        lda cpu_bits_byte
        bne ctb_fail
        lda #STATUS_PASS
        rts
ctb_fail:
        lda #STATUS_FAIL
        rts

cpu_test_decimal16:
        jsr clear_test_detail
        php
        sei
        clc
        xce
        rep #$20
        .al
        sed
        lda #$4999
        clc
        adc #$5001
        sta cpu_decimal_actual
        bcc ctd16_adc_carry_fail
        cmp #$0000
        bne ctd16_adc_value_fail
        lda #$1000
        sec
        sbc #$0001
        sta cpu_decimal_actual
        cmp #$0999
        bne ctd16_sbc_value_fail
        lda #STATUS_PASS
        bra ctd16_leave
ctd16_adc_value_fail:
        lda #$0000
        sta cpu_decimal_expect
        lda #$0001
        sta cpu_decimal_stage
        bra ctd16_fail
ctd16_adc_carry_fail:
        lda #$0001
        sta cpu_decimal_expect
        stz cpu_decimal_actual
        lda #$0002
        sta cpu_decimal_stage
        bra ctd16_fail
ctd16_sbc_value_fail:
        lda #$0999
        sta cpu_decimal_expect
        lda #$0003
        sta cpu_decimal_stage
ctd16_fail:
        lda #STATUS_FAIL
ctd16_leave:
        and #$00FF
        sta cpu_status_word
        cld
        sep #$20
        .as
        lda cpu_status_word
        cmp #STATUS_FAIL
        bne ctd16_restore_mode
        lda cpu_decimal_expect
        cmp cpu_decimal_actual
        bne ctd16_detail_low
        lda cpu_decimal_expect+1
        sta test_expect
        lda cpu_decimal_actual+1
        sta test_actual
        bra ctd16_detail_stage
ctd16_detail_low:
        sta test_expect
        lda cpu_decimal_actual
        sta test_actual
ctd16_detail_stage:
        lda cpu_decimal_stage
        sta test_address
ctd16_restore_mode:
        sec
        xce
        plp
        lda cpu_status_word
        rts

; Long load/store to the first allocated SuperRAM page.
cpu_test_long_address:
        lda sr_bank
        cmp #2
        bcc ctla_skip
        sta ctla_read+3
        sta ctla_write+3
        sta ctla_check+3
        sta ctla_restore+3
        lda sr_page
        sta ctla_read+2
        sta ctla_write+2
        sta ctla_check+2
        sta ctla_restore+2
ctla_read:
        lda $020055
        sta cpu_long_backup
        lda #$A6
ctla_write:
        sta $020055
ctla_check:
        lda $020055
        sta test_actual
        cmp #$A6
        bne ctla_fail
        lda #STATUS_PASS
        bra ctla_put_back
ctla_fail:
        lda #$A6
        sta test_expect
        lda #$55
        sta test_address
        lda sr_page
        sta test_address+1
        lda sr_bank
        sta test_address+2
        lda #STATUS_FAIL
ctla_put_back:
        sta cpu_status_byte
        lda cpu_long_backup
ctla_restore:
        sta $020055
        lda cpu_status_byte
        rts
ctla_skip:
        lda #STATUS_SKIP
        rts

msg_cpu_ext:
        .text 13,"65816 EXTENDED RESULTS",13,0

cpu_status_byte:    .byte 0
cpu_status_word:    .word 0
cpu_saved_d:        .word 0
cpu_saved_s:        .word 0
cpu_dp_backup:      .byte 0
cpu_stack_backup:   .fill 2, 0
cpu_jsl_marker:     .byte 0
cpu_bits_byte:      .byte 0
cpu_decimal_actual: .word 0
cpu_decimal_expect: .word 0
cpu_decimal_stage:  .word 0
cpu_long_backup:    .byte 0
cpu_rmw_runs:       .byte 0
cpu_rmw_out_backup: .fill 2, 0
cpu_rmw_zp_backup:  .fill 7, 0
cpu_rmw_backup:     .fill cpu_rmw_kernel_end-cpu_rmw_kernel, 0
cpu_block_src:      .fill 32, 0
cpu_block_dst:      .fill 32, 0
