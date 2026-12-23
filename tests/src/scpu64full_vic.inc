; ======================================================================
; Extended VIC-II modes, raster, sprite, mirroring, and VSP tests
; Codes $41-$5F
; ======================================================================

test_vic_extended:
        lda #<msg_vic_ext
        ldy #>msg_vic_ext
        jsr puts

        jsr vic_test_all_color_ram
        ldx #$41
        jsr record_test

        jsr vic_test_raster_counter
        ldx #$42
        jsr record_test

        jsr vic_test_mode_registers
        ldx #$43
        jsr record_test

        jsr vic_test_sprite_registers
        ldx #$44
        jsr record_test

        jsr vic_test_all_sprite_fetch
        ldx #$45
        jsr record_test

        jsr vic_test_under_io_fetch
        ldx #$46
        jsr record_test

        jsr vic_test_badline_delta
        ldx #$47
        jsr record_test

        jsr vic_test_optimization_map
        ldx #$48
        jsr record_test
        rts

; Every physical Color RAM location, every possible nibble, restored byte by
; byte. Upper read bits are intentionally ignored because only four bits exist.
vic_test_all_color_ram:
        jsr clear_test_detail
        php
        sei
        lda $00
        sta vic_port_ddr_save
        ora #$07
        sta $00
        lda $01
        sta vic_port_save
        and #$F8
        ora #$07
        sta $01
        stz PTRLO
        lda #$D8
        sta PTRHI
        lda #4
        sta vic_pages_left
vtacr_page:
        ldy #0
vtacr_byte:
        lda (PTRLO),y
        and #$0F
        sta vic_byte_backup
        ldx #0
vtacr_pattern:
        txa
        sta (PTRLO),y
        lda (PTRLO),y
        and #$0F
        sta vic_actual
        txa
        cmp vic_actual
        bne vtacr_fail
        inx
        cpx #16
        bne vtacr_pattern
        lda vic_byte_backup
        sta (PTRLO),y
        iny
        bne vtacr_byte
        inc PTRHI
        dec vic_pages_left
        bne vtacr_page
        lda #STATUS_PASS
        bra vtacr_leave
vtacr_fail:
        stx test_expect
        lda vic_actual
        sta test_actual
        tya
        sta test_address
        lda PTRHI
        sta test_address+1
        stz test_address+2
        lda vic_byte_backup
        sta (PTRLO),y
        lda #STATUS_FAIL
vtacr_leave:
        sta vic_status
        lda vic_port_save
        sta $01
        lda vic_port_ddr_save
        sta $00
        plp
        lda vic_status
        rts

; Observe many raster transitions and both states of raster bit 8. This works
; on PAL and NTSC and stores the saturating transition count for comparison.
vic_test_raster_counter:
        jsr clear_test_detail
        php
        sei
        lda D012
        sta vic_raster_last
        stz vic_raster_flags
        stz vic_raster_changes
        ldy #$20
vtrc_outer:
        ldx #0
vtrc_inner:
        lda D012
        cmp vic_raster_last
        beq vtrc_same
        sta vic_raster_last
        lda vic_raster_changes
        cmp #$FF
        beq vtrc_same
        inc vic_raster_changes
vtrc_same:
        lda D011
        and #$80
        beq vtrc_low
        lda vic_raster_flags
        ora #$01
        sta vic_raster_flags
        bra vtrc_next
vtrc_low:
        lda vic_raster_flags
        ora #$02
        sta vic_raster_flags
vtrc_next:
        dex
        bne vtrc_inner
        dey
        bne vtrc_outer
        plp
        lda vic_raster_changes
        sta XR_RAW+$30
        lda vic_raster_flags
        sta XR_RAW+$31
        cmp #$03
        bne vtrc_fail
        lda vic_raster_changes
        cmp #64
        bcc vtrc_fail
        lda #STATUS_PASS
        rts
vtrc_fail:
        lda #$03
        sta test_expect
        lda vic_raster_flags
        sta test_actual
        lda #$12
        sta test_address
        lda #$D0
        sta test_address+1
        stz test_address+2
        lda #STATUS_FAIL
        rts

; All eight legal/illegal combinations of ECM/BMM/MCM must reach the real VIC
; register file and read back. The picture is judged separately in the gallery.
vic_test_mode_registers:
        jsr clear_test_detail
        php
        sei
vtmr_wait_low:
        lda D011
        bmi vtmr_wait_low
        sta vic_d011_save
        lda D016
        sta vic_d016_save
        lda D018
        sta vic_d018_save
        ldx #0
vtmr_loop:
        txa
        and #$06
        asl
        asl
        asl
        asl
        sta vic_mode_d011
        lda vic_d011_save
        and #$9F
        ora vic_mode_d011
        sta D011
        txa
        and #$01
        beq vtmr_hires
        lda #$10
        bra vtmr_set_x
vtmr_hires:
        lda #0
vtmr_set_x:
        sta vic_mode_d016
        lda vic_d016_save
        and #$EF
        ora vic_mode_d016
        sta D016
        lda D011
        and #$60
        cmp vic_mode_d011
        bne vtmr_fail_11
        lda D016
        and #$10
        cmp vic_mode_d016
        bne vtmr_fail_16
        inx
        cpx #8
        bne vtmr_loop
        lda #STATUS_PASS
        bra vtmr_restore
