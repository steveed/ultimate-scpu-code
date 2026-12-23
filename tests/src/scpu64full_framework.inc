; ======================================================================
; Extended C64-mode qualification framework
; ======================================================================

STATUS_FAIL = $00
STATUS_PASS = $01
STATUS_NOT_RUN = $FE
STATUS_SKIP = $FF

init_extended_results:
        php
        sei
        stz failure_log_count
        lda #0
        ldx #0
ixr_clear:
        sta XRESULT+$000,x
        sta XRESULT+$100,x
        sta XRESULT+$200,x
        sta XRESULT+$300,x
        inx
        bne ixr_clear

        ldx #0
ixr_signature:
        lda xresult_signature,x
        sta XR_SIGNATURE,x
        inx
        cpx #8
        bne ixr_signature

        ; A cleared byte means FAIL, so initialize every status slot to a
        ; distinct value. This lets an interrupted run be decoded honestly.
        lda #STATUS_NOT_RUN
        ldx #$7F
ixr_status:
        sta XR_STATUS_T,x
        sta XR_STATUS_N,x
        dex
        bpl ixr_status

        lda #3
        sta XR_FORMAT
        lda #5
        sta XR_IMAGE_PAGES
        lda #$FF
        sta XR_FIRST_FAIL_T
        sta XR_FIRST_FAIL_N
        plp
        rts

; Seal the complete five-page image before it is displayed or exported.
; The checksum fields themselves are treated as zero by both sides.
finalise_extended_results:
        stz XR_CHECKSUM_LO
        stz XR_CHECKSUM_HI
        lda failure_log_count
        sta XR_FAILURES
        stz extended_sum
        stz extended_sum+1
        lda #<XRESULT
        sta PTRLO
        lda #>XRESULT
        sta PTRHI
        ldx #5
fer_page:
        ldy #0
fer_byte:
        lda PTRHI
        cmp #>XRESULT
        bne fer_add
        cpy #<XR_CHECKSUM_LO
        beq fer_next
        cpy #<XR_CHECKSUM_HI
        beq fer_next
fer_add:
        clc
        lda (PTRLO),y
        adc extended_sum
        sta extended_sum
        bcc fer_next
        inc extended_sum+1
fer_next:
        iny
        bne fer_byte
        inc PTRHI
        dex
        bne fer_page
        lda extended_sum
        sta XR_CHECKSUM_LO
        lda extended_sum+1
        sta XR_CHECKSUM_HI
        rts

; A = STATUS_*, X = stable test code $00-$7F.
; test_expect/test_actual/test_address should be set before a failing call.
record_test:
        sta test_status
        stx test_code
        stx XR_LAST_CODE

        lda qualification_pass
        bne rt_normal
        lda test_status
        sta XR_STATUS_T,x
        cmp #STATUS_PASS
        beq rt_pass_t
        cmp #STATUS_SKIP
        beq rt_skip_t
        inc XR_FAIL_T
        lda XR_FIRST_FAIL_T
        cmp #$FF
        bne rt_latch_failure
        stx XR_FIRST_FAIL_T
        bra rt_latch_failure
rt_pass_t:
        inc XR_PASS_T
        bra rt_print
rt_skip_t:
        inc XR_SKIP_T
        bra rt_print

rt_normal:
        lda test_status
        sta XR_STATUS_N,x
        cmp #STATUS_PASS
        beq rt_pass_n
        cmp #STATUS_SKIP
        beq rt_skip_n
        inc XR_FAIL_N
        lda XR_FIRST_FAIL_N
        cmp #$FF
        bne rt_latch_failure
        stx XR_FIRST_FAIL_N
rt_latch_failure:
        lda test_expect
        sta XR_LAST_EXPECT
        lda test_actual
        sta XR_LAST_ACTUAL
        lda test_address
        sta XR_LAST_ADDR
        lda test_address+1
        sta XR_LAST_ADDR+1
        lda test_address+2
        sta XR_LAST_ADDR+2
        jsr log_failure
        bra rt_print
rt_pass_n:
        inc XR_PASS_N
        bra rt_print
rt_skip_n:
        inc XR_SKIP_N

rt_print:
        lda qualification_pass
        beq rt_turbo_char
        lda #'N'
        bra rt_emit_char
rt_turbo_char:
        lda #'T'
rt_emit_char:
        jsr CHROUT
        lda #'-'
        jsr CHROUT
        lda test_code
        jsr hex8
        lda #' '
        jsr CHROUT
        lda test_status
        jsr print_pfs
        rts

