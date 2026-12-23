; ======================================================================
; Extended SuperRAM tests, codes $31-$3F
; ======================================================================

test_superram_extended:
        lda #<msg_superram_ext
        ldy #>msg_superram_ext
        jsr puts

        jsr superram_test_allocation
        ldx #$31
        jsr record_test

        jsr superram_test_sparse
        ldx #$32
        jsr record_test

        jsr superram_test_data_bus
        ldx #$33
        jsr record_test

        jsr superram_test_address_alias
        ldx #$34
        jsr record_test

        jsr superram_test_bank_boundary
        ldx #$35
        jsr record_test

        jsr superram_test_block_move
        ldx #$36
        jsr record_test
        rts

; Carry set means [first,last) contains at least one byte and starts in the
; public SuperRAM aperture (bank $02 or above).
superram_available:
        lda sr_bank
        cmp #2
        bcc sra_no
        cmp sr_end_bank_v
        bcc sra_yes
        bne sra_no
        lda sr_page
        cmp sr_end_page_v
        bcc sra_yes
sra_no:
        clc
        rts
sra_yes:
        sec
        rts

superram_test_allocation:
        jsr clear_test_detail
        jsr superram_available
        bcc srta_skip
        lda sr_bank
        cmp sr_end_bank_v
        bcc srta_pass
        lda sr_page
        cmp sr_end_page_v
        bcc srta_pass
        lda #STATUS_FAIL
        rts
srta_pass:
        lda #STATUS_PASS
        rts
srta_skip:
        lda #STATUS_SKIP
        rts

; Advance the current page and return carry set when it equals the exclusive
; allocation end.
superram_next_page:
        inc sr_scan_page
        bne srnp_compare
        inc sr_scan_bank
srnp_compare:
        lda sr_scan_bank
        cmp sr_end_bank_v
        bne srnp_more
        lda sr_scan_page
        cmp sr_end_page_v
        beq srnp_done
srnp_more:
        clc
        rts
srnp_done:
        sec
        rts

superram_patch_sparse:
        lda sr_scan_page
        sta sr_sparse_load+2
        sta sr_sparse_store+2
        sta sr_sparse_verify+2
        sta sr_sparse_restore+2
        sta sr_sparse_restore_fail+2
        lda sr_scan_bank
        sta sr_sparse_load+3
        sta sr_sparse_store+3
        sta sr_sparse_verify+3
        sta sr_sparse_restore+3
        sta sr_sparse_restore_fail+3
        rts

; Four addresses in every allocated page, save/test/restore one at a time.
; This is deliberately run in both Turbo and Normal passes.
superram_test_sparse:
        jsr clear_test_detail
        jsr superram_available
        bcc srts_skip
        php
        sei
        lda sr_page
        sta sr_scan_page
        lda sr_bank
        sta sr_scan_bank
srts_page:
        jsr superram_patch_sparse
        stz sr_offset_index
srts_offset:
        ldy sr_offset_index
        ldx sr_offsets,y
sr_sparse_load:
        lda $020000,x
        sta sr_byte_backup

        lda #$55
        jsr superram_sparse_pattern
        bcc srts_fail
        lda #$AA
        jsr superram_sparse_pattern
        bcc srts_fail
        txa
        eor sr_scan_page
        eor sr_scan_bank
        eor #$A5
        jsr superram_sparse_pattern
        bcc srts_fail

        lda sr_byte_backup
sr_sparse_restore:
        sta $020000,x
        inc sr_offset_index
        lda sr_offset_index
        cmp #4
        bne srts_offset
        jsr superram_next_page
        bcc srts_page
        lda #STATUS_PASS
        bra srts_leave

srts_fail:
        lda sr_byte_backup
sr_sparse_restore_fail:
        sta $020000,x
        lda #STATUS_FAIL
srts_leave:
        sta sr_status
        plp
        lda sr_status
        rts
srts_skip:
        lda #STATUS_SKIP
        rts

; A is the expected byte, X is the offset in the current page.
superram_sparse_pattern:
        sta sr_pattern
sr_sparse_store:
        sta $020000,x