vtmr_fail_11:
        sta test_actual
        lda vic_mode_d011
        sta test_expect
        lda #$11
        bra vtmr_fail_common
vtmr_fail_16:
        sta test_actual
        lda vic_mode_d016
        sta test_expect
        lda #$16
vtmr_fail_common:
        sta test_address
        lda #$D0
        sta test_address+1
        stz test_address+2
        lda #STATUS_FAIL
vtmr_restore:
        sta vic_status
        lda vic_d011_save
        sta D011
        lda vic_d016_save
        sta D016
        lda vic_d018_save
        sta D018
        plp
        lda vic_status
        rts

; Sprite X-MSB, enables, expansion, priority and multicolor are independent
; physical registers. Test complementary patterns and restore them all.
vic_test_sprite_registers:
        php
        sei
        ldx #0
vtsr_save:
        lda sprite_control_regs,x
        sta PTRLO
        lda #$D0
        sta PTRHI
        lda (PTRLO)
        sta vic_sprite_ctrl_save,x
        inx
        cpx #6
        bne vtsr_save
        ldx #0
vtsr_write:
        lda sprite_control_regs,x
        sta PTRLO
        lda #$D0
        sta PTRHI
        lda #$A5
        sta (PTRLO)
        lda (PTRLO)
        cmp #$A5
        bne vtsr_fail
        lda #$5A
        sta (PTRLO)
        lda (PTRLO)
        cmp #$5A
        bne vtsr_fail
        inx
        cpx #6
        bne vtsr_write
        lda #STATUS_PASS
        bra vtsr_restore
vtsr_fail:
        sta test_actual
        lda #$5A
        sta test_expect
        lda sprite_control_regs,x
        sta test_address
        lda #$D0
        sta test_address+1
        stz test_address+2
        lda #STATUS_FAIL
vtsr_restore:
        sta vic_status
        ldx #0
vtsr_restore_loop:
        lda sprite_control_regs,x
        sta PTRLO
        lda #$D0
        sta PTRHI
        lda vic_sprite_ctrl_save,x
        sta (PTRLO)
        inx
        cpx #6
        bne vtsr_restore_loop
        plp
        lda vic_status
        rts

; Save the VIC/CIA state shared by automated sprite tests.
vic_save_sprite_state:
        lda CIA2_PA
        sta vic_cia2_pa_save
        lda CIA2_DDRA
        sta vic_cia2_ddra_save
        lda D010
        sta vic_d010_save
        lda D015
        sta vic_d015_save
        lda D017
        sta vic_d017_save
        lda D018
        sta vic_d018_save
        lda D01B
        sta vic_d01b_save
        lda D01C
        sta vic_d01c_save
        lda D01D
        sta vic_d01d_save
        ldx #15
vsss_pos:
        lda D000,x
        sta vic_position_save,x
        dex
        bpl vsss_pos
        ldx #7
vsss_color:
        lda D027,x
        sta vic_color_save,x
        dex
        bpl vsss_color
        rts

vic_restore_sprite_state:
        stz D015
        lda vic_cia2_pa_save
        sta CIA2_PA
        lda vic_d010_save
        sta D010
        lda vic_d017_save
        sta D017
        lda vic_d018_save
        sta D018
        lda vic_d01b_save
        sta D01B
        lda vic_d01c_save
        sta D01C
        lda vic_d01d_save
        sta D01D
        ldx #15
vrss_pos:
        lda vic_position_save,x
        sta D000,x
        dex
        bpl vrss_pos
        ldx #7
vrss_color:
        lda vic_color_save,x
        sta D027,x
        dex
        bpl vrss_color
        lda vic_d015_save
        sta D015
        lda vic_cia2_ddra_save
        sta CIA2_DDRA
        lda D01E
        lda D01F
        rts

vic_wait_frame:
vwf_not_target:
        ; Line $F0 exists exactly once on PAL and NTSC. Using it avoids the
        ; split-register race at raster 0/256, where D011 and D012 can be
        ; sampled on opposite sides of the transition.
        lda D012
        cmp #$F0
        bne vwf_not_target
vwf_target:
        lda D012
        cmp #$F0
        beq vwf_target
        rts

; Eight sprites share one nonzero data block and overlap. D01E must return all
; eight bits once and then clear to zero on the immediate second read.
vic_test_all_sprite_fetch:
        jsr clear_test_detail
        php
        sei
        jsr vic_save_sprite_state
        ldx #63
vitas_save_data:
        lda $0800,x
        sta vic_sprite_data_save,x
        dex
        bpl vitas_save_data
        ldx #7
vitas_save_ptr:
        lda $07F8,x
        sta vic_pointer_save,x
        dex
        bpl vitas_save_ptr
        lda CIA2_DDRA
        ora #$03
        sta CIA2_DDRA
        lda #0
        jsr select_vic_bank
        lda D018
        and #$0F
        ora #$10
        sta D018
        ldx #62
        lda #$FF
vitas_fill:
        sta $0800,x
        dex
        bpl vitas_fill
        ldx #7