; Eight-byte records, up to sixteen failures. The screen remains useful even
; if a later VIC test corrupts it, and firmware can dump this block directly.
log_failure:
        phx
        lda failure_log_count
        cmp #16
        bcs lf_done
        asl
        asl
        asl
        tax
        lda qualification_pass
        sta XR_FAIL_LOG+0,x
        lda test_code
        sta XR_FAIL_LOG+1,x
        lda test_expect
        sta XR_FAIL_LOG+2,x
        lda test_actual
        sta XR_FAIL_LOG+3,x
        lda test_address
        sta XR_FAIL_LOG+4,x
        lda test_address+1
        sta XR_FAIL_LOG+5,x
        lda test_address+2
        sta XR_FAIL_LOG+6,x
        lda #$A5
        sta XR_FAIL_LOG+7,x
        inc failure_log_count
lf_done:
        plx
        rts

clear_test_detail:
        stz test_expect
        stz test_actual
        stz test_address
        stz test_address+1
        stz test_address+2
        rts

force_turbo:
        stz SCPU_TURBO
        jsr speed_settle
        rts

force_normal:
        stz SCPU_NORMAL
        jsr speed_settle
        rts

restore_entry_speed:
        lda saved_speed_status
        and #$80
        beq res_restore_turbo
        jmp force_normal
res_restore_turbo:
        jmp force_turbo

; Let the speed-control write become effective without depending on a live VIC
; read. A broken $D012 path is one of the things this suite is meant to report;
; using it here turned that failure into an unbounded hang before the Normal
; pass could record anything. This bounded delay is over 10,000 CPU cycles at
; either requested speed, while the FPGA speed latch settles within one clock.
speed_settle:
        ldy #$10
ss_outer:
        ldx #0
ss_inner:
        dex
        bne ss_inner
        dey
        bne ss_outer
        rts

print_pass_header:
        jsr page_break
        lda qualification_pass
        beq pph_turbo
        lda #<msg_pass_normal
        ldy #>msg_pass_normal
        jmp puts
pph_turbo:
        lda #<msg_pass_turbo
        ldy #>msg_pass_turbo
        jmp puts

; Mirror the original suite's principal verdicts into stable extended codes.
record_legacy_results:
        ldx #$10
        lda R_NATIVE
        jsr record_test
        ldx #$11
        lda R_DECIMAL
        jsr record_test
        ldx #$20
        lda R_MEMMAP
        jsr record_test
        ldx #$30
        lda R_SUPERRAM
        jsr record_test
        ldx #$40
        lda R_COLOR
        jsr record_test
        ldx #$50
        lda R_VIC_IRQ
        jsr record_test
        ldx #$51
        lda R_VIC_BANKS
        cmp #$0F
        beq rlr_vic_banks_ok
        lda #STATUS_FAIL
        bra rlr_vic_banks_done
rlr_vic_banks_ok:
        lda #STATUS_PASS
rlr_vic_banks_done:
        jsr record_test
        ldx #$60
        lda R_CIA_ICR
        jsr record_test
        ldx #$61
        lda R_CIA_CASCADE
        jsr record_test
        rts

run_full_memory_option:
.if AUTOMATED
        stz qualification_pass
        lda #STATUS_SKIP
        ldx #$3F
        jmp record_test
.else
        jsr page_break
        lda #<msg_full_memory
        ldy #>msg_full_memory
        jsr puts
rfmo_wait:
        jsr wait_fresh_key
        cmp #'F'
        beq rfmo_run
        cmp #'f'
        beq rfmo_run
        lda #STATUS_SKIP
        ldx #$3F
        jsr record_test
        rts
rfmo_run:
        ; A destructive all-byte sweep is deliberately Turbo-only. Every bank
        ; is also sampled in both automated speed passes.
        jsr force_turbo
        stz qualification_pass
        jsr test_superram_full
        jsr restore_entry_speed
        rts
.endif

run_visual_gallery:
.if AUTOMATED
        stz qualification_pass
        ldx #$52
rvg_skip_visual:
        lda #STATUS_SKIP
        jsr record_test
        inx
        cpx #$5C
        bne rvg_skip_visual
        lda #1
        sta qualification_pass
        lda #STATUS_SKIP
        ldx #$5C
        jsr record_test
        stz qualification_pass
        rts
.else
        jsr force_turbo
        stz qualification_pass
        jsr test_vic_visual_gallery
        jsr test_sprite_visual_gallery
        jsr test_vsp
        jsr restore_entry_speed
        rts
.endif