sr_sparse_verify:
        lda $020000,x
        cmp sr_pattern
        beq srsp_ok
        sta test_actual
        lda sr_pattern
        sta test_expect
        txa
        sta test_address
        lda sr_scan_page
        sta test_address+1
        lda sr_scan_bank
        sta test_address+2
        clc
        rts
srsp_ok:
        sec
        rts

; Walking-one and walking-zero patterns on the first allocated byte.
superram_test_data_bus:
        jsr clear_test_detail
        jsr superram_available
        bcc srtd_skip
        php
        sei
        lda sr_page
        sta sr_data_load+2
        sta sr_data_store+2
        sta sr_data_verify+2
        sta sr_data_restore+2
        lda sr_bank
        sta sr_data_load+3
        sta sr_data_store+3
        sta sr_data_verify+3
        sta sr_data_restore+3
sr_data_load:
        lda $020000
        sta sr_byte_backup
        lda #1
        sta sr_pattern
srtd_walk_one:
        lda sr_pattern
        jsr superram_data_pattern
        bcc srtd_fail
        asl sr_pattern
        bne srtd_walk_one
        lda #$FE
        sta sr_pattern
srtd_walk_zero:
        lda sr_pattern
        jsr superram_data_pattern
        bcc srtd_fail
        sec
        rol sr_pattern
        cmp #$FF
        bne srtd_walk_zero
        lda #STATUS_PASS
        bra srtd_restore
srtd_fail:
        lda #STATUS_FAIL
srtd_restore:
        sta sr_status
        lda sr_byte_backup
sr_data_restore:
        sta $020000
        plp
        lda sr_status
        rts
srtd_skip:
        lda #STATUS_SKIP
        rts

superram_data_pattern:
        sta sr_pattern_expected
sr_data_store:
        sta $020000
sr_data_verify:
        lda $020000
        cmp sr_pattern_expected
        beq srdp_ok
        sta test_actual
        lda sr_pattern_expected
        sta test_expect
        stz test_address
        lda sr_page
        sta test_address+1
        lda sr_bank
        sta test_address+2
        clc
        rts
srdp_ok:
        sec
        rts

; Keep an anchor byte live while touching every other page. Any page/bank
; alias back to the first page changes the anchor and is reported immediately.
superram_test_address_alias:
        jsr clear_test_detail
        jsr superram_available
        bcs srtaa_have
        jmp srtaa_skip
srtaa_have:
        php
        sei
        lda sr_page
        sta sr_anchor_load+2
        sta sr_anchor_store+2
        sta sr_anchor_check+2
        sta sr_anchor_restore+2
        lda sr_bank
        sta sr_anchor_load+3
        sta sr_anchor_store+3
        sta sr_anchor_check+3
        sta sr_anchor_restore+3
sr_anchor_load:
        lda $02003C
        sta sr_anchor_backup
        lda #$5A
sr_anchor_store:
        sta $02003C

        lda sr_page
        sta sr_scan_page
        lda sr_bank
        sta sr_scan_bank
srtaa_page:
        lda sr_scan_page
        cmp sr_page
        bne srtaa_test
        lda sr_scan_bank
        cmp sr_bank
        beq srtaa_next
srtaa_test:
        lda sr_scan_page
        sta sr_alias_load+2
        sta sr_alias_store+2
        sta sr_alias_restore+2
        sta sr_alias_restore_fail+2
        lda sr_scan_bank
        sta sr_alias_load+3
        sta sr_alias_store+3
        sta sr_alias_restore+3
        sta sr_alias_restore_fail+3
sr_alias_load:
        lda $02003C
        sta sr_byte_backup
        lda #$A5
sr_alias_store:
        sta $02003C
sr_anchor_check:
        lda $02003C
        cmp #$5A
        bne srtaa_fail
        lda sr_byte_backup
sr_alias_restore:
        sta $02003C
srtaa_next:
        jsr superram_next_page
        bcc srtaa_page
        lda #STATUS_PASS
        bra srtaa_restore_anchor
srtaa_fail:
        sta test_actual
        lda #$5A
        sta test_expect
        lda #$3C
        sta test_address
        lda sr_scan_page
        sta test_address+1
        lda sr_scan_bank
        sta test_address+2
        lda sr_byte_backup