vitas_setup:
        lda #$20
        sta $07F8,x
        txa
        asl
        tay
        lda #120
        sta D000,y
        lda #100
        sta D001,y
        txa
        clc
        adc #1
        sta D027,x
        dex
        bpl vitas_setup
        stz D010
        stz D017
        stz D01B
        stz D01C
        stz D01D
        lda D01E
        lda #$FF
        sta D015
        jsr vic_wait_frame
        jsr vic_wait_frame
        lda D01E
        sta vic_collision_first
        lda D01E
        sta vic_collision_second
        stz D015
        lda vic_collision_first
        cmp #$FF
        bne vitas_fail
        lda vic_collision_second
        bne vitas_fail
        lda #STATUS_PASS
        bra vitas_restore
vitas_fail:
        sta test_actual
        lda #$FF
        sta test_expect
        lda #$1E
        sta test_address
        lda #$D0
        sta test_address+1
        stz test_address+2
        lda #STATUS_FAIL
vitas_restore:
        sta vic_status
        ldx #63
vitas_restore_data:
        lda vic_sprite_data_save,x
        sta $0800,x
        dex
        bpl vitas_restore_data
        ldx #7
vitas_restore_ptr:
        lda vic_pointer_save,x
        sta $07F8,x
        dex
        bpl vitas_restore_ptr
        jsr vic_restore_sprite_state
        plp
        lda vic_status
        rts

; Put sprite data in RAM hidden under VIC registers ($D000) while the VIC uses
; bank 3. This is a direct end-to-end test of the C64 under-I/O mirror path.
vic_test_under_io_fetch:
        jsr clear_test_detail
        php
        sei
        jsr vic_save_sprite_state
        lda $00
        sta vic_port_ddr_save
        ora #$07
        sta $00
        lda $01
        sta vic_port_save
        and #$F8
        sta $01
        ldx #63
vtuif_save_data:
        lda $D000,x
        sta vic_sprite_data_save,x
        lda #$FF
        sta $D000,x
        dex
        bpl vtuif_save_data
        lda vic_port_save
        and #$F8
        ora #$07
        sta $01
        lda $C7F8
        sta vic_pointer_save
        lda $C7F9
        sta vic_pointer_save+1
        lda CIA2_DDRA
        ora #$03
        sta CIA2_DDRA
        lda #3
        jsr select_vic_bank
        lda D018
        and #$0F
        ora #$10
        sta D018
        lda #$40
        sta $C7F8
        sta $C7F9
        lda #120
        sta D000
        sta D002
        lda #100
        sta D001
        sta D003
        stz D010
        stz D017
        stz D01B
        stz D01C
        stz D01D
        lda D01E
        lda #$03
        sta D015
        jsr vic_wait_frame
        jsr vic_wait_frame
        lda D01E
        and #$03
        sta vic_collision_first
        stz D015
        cmp #$03
        bne vtuif_fail
        lda #STATUS_PASS
        bra vtuif_restore
vtuif_fail:
        sta test_actual
        lda #$03
        sta test_expect
        stz test_address
        lda #$D0
        sta test_address+1
        stz test_address+2
        lda #STATUS_FAIL
vtuif_restore:
        sta vic_status
        lda vic_pointer_save
        sta $C7F8
        lda vic_pointer_save+1
        sta $C7F9
        lda vic_port_save
        and #$F8
        sta $01
        ldx #63
vtuif_restore_data:
        lda vic_sprite_data_save,x
        sta $D000,x
        dex
        bpl vtuif_restore_data
        lda vic_port_save
        sta $01
        lda vic_port_ddr_save
        sta $00
        jsr vic_restore_sprite_state
        plp
        lda vic_status
        rts

; Reuse the cycle-positioned benchmark pair and preserve both raw values.
; A real badline must take longer than the otherwise-identical border run.
vic_test_badline_delta:
        jsr bench_badline
        lda ticks_lo
        sta vic_badline_ticks
        lda ticks_hi
        sta vic_badline_ticks+1
        jsr bench_border
        lda qualification_pass
        beq vtbd_turbo
        ldx #$44
        bra vtbd_store
vtbd_turbo:
        ldx #$40
vtbd_store:
        lda vic_badline_ticks
        sta XR_RAW,x
        lda vic_badline_ticks+1
        sta XR_RAW+1,x
        lda ticks_lo
        sta XR_RAW+2,x
        lda ticks_hi
        sta XR_RAW+3,x
        lda vic_badline_ticks+1
        cmp ticks_hi
        bcc vtbd_fail
        bne vtbd_pass
        lda vic_badline_ticks
        cmp ticks_lo
        beq vtbd_fail
        bcc vtbd_fail
vtbd_pass:
        lda #STATUS_PASS
        rts
vtbd_fail:
        lda ticks_lo
        sta test_actual
        lda vic_badline_ticks
        sta test_expect
        lda #STATUS_FAIL
        rts

; Verify the actual host-RAM visibility generated by all sixteen optimization
; selectors. Two overlapping sprites are the oracle: physical zero means no
; collision; physical $FF means the tested write reached the real VIC.
vic_test_optimization_map:
        jsr clear_test_detail
        php
        sei
        jsr vic_save_sprite_state
        lda SCPU_OPT
        sta vic_optim_save
        stz vic_opt_selector
vtom_selector:
        stz vic_opt_target