print_extended_summary:
        jsr page_break
        lda #<msg_extended_summary
        ldy #>msg_extended_summary
        jsr puts
        lda #<msg_summary_t
        ldy #>msg_summary_t
        jsr puts
        lda XR_PASS_T
        jsr hex8
        lda #'/'
        jsr CHROUT
        lda XR_FAIL_T
        jsr hex8
        lda #'/'
        jsr CHROUT
        lda XR_SKIP_T
        jsr hex8
        lda #<msg_summary_first
        ldy #>msg_summary_first
        jsr puts
        lda XR_FIRST_FAIL_T
        jsr hex8
        jsr newline

        lda #<msg_summary_n
        ldy #>msg_summary_n
        jsr puts
        lda XR_PASS_N
        jsr hex8
        lda #'/'
        jsr CHROUT
        lda XR_FAIL_N
        jsr hex8
        lda #'/'
        jsr CHROUT
        lda XR_SKIP_N
        jsr hex8
        lda #<msg_summary_first
        ldy #>msg_summary_first
        jsr puts
        lda XR_FIRST_FAIL_N
        jsr hex8
        jsr newline

        lda #<msg_summary_block
        ldy #>msg_summary_block
        jsr puts
        rts

; Save the exact $7A00-$7EFF result image as a binary sequential file. It
; includes the extended record and the legacy page. This is optional so a
; missing drive cannot block the screen report.
offer_result_save:
        lda #<msg_result_save_prompt
        ldy #>msg_result_save_prompt
        jsr puts
        jsr wait_fresh_key
        cmp #'Y'
        beq ors_write
        cmp #'y'
        bne ors_skip
ors_write:
        jsr save_result_seq
        sta result_save_status
        lda #<msg_result_save_done
        ldy #>msg_result_save_done
        jsr puts
        lda result_save_status
        jmp print_pf
ors_skip:
        lda #<msg_result_save_skipped
        ldy #>msg_result_save_skipped
        jmp puts

save_result_seq:
        jsr CLRCHN
        lda #result_seq_name_end-result_seq_name
        ldx #<result_seq_name
        ldy #>result_seq_name
        jsr SETNAM
        lda #2
        ldx #8
        ldy #2
        jsr SETLFS
        jsr KOPEN
        bcs srs_open_fail
        lda #2
        jsr CHKOUT
        bcs srs_close_fail

        lda #<XRESULT
        sta srs_load+1
        lda #>XRESULT
        sta srs_load+2
srs_byte:
srs_load:
        lda XRESULT
        jsr CHROUT
        inc srs_load+1
        bne srs_byte
        inc srs_load+2
        lda srs_load+2
        cmp #>(XRESULT+$500)
        bne srs_byte

        jsr CLRCHN
        lda #2
        jsr KCLOSE
        jsr READST
        beq srs_pass
        lda #STATUS_FAIL
        rts
srs_close_fail:
        jsr CLRCHN
        lda #2
        jsr KCLOSE
srs_open_fail:
        lda #STATUS_FAIL
        sta result_save_status
        rts
srs_pass:
        lda #STATUS_PASS
        sta result_save_status
        rts

xresult_signature:
        .text "S64FULL2"

msg_pass_turbo:
        .text 13,"=== TURBO PASS ===",13,0
msg_pass_normal:
        .text 13,"=== NORMAL PASS ===",13,0
msg_full_memory:
        .text 13,"FULL SUPERRAM MARCH ERASES ALL",13
        .text "F RUN / OTHER SKIP",13,0
msg_extended_summary:
        .text "=== S64FULL2 FINAL SUMMARY ===",13
        .text "COUNTS ARE PASS/FAIL/SKIP",13,0
msg_summary_t:
        .text "TURBO  ",0
msg_summary_n:
        .text "NORMAL ",0
msg_summary_first:
        .text " FIRST $",0
msg_summary_block:
        .text "DATA $7A00-$7EFF DONE=$A5",13,0
msg_result_save_prompt:
        .text "SAVE RESULTS TO DRIVE 8? Y/N",13,0
msg_result_save_done:
        .text "S64FULL2.BIN SAVE ",0
msg_result_save_skipped:
        .text "RESULT FILE SAVE SKIPPED",13,0
result_seq_name:
        .text "@0:S64FULL2.BIN,S,W"
result_seq_name_end:
result_save_status:
        .byte STATUS_SKIP

test_status:       .byte 0
test_code:         .byte 0
test_expect:       .byte 0
test_actual:       .byte 0
test_address:      .fill 3, 0
failure_log_count: .byte 0
extended_sum:      .fill 2, 0