sr_alias_restore_fail:
        sta $02003C
        lda #STATUS_FAIL
srtaa_restore_anchor:
        sta sr_status
        lda sr_anchor_backup
sr_anchor_restore:
        sta $02003C
        plp
        lda sr_status
        rts
srtaa_skip:
        lda #STATUS_SKIP
        rts

; Test an actual $xx:FFFF -> $(xx+1):0000 transition with a 16-bit
; absolute-long indexed read. Skip if the allocation does not span it.
superram_test_bank_boundary:
        jsr clear_test_detail
        jsr superram_find_adjacent_banks
        bcs srtbb_have
        jmp srtbb_skip
srtbb_have:
        php
        sei
        lda sr_pair_bank
        sta sr_bb_load_lo+3
        sta sr_bb_store_lo+3
        sta sr_bb_word_read+3
        sta sr_bb_restore_lo+3
        inc a
        sta sr_bb_load_hi+3
        sta sr_bb_store_hi+3
        sta sr_bb_restore_hi+3
sr_bb_load_lo:
        lda $02FFFF
        sta sr_boundary_backup
sr_bb_load_hi:
        lda $030000
        sta sr_boundary_backup+1
        lda #$5A
sr_bb_store_lo:
        sta $02FFFF
        lda #$A5
sr_bb_store_hi:
        sta $030000

        clc
        xce
        rep #$30
        .al
        .xl
        ldx #1
sr_bb_word_read:
        lda $02FFFE,x
        cmp #$A55A
        bne srtbb_fail_16
        lda #STATUS_PASS
        bra srtbb_status_16
srtbb_fail_16:
        lda #STATUS_FAIL
srtbb_status_16:
        and #$00FF
        sta sr_status_word
        sep #$30
        .as
        .xs
        sec
        xce
        lda sr_status_word
        bra srtbb_restore
srtbb_restore:
        sta sr_status
        lda sr_boundary_backup
sr_bb_restore_lo:
        sta $02FFFF
        lda sr_boundary_backup+1
sr_bb_restore_hi:
        sta $030000
        plp
        lda sr_status
        cmp #STATUS_PASS
        beq srtbb_done
        lda #$5A
        sta test_expect
        lda #$FF
        sta test_address
        lda #$FF
        sta test_address+1
        lda sr_pair_bank
        sta test_address+2
        lda #STATUS_FAIL
srtbb_done:
        rts
srtbb_skip:
        lda #STATUS_SKIP
        rts

; Locate two adjacent fully allocated banks. Carry set and sr_pair_bank is
; the lower bank on success.
superram_find_adjacent_banks:
        jsr superram_available
        bcc srfab_no
        lda sr_bank
        sta sr_pair_bank
        inc a
        cmp sr_end_bank_v
        bcc srfab_yes
        bne srfab_no
        lda sr_end_page_v
        beq srfab_no
srfab_yes:
        sec
        rts
srfab_no:
        clc
        rts

; Copy 32 bytes across adjacent SuperRAM banks using the 65816 MVN opcode,
; then restore both ranges. Source uses the final page of the lower bank, so
; this remains inside the allocation even when its first page is not zero.
superram_test_block_move:
        jsr clear_test_detail
        jsr superram_find_adjacent_banks
        bcs srtbm_have
        jmp srtbm_skip
srtbm_have:
        php
        sei
        lda sr_pair_bank
        sta sr_bm_src_load+3
        sta sr_bm_src_store+3
        sta sr_bm_src_restore+3
        sta sr_mvn_source
        inc a
        sta sr_bm_dst_load+3
        sta sr_bm_dst_store+3
        sta sr_bm_dst_verify+3
        sta sr_bm_dst_restore+3
        sta sr_mvn_dest

        ldx #31
srtbm_save:
sr_bm_src_load:
        lda $02FF80,x
        sta sr_bm_src_backup,x
sr_bm_dst_load:
        lda $030080,x
        sta sr_bm_dst_backup,x
        txa
        eor #$69
sr_bm_src_store:
        sta $02FF80,x
        stz sr_pattern
        lda #0