vtom_target:
        jsr vic_opt_prepare_target
        jsr vic_opt_set_mirror_all
        lda #0
        jsr vic_opt_fill_target
        ldx vic_opt_selector
        lda optim_values,x
        jsr vic_opt_set_value
        lda #$FF
        jsr vic_opt_fill_target

        lda D01E
        lda #$03
        sta D015
        jsr vic_wait_frame
        jsr vic_wait_frame
        stz D015
        lda D01E
        and #$03
        cmp #$03
        beq vtom_saw_data
        lda #0
        bra vtom_have_observed
vtom_saw_data:
        lda #1
vtom_have_observed:
        sta vic_opt_observed
        ldx vic_opt_selector
        lda vic_opt_expected_masks,x
        ldx vic_opt_target
vtom_shift:
        cpx #0
        beq vtom_masked
        lsr
        dex
        bra vtom_shift
vtom_masked:
        and #1
        cmp vic_opt_observed
        bne vtom_fail

        jsr vic_opt_restore_target
        inc vic_opt_target
        lda vic_opt_target
        cmp #6
        bne vtom_target
        inc vic_opt_selector
        lda vic_opt_selector
        cmp #16
        bne vtom_selector
        lda #STATUS_PASS
        bra vtom_leave

vtom_fail:
        sta test_expect
        lda vic_opt_observed
        sta test_actual
        ldx vic_opt_target
        lda vic_opt_selector
        sta test_address
        lda vic_opt_target_hi,x
        sta test_address+1
        stz test_address+2
        jsr vic_opt_restore_target
        lda #STATUS_FAIL
vtom_leave:
        sta vic_status
        stz SCPU_HW_ENABLE
        lda vic_optim_save
        sta SCPU_OPT
        stz SCPU_HW_DISABLE
        jsr vic_restore_sprite_state
        plp
        lda vic_status
        rts

vic_opt_set_mirror_all:
        lda #$C0
vic_opt_set_value:
        sta vic_opt_value
        stz SCPU_HW_ENABLE
        lda vic_opt_value
        sta SCPU_OPT
        stz SCPU_HW_DISABLE
        rts

; Save target bytes/pointers, select its VIC bank, and install two pointers
; while mirror-all is active so only sprite data is under test.
vic_opt_prepare_target:
        jsr vic_opt_set_mirror_all
        ldx vic_opt_target
        lda vic_opt_target_hi,x
        sta PTRHI
        stz PTRLO
        ldy #63
vopt_save_data:
        lda (PTRLO),y
        sta vic_opt_data_save,y
        dey
        bpl vopt_save_data
        lda vic_opt_pointer_hi,x
        sta vic_opt_ptr_load_0+2
        sta vic_opt_ptr_load_1+2
        sta vic_opt_ptr_store_0+2
        sta vic_opt_ptr_store_1+2
        lda vic_opt_pointer_lo,x
        sta vic_opt_ptr_load_0+1
        sta vic_opt_ptr_store_0+1
        inc a
        sta vic_opt_ptr_load_1+1
        sta vic_opt_ptr_store_1+1
vic_opt_ptr_load_0:
        lda $07F8
        sta vic_opt_ptr_save
vic_opt_ptr_load_1:
        lda $07F9
        sta vic_opt_ptr_save+1
        ldx vic_opt_target
        lda vic_opt_pointer_value,x
vic_opt_ptr_store_0:
        sta $07F8
vic_opt_ptr_store_1:
        sta $07F9
        lda CIA2_DDRA
        ora #$03
        sta CIA2_DDRA
        lda vic_opt_bank,x
        jsr select_vic_bank
        lda vic_opt_screen_nibble,x
        sta D018
        lda #120
        sta D000
        sta D002
        lda #100
        sta D001
        sta D003
        stz D010
        stz D017
        stz D01B
        stz D01C
        stz D01D
        rts

; A fills the selected 64-byte logical target.
vic_opt_fill_target:
        sta vic_opt_value
        ldx vic_opt_target
        lda vic_opt_target_hi,x
        sta PTRHI
        stz PTRLO
        ldy #63
        lda vic_opt_value
voft_loop:
        sta (PTRLO),y
        dey
        bpl voft_loop
        rts

vic_opt_restore_target:
        jsr vic_opt_set_mirror_all
        ldx vic_opt_target
        lda vic_opt_target_hi,x
        sta PTRHI
        stz PTRLO
        ldy #63
vort_data:
        lda vic_opt_data_save,y
        sta (PTRLO),y
        dey
        bpl vort_data
        lda vic_opt_pointer_hi,x
        sta vic_opt_ptr_restore_0+2
        sta vic_opt_ptr_restore_1+2
        lda vic_opt_pointer_lo,x
        sta vic_opt_ptr_restore_0+1
        inc a
        sta vic_opt_ptr_restore_1+1
        lda vic_opt_ptr_save
vic_opt_ptr_restore_0:
        sta $07F8
        lda vic_opt_ptr_save+1
vic_opt_ptr_restore_1:
        sta $07F9
        rts

msg_vic_ext:
        .text 13,"VIC/COLOR/OPT RESULTS",13,0

sprite_control_regs:
        .byte $10,$15,$17,$1B,$1C,$1D
vic_opt_target_hi:
        ; Bank 1 uses $7000 rather than $4800 because this test image spans
        ; $2000-$5FFF. It is the same optimization region and VIC bank.
        .byte $01,$04,$08,$70,$88,$C8
vic_opt_bank:
        .byte $00,$00,$00,$01,$02,$03
vic_opt_pointer_lo:
        .byte $F8,$F8,$F8,$F8,$F8,$F8
vic_opt_pointer_hi:
        .byte $0B,$0B,$07,$6B,$87,$C7
vic_opt_pointer_value:
        .byte $04,$10,$20,$C0,$20,$20
vic_opt_screen_nibble:
        .byte $20,$20,$10,$A0,$10,$10
vic_opt_expected_masks:
        .byte $10,$10,$07,$06,$08,$08,$20,$20
        .byte $02,$02,$00,$00,$3F,$3E,$3F,$3E

vic_status:             .byte 0
vic_actual:             .byte 0
vic_byte_backup:        .byte 0
vic_pages_left:         .byte 0
vic_raster_last:        .byte 0
vic_raster_flags:       .byte 0
vic_raster_changes:     .byte 0
vic_mode_d011:          .byte 0
vic_mode_d016:          .byte 0
vic_d010_save:          .byte 0
vic_d011_save:          .byte 0
vic_d015_save:          .byte 0
vic_d016_save:          .byte 0
vic_d017_save:          .byte 0
vic_d018_save:          .byte 0
vic_d01b_save:          .byte 0
vic_d01c_save:          .byte 0
vic_d01d_save:          .byte 0
vic_sprite_ctrl_save:   .fill 6,0
vic_position_save:      .fill 16,0
vic_color_save:         .fill 8,0
vic_cia2_pa_save:       .byte 0
vic_cia2_ddra_save:     .byte 0
vic_port_save:          .byte 0
vic_port_ddr_save:      .byte 0
vic_collision_first:    .byte 0
vic_collision_second:   .byte 0
vic_badline_ticks:      .fill 2,0
vic_pointer_save:       .fill 8,0
vic_sprite_data_save:   .fill 64,0
vic_optim_save:         .byte 0
vic_opt_selector:       .byte 0
vic_opt_target:         .byte 0
vic_opt_observed:       .byte 0
vic_opt_value:          .byte 0
vic_opt_ptr_save:       .fill 2,0
vic_opt_data_save:      .fill 64,0

test_vic_visual_gallery:
        jsr page_break
        lda #<msg_visual_intro
        ldy #>msg_visual_intro
        jsr puts
        jsr wait_fresh_key

        php
        sei
        jsr vic_visual_save_state
        jsr vic_visual_prepare_memory
        plp

        lda #0
        jsr vic_visual_text_pattern
        lda #$1B
        sta D011
        lda #$08
        sta D016
        lda #$12
        sta D018
        lda #<visual_label_52
        ldy #>visual_label_52
        jsr vic_visual_label
        jsr visual_wait_rating
        sta visual_results+0

        lda #1
        jsr vic_visual_text_pattern
        lda #$1B
        sta D011
        lda #$18
        sta D016
        lda #$12
        sta D018
        lda #<visual_label_53
        ldy #>visual_label_53
        jsr vic_visual_label
        jsr visual_wait_rating
        sta visual_results+1

        lda #2
        jsr vic_visual_text_pattern
        lda #$5B
        sta D011
        lda #$08
        sta D016
        lda #$12
        sta D018
        lda #<visual_label_54
        ldy #>visual_label_54
        jsr vic_visual_label
        jsr visual_wait_rating
        sta visual_results+2

        lda #0
        jsr vic_visual_bitmap_pattern
        lda #<visual_label_55
        ldy #>visual_label_55
        jsr vic_visual_label
        jsr vic_visual_render_bitmap_label
        lda #$3B
        sta D011
        lda #$08
        sta D016
        lda #$18
        sta D018
        jsr visual_wait_rating
        sta visual_results+3

        lda #1
        jsr vic_visual_bitmap_pattern
        lda #<visual_label_56
        ldy #>visual_label_56
        jsr vic_visual_label
        jsr vic_visual_render_bitmap_label
        lda #$3B
        sta D011
        lda #$18
        sta D016
        lda #$18
        sta D018
        jsr visual_wait_rating
        sta visual_results+4

        ; Show the identifier before selecting the intentionally blank/odd
        ; ECM+BMM+MCM combination.
        lda #0
        jsr vic_visual_text_pattern
        lda #$1B
        sta D011
        lda #$08
        sta D016
        lda #$12
        sta D018
        lda #<visual_label_57_pre
        ldy #>visual_label_57_pre
        jsr vic_visual_label
        jsr wait_fresh_key
        lda #$7B
        sta D011
        lda #$18
        sta D016
        jsr visual_wait_rating
        sta visual_results+5

        php
        sei
        jsr vic_visual_restore_state
        plp
        lda #147
        jsr CHROUT
        stz line_count
        lda #<msg_visual_results
        ldy #>msg_visual_results
        jsr puts
        ldx #0
vvgr_record:
        lda visual_results,x
        phx
        pha
        txa
        clc
        adc #$52
        tax
        pla
        jsr record_test
        plx
        inx
        cpx #6
        bne vvgr_record
        rts