sr_bm_dst_store:
        sta $030080,x
        dex
        bpl srtbm_save

        clc
        xce
        rep #$30
        .al
        .xl
        phb
        lda #31
        ldx #$FF80
        ldy #$0080
sr_mvn_opcode:
        .byte $54
sr_mvn_dest:
        .byte $03
sr_mvn_source:
        .byte $02
        plb
        sep #$30
        .as
        .xs
        sec
        xce

        ldx #31
srtbm_verify:
        txa
        eor #$69
        sta sr_pattern
sr_bm_dst_verify:
        lda $030080,x
        cmp sr_pattern
        bne srtbm_fail
        dex
        bpl srtbm_verify
        lda #STATUS_PASS
        bra srtbm_restore
srtbm_fail:
        sta test_actual
        lda sr_pattern
        sta test_expect
        txa
        clc
        adc #$80
        sta test_address
        lda #0
        sta test_address+1
        lda sr_pair_bank
        inc a
        sta test_address+2
        lda #STATUS_FAIL
srtbm_restore:
        sta sr_status
        ldx #31
srtbm_restore_loop:
        lda sr_bm_src_backup,x
sr_bm_src_restore:
        sta $02FF80,x
        lda sr_bm_dst_backup,x
sr_bm_dst_restore:
        sta $030080,x
        dex
        bpl srtbm_restore_loop
        plp
        lda sr_status
        rts
srtbm_skip:
        lda #STATUS_SKIP
        rts

; Optional destructive all-byte pass. It writes and verifies five patterns at
; every byte in [first,last), ending with zero-filled SuperRAM.
test_superram_full:
        jsr clear_test_detail
        jsr superram_available
        bcc srtf_skip
        php
        sei
        lda sr_page
        sta sr_scan_page
        lda sr_bank
        sta sr_scan_bank
srtf_page:
        lda sr_scan_page
        sta sr_full_write+2
        sta sr_full_load+2
        sta sr_full_zero+2
        lda sr_scan_bank
        sta sr_full_write+3
        sta sr_full_load+3
        sta sr_full_zero+3
        lda sr_scan_bank
        and #$0F
        sta D020
        ldx #0
srtf_byte:
        lda #$00
        jsr superram_full_pattern
        bcc srtf_fail
        lda #$FF
        jsr superram_full_pattern
        bcc srtf_fail
        lda #$AA
        jsr superram_full_pattern
        bcc srtf_fail
        lda #$55
        jsr superram_full_pattern
        bcc srtf_fail
        txa
        eor sr_scan_page
        eor sr_scan_bank
        jsr superram_full_pattern
        bcc srtf_fail
        lda #0
sr_full_zero:
        sta $020000,x
        inx
        bne srtf_byte
        jsr superram_next_page
        bcc srtf_page
        lda #STATUS_PASS
        bra srtf_leave
srtf_fail:
        lda #STATUS_FAIL
srtf_leave:
        sta sr_status
        plp
        lda sr_status
        ldx #$3F
        jmp record_test
srtf_skip:
        lda #STATUS_SKIP
        ldx #$3F
        jmp record_test

superram_full_pattern:
        sta sr_pattern
sr_full_write:
        sta $020000,x
sr_full_load:
        lda $020000,x
        cmp sr_pattern
        beq srfp_ok
        sta test_actual
        lda sr_pattern
        sta test_expect
        txa
        sta test_address
        lda sr_scan_page
        sta test_address+1
        lda sr_scan_bank
        sta test_address+2
        clc
        rts
srfp_ok:
        sec
        rts

msg_superram_ext:
        .text 13,"SUPERRAM ALL-BANK RESULTS",13,0

sr_offsets:
        .byte $00,$55,$AA,$FF

sr_status:          .byte 0
sr_status_word:     .word 0
sr_scan_page:       .byte 0
sr_scan_bank:       .byte 0
sr_offset_index:    .byte 0
sr_pattern:         .byte 0
sr_pattern_expected:.byte 0
sr_byte_backup:     .byte 0
sr_anchor_backup:   .byte 0
sr_boundary_backup: .fill 2,0
sr_pair_bank:       .byte 0
sr_bm_src_backup:   .fill 32,0
sr_bm_dst_backup:   .fill 32,0