test_sprite_visual_gallery:
        jsr page_break
        lda #<msg_sprite_visual
        ldy #>msg_sprite_visual
        jsr puts
        jsr wait_fresh_key
        php
        sei
        jsr vic_visual_save_state
        jsr vic_visual_prepare_memory
        lda #0
        jsr vic_visual_text_pattern
        lda #$1B
        sta D011
        lda #$08
        sta D016
        lda #$12
        sta D018
        jsr vic_visual_prepare_sprites
        plp

        jsr vic_visual_sprite_row
        lda #<visual_label_58
        ldy #>visual_label_58
        jsr vic_visual_label
        jsr visual_wait_rating
        sta visual_results+6

        lda #$AA
        sta D017
        lda #$55
        sta D01D
        lda #$CC
        sta D01C
        lda #<visual_label_59
        ldy #>visual_label_59
        jsr vic_visual_label
        jsr visual_wait_rating
        sta visual_results+7

        lda #$AA
        sta D01B
        lda D01E
        lda D01F
        lda #120
        ldx #0
vvsp_overlap:
        sta D000,x
        inx
        inx
        cpx #16
        bne vvsp_overlap
        lda #120
        ldx #1
vvsp_overlap_y:
        sta D000,x
        inx
        inx
        cpx #17
        bne vvsp_overlap_y
        stz D010
        lda #<visual_label_5a
        ldy #>visual_label_5a
        jsr vic_visual_label
        jsr visual_wait_rating
        sta visual_results+8

        stz D01B
        stz D017
        stz D01C
        stz D01D
        jsr vic_visual_sprite_row
        lda #<visual_label_5b
        ldy #>visual_label_5b
        jsr vic_visual_label
        jsr vic_visual_multiplex_wait
        sta visual_results+9

        php
        sei
        jsr vic_visual_restore_state
        plp
        lda #147
        jsr CHROUT
        stz line_count
        lda #<msg_sprite_results
        ldy #>msg_sprite_results
        jsr puts
        ldx #0
vsvr_record:
        lda visual_results+6,x
        phx
        pha
        txa
        clc
        adc #$58
        tax
        pla
        jsr record_test
        plx
        inx
        cpx #4
        bne vsvr_record
        rts

test_vsp:
        jsr page_break
        lda #<msg_vsp_warning
        ldy #>msg_vsp_warning
        jsr puts
        jsr wait_fresh_key
        cmp #'V'
        beq tvsp_run
        cmp #'v'
        beq tvsp_run
        lda #STATUS_SKIP
        sta visual_results+10
        jmp tvsp_record
tvsp_run:
        jsr force_normal
        php
        sei
        jsr vic_visual_save_state
        jsr vic_visual_prepare_memory
        plp
        lda #0
        jsr vic_visual_text_pattern
        lda #<visual_label_5c
        ldy #>visual_label_5c
        jsr vic_visual_label
        lda #$1B
        sta D011
        lda #$08
        sta D016
        lda #$12
        sta D018
        lda #$58
        sta D020
        lda #$02
        sta vsp_frames_left+1
        lda #$58
        sta vsp_frames_left
tvsp_frame:
tvsp_wait_82:
        lda D012
        cmp #$82
        bne tvsp_wait_82
tvsp_wait_83:
        lda D012
        cmp #$82
        beq tvsp_wait_83
        ; Start with YSCROLL=3, suppress the natural $83 badline early, then
        ; recreate it around cycle 40. This is the bounded VSP operation.
        inc D011
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        dec D011
        jsr poll_key
        jsr visual_key_to_status
        bcs tvsp_rated
        lda vsp_frames_left
        bne tvsp_dec_low
        dec vsp_frames_left+1
tvsp_dec_low:
        dec vsp_frames_left
        lda vsp_frames_left
        ora vsp_frames_left+1
        bne tvsp_frame
        lda #STATUS_SKIP
tvsp_rated:
        sta visual_results+10
        php
        sei
        jsr vic_visual_restore_state
        plp
        jsr force_turbo
        lda #147
        jsr CHROUT
        stz line_count
tvsp_record:
        lda #1
        sta qualification_pass
        lda visual_results+10
        ldx #$5C
        jsr record_test
        stz qualification_pass
        rts

; Save the visible VIC state. The visual gallery deliberately uses RAM in
; $8400-$8FFF and $A000-$BFFF; run it only after automated memory tests.
vic_visual_save_state:
vvss_wait_low:
        lda D011
        bmi vvss_wait_low
        sta visual_d011_save
        lda D016
        sta visual_d016_save
        lda D018
        sta visual_d018_save
        lda D020
        sta visual_d020_save
        lda D021
        sta visual_d021_save
        lda D022
        sta visual_d022_save
        lda D023
        sta visual_d023_save
        lda D024
        sta visual_d024_save
        lda D025
        sta visual_d025_save
        lda D026
        sta visual_d026_save
        lda $00
        sta visual_ddr_save
        lda $01
        sta visual_port_save
        lda $F7
        sta visual_zp_save+0
        lda $F8
        sta visual_zp_save+1
        lda $F9
        sta visual_zp_save+2
        lda $FA
        sta visual_zp_save+3
        jsr vic_save_sprite_state
        stz D015
        rts

vic_visual_restore_state:
        stz D015
        lda visual_port_save
        and #$F8
        ora #$07
        sta $01
        jsr vic_restore_sprite_state
        lda visual_d011_save
        sta D011
        lda visual_d016_save
        sta D016
        lda visual_d018_save
        sta D018
        lda visual_d020_save
        sta D020
        lda visual_d021_save
        sta D021
        lda visual_d022_save
        sta D022
        lda visual_d023_save
        sta D023
        lda visual_d024_save
        sta D024
        lda visual_d025_save
        sta D025
        lda visual_d026_save
        sta D026
        lda visual_port_save
        sta $01
        lda visual_ddr_save
        sta $00
        lda visual_zp_save+0
        sta $F7
        lda visual_zp_save+1
        sta $F8
        lda visual_zp_save+2
        sta $F9
        lda visual_zp_save+3
        sta $FA
        rts

; Bank 2: screen $8400, copied character ROM $8800, bitmap $A000.
vic_visual_prepare_memory:
        lda visual_ddr_save
        ora #$07
        sta $00
        lda visual_port_save
        and #$F8
        ora #$03
        sta $01
        ldx #0
vvpm_char:
        lda $D000,x
        sta $8800,x
        lda $D100,x
        sta $8900,x
        lda $D200,x
        sta $8A00,x
        lda $D300,x
        sta $8B00,x
        lda $D400,x
        sta $8C00,x
        lda $D500,x
        sta $8D00,x
        lda $D600,x
        sta $8E00,x
        lda $D700,x
        sta $8F00,x
        inx
        bne vvpm_char
        lda visual_port_save
        and #$F8
        sta $01
        stz PTRLO
        lda #$A0
        sta PTRHI
        lda #$20
        sta visual_pages
vvpm_bitmap_page:
        ldy #0
vvpm_bitmap_byte:
        tya
        eor PTRHI
        rol
        eor #$A5
        sta (PTRLO),y
        iny
        bne vvpm_bitmap_byte
        inc PTRHI
        dec visual_pages
        bne vvpm_bitmap_page
        lda visual_port_save
        and #$F8
        ora #$07
        sta $01
        lda CIA2_DDRA
        ora #$03
        sta CIA2_DDRA
        lda #2
        jsr select_vic_bank
        lda #$06
        sta D020
        lda #$00
        sta D021
        lda #$02
        sta D022
        lda #$05
        sta D023
        rts

; A=0 standard, 1 multicolor, 2 ECM.
vic_visual_text_pattern:
        sta visual_mode
        ldx #0
vvftp_loop:
        txa
        and #$7F
        sta $8400,x
        eor #$3F
        sta $8500,x
        txa
        clc
        adc #$20
        and #$7F
        sta $8600,x
        eor #$55
        and #$7F
        sta $8700,x
        lda visual_mode
        cmp #2
        bne vvftp_color
        txa
        and #$3F
        sta $8400,x
        ora #$40
        sta $8500,x
        ora #$80
        sta $8600,x
        ora #$C0
        sta $8700,x
vvftp_color:
        txa
        and #$07
        sta visual_color
        lda visual_mode
        cmp #1
        bne vvftp_store_color
        lda visual_color
        ora #$08
        sta visual_color
vvftp_store_color:
        lda visual_color
        sta $D800,x
        eor #$07
        sta $D900,x
        eor #$03
        sta $DA00,x
        eor #$06
        sta $DB00,x
        inx
        bne vvftp_loop
        rts

; A=0 hires, A=1 multicolor. Bitmap bytes, screen colors, and Color RAM all
; vary independently across the full 25-row display.
vic_visual_bitmap_pattern:
        sta visual_mode
        php
        sei
        lda visual_port_save
        and #$F8
        sta $01
        stz PTRLO
        lda #$A0
        sta PTRHI
        lda #$20
        sta visual_pages
vvbp_page:
        ldy #0
vvbp_byte:
        tya
        eor PTRHI
        sta visual_pattern
        lda visual_mode
        beq vvbp_hires
        lda visual_pattern
        eor #$CC
        ror
        bra vvbp_store
vvbp_hires:
        lda visual_pattern
        eor #$AA
vvbp_store:
        sta (PTRLO),y
        iny
        bne vvbp_byte
        inc PTRHI
        dec visual_pages
        bne vvbp_page
        lda visual_port_save
        and #$F8
        ora #$07
        sta $01
        ldx #0
vvbp_screen:
        txa
        and #$0F
        sta visual_color
        asl
        asl
        asl
        asl
        ora visual_color
        sta $8400,x
        eor #$72
        sta $8500,x
        eor #$35
        sta $8600,x
        eor #$A7
        sta $8700,x
        txa
        and #$0F
        sta $D800,x
        eor #$05
        sta $D900,x
        eor #$0A
        sta $DA00,x
        eor #$03
        sta $DB00,x
        inx
        bne vvbp_screen
        plp
        rts

; Write an uppercase PETSCII label into the visual matrix as screen codes.
vic_visual_label:
        sta PTRLO
        sty PTRHI
        ldy #39
        lda #$20
vvl_clear:
        sta $8400,y
        dey
        bpl vvl_clear
        ldy #0
vvl_copy:
        lda (PTRLO),y
        beq vvl_done
        cmp #$40
        bcc vvl_store
        cmp #$60
        bcs vvl_store
        and #$3F
vvl_store:
        sta $8400,y
        iny
        cpy #40
        bne vvl_copy
vvl_done:
        rts

; Render the first screen row through the copied charset into bitmap row 0.
vic_visual_render_bitmap_label:
        php
        sei
        lda visual_port_save
        and #$F8
        sta $01
        stz visual_column
vvrbl_char:
        ldx visual_column
        lda $8400,x
        and #$7F
        asl
        asl
        asl
        sta $F7
        lda #$88
        adc #0
        sta $F8
        txa
        asl
        asl
        asl
        sta $F9
        lda #$A0
        adc #0
        sta $FA
        ldy #0
vvrbl_row:
        lda ($F7),y
        sta ($F9),y
        iny
        cpy #8
        bne vvrbl_row
        inc visual_column
        lda visual_column
        cmp #40
        bne vvrbl_char
        lda visual_port_save
        and #$F8
        ora #$07
        sta $01
        plp
        rts

visual_wait_rating:
vwr_wait:
        jsr wait_fresh_key
        jsr visual_key_to_status
        bcc vwr_wait
        rts
visual_key_to_status:
        cmp #'P'
        beq vktr_pass
        cmp #'p'
        beq vktr_pass
        cmp #'F'
        beq vktr_fail
        cmp #'f'
        beq vktr_fail
        cmp #'S'
        beq vktr_skip
        cmp #'s'
        beq vktr_skip
        clc
        rts
vktr_pass:
        lda #STATUS_PASS
        sec
        rts
vktr_fail:
        lda #STATUS_FAIL
        sec
        rts
vktr_skip:
        lda #STATUS_SKIP
        sec
        rts

vic_visual_prepare_sprites:
        php
        sei
        lda visual_port_save
        and #$F8
        sta $01
        ldx #0
vvps_data:
        txa
        and #$03
        beq vvps_solid
        txa
        eor #$AA
        bra vvps_store
vvps_solid:
        lda #$FF
vvps_store:
        sta $A000,x
        inx
        cpx #63
        bne vvps_data
        lda visual_port_save
        and #$F8
        ora #$07
        sta $01
        ldx #7
vvps_ptr:
        lda #$80
        sta $87F8,x
        txa
        clc
        adc #1
        sta D027,x
        dex
        bpl vvps_ptr
        lda #$FF
        sta D015
        stz D017
        stz D01B
        stz D01C
        stz D01D
        plp
        rts

vic_visual_sprite_row:
        ldx #0
vvsr_loop:
        txa
        asl
        tay
        txa
        asl
        asl
        asl
        asl
        asl
        clc
        adc #32
        sta D000,y
        lda #100
        sta D001,y
        inx
        cpx #8
        bne vvsr_loop
        lda #$80
        sta D010
        rts

; Reuse the eight physical sprites above and below the split each frame.
vic_visual_multiplex_wait:
vvmp_frame:
        lda #60
        ldx #1
vvmp_top_y:
        sta D000,x
        inx
        inx
        cpx #17
        bne vvmp_top_y
vvmp_wait_mid:
        lda D012
        cmp #130
        bne vvmp_wait_mid
        lda #190
        ldx #1
vvmp_bottom_y:
        sta D000,x
        inx
        inx
        cpx #17
        bne vvmp_bottom_y
        jsr poll_key
        jsr visual_key_to_status
        bcs vvmp_done
        jsr vic_wait_frame
        bra vvmp_frame
vvmp_done:
        rts

msg_visual_intro:
        .text "VIC VISUALS: P PASS/F FAIL/S SKIP",13
        .text "PRESS KEY TO START",13,0
msg_visual_results:
        .text "VISUAL GRAPHICS RESULTS",13,0
msg_sprite_visual:
        .text "SPRITES: P PASS/F FAIL/S SKIP",13
        .text "PRESS KEY TO START",13,0
msg_sprite_results:
        .text "VISUAL SPRITE RESULTS",13,0
msg_vsp_warning:
        .text "VSP: REAL VIC DRAM RISK",13
        .text "V RUN / OTHER SKIP",13,0

visual_label_52: .text "52 STANDARD TEXT   P/F/S",0
visual_label_53: .text "53 MULTICOLOR TEXT P/F/S",0
visual_label_54: .text "54 ECM TEXT        P/F/S",0
visual_label_55: .text "55 HIRES BITMAP    P/F/S",0
visual_label_56: .text "56 MULTI BITMAP    P/F/S",0
visual_label_57_pre: .text "NEXT 57 ILLEGAL MODE - PRESS KEY",0
visual_label_58: .text "58 ALL 8 SPRITES   P/F/S",0
visual_label_59: .text "59 EXPAND/MULTI    P/F/S",0
visual_label_5a: .text "5A PRIORITY/COLLIDE P/F/S",0
visual_label_5b: .text "5B RASTER MULTIPLEX P/F/S",0
visual_label_5c: .text "5C VSP SHIFT       P/F/S",0

visual_results:      .fill 11,STATUS_SKIP
visual_d011_save:    .byte 0
visual_d016_save:    .byte 0
visual_d018_save:    .byte 0
visual_d020_save:    .byte 0
visual_d021_save:    .byte 0
visual_d022_save:    .byte 0
visual_d023_save:    .byte 0
visual_d024_save:    .byte 0
visual_d025_save:    .byte 0
visual_d026_save:    .byte 0
visual_ddr_save:     .byte 0
visual_port_save:    .byte 0
visual_zp_save:      .fill 4,0
visual_pages:        .byte 0
visual_mode:         .byte 0
visual_color:        .byte 0
visual_pattern:      .byte 0
visual_column:       .byte 0
vsp_frames_left:     .fill 2,0
