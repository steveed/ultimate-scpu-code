; ======================================================================
; Extended CIA timer, IRQ/NMI, and native 65816 interrupt tests
; Codes $62-$6F
; ======================================================================

CIA1_TALO = $DC04
CIA1_TAHI = $DC05
CIA1_TBLO = $DC06
CIA1_TBHI = $DC07
CIA1_CRA  = $DC0E
CIA1_CRB  = $DC0F
NMIVEC    = $0318

test_cia_extended:
        lda #<msg_cia_ext
        ldy #>msg_cia_ext
        jsr puts

        jsr cia_test_timer_continuous
        ldx #$62
        jsr record_test

        jsr cia_test_timer_oneshot
        ldx #$63
        jsr record_test

        jsr cia_test_icr_mask
        ldx #$64
        jsr record_test

        jsr cia_test_irq_vector
        ldx #$65
        jsr record_test

        jsr cia_test_nmi_vector
        ldx #$66
        jsr record_test

        jsr cia_test_tod_bcd
        ldx #$67
        jsr record_test

        jsr cia_test_port_ddr
        ldx #$68
        jsr record_test

        jsr cia_test_native_irq
        sta cia_native_result
        ldx #$69
        jsr record_test

        ; A failed WAI cannot be escaped by a software timeout. Keep it as an
        ; explicit dangerous build option; the default bounded IRQ test still
        ; verifies the native vector and handler without hanging the suite.
.if DANGEROUS
        lda cia_native_result
.else
        lda #STATUS_SKIP
.endif
        ldx #$6A
        jsr record_test

        jsr cia_test_native_nmi
        ldx #$6B
        jsr record_test

        ; SDR/FLAG require a loopback fixture or a cooperating serial peer.
        lda #STATUS_SKIP
        ldx #$6C
        jsr record_test
        rts

cia_save_1:
        lda CIA1_CRA
        sta cia1_cra_save
        lda CIA1_CRB
        sta cia1_crb_save
        lda CIA1_TALO
        sta cia1_ta_save
        lda CIA1_TAHI
        sta cia1_ta_save+1
        lda CIA1_TBLO
        sta cia1_tb_save
        lda CIA1_TBHI
        sta cia1_tb_save+1
        rts

cia_restore_1:
        lda CIA1_CRA
        and #$FE
        sta CIA1_CRA
        lda CIA1_CRB
        and #$FE
        sta CIA1_CRB
        lda cia1_ta_save
        sta CIA1_TALO
        lda cia1_ta_save+1
        sta CIA1_TAHI
        lda cia1_tb_save
        sta CIA1_TBLO
        lda cia1_tb_save+1
        sta CIA1_TBHI
        lda cia1_crb_save
        sta CIA1_CRB
        lda cia1_cra_save
        sta CIA1_CRA
        lda CIA1_ICR
        ; The C64 KERNAL normally owns CIA1 Timer A.
        lda #$81
        sta CIA1_ICR
        rts

; Timer A must decrement and produce repeated underflows in continuous mode.
cia_test_timer_continuous:
        jsr clear_test_detail
        php
        sei
        jsr save_cia2_timers
        lda #$01
        sta CIA2_ICR
        lda CIA2_ICR
        lda CIA2_CRA
        and #$80
        sta cia_control
        lda #$20
        sta CIA2_TALO
        stz CIA2_TAHI
        lda cia_control
        ora #$11
        sta CIA2_CRA
        ldx #0
cttc_wait:
        lda CIA2_ICR
        and #$01
        bne cttc_first
        dex
        bne cttc_wait
        bra cttc_fail
cttc_first:
        ldx #0
cttc_wait_again:
        lda CIA2_ICR
        and #$01
        bne cttc_pass
        dex
        bne cttc_wait_again
cttc_fail:
        lda #STATUS_FAIL
        bra cttc_leave
cttc_pass:
        lda #STATUS_PASS
cttc_leave:
        sta cia_status
        jsr restore_cia2_timers
        plp
        lda cia_status
        rts

; One-shot mode must underflow once and clear its START bit.
cia_test_timer_oneshot:
        jsr clear_test_detail
        php
        sei
        jsr save_cia2_timers
        lda #$01
        sta CIA2_ICR
        lda CIA2_ICR
        lda CIA2_CRA
        and #$80
        sta cia_control
        lda #$20
        sta CIA2_TALO
        stz CIA2_TAHI
        lda cia_control
        ora #$19
        sta CIA2_CRA
        ldx #0
ctto_wait:
        lda CIA2_ICR
        and #$01
        bne ctto_underflow
        dex
        bne ctto_wait
        bra ctto_fail
ctto_underflow:
        lda CIA2_CRA
        and #$01
        bne ctto_fail
        lda #STATUS_PASS
        bra ctto_leave
ctto_fail:
        lda #STATUS_FAIL
ctto_leave:
        sta cia_status
        jsr restore_cia2_timers
        plp
        lda cia_status
        rts

; With mask clear, bit 0 sets without summary bit 7. With mask set, the next
; underflow must report both. SEI prevents the asserted IRQ from dispatching.
cia_test_icr_mask:
        jsr clear_test_detail
        php
        sei
        jsr cia_save_1
        lda #$01
        sta CIA1_ICR
        lda CIA1_ICR
        lda CIA1_CRA
        and #$80
        sta cia_control
        lda #$10
        sta CIA1_TALO
        stz CIA1_TAHI
        lda cia_control
        ora #$19
        sta CIA1_CRA
        jsr cia_wait_1_underflow
        bcc ctim_fail
        lda cia_icr_value
        and #$81
        cmp #$01
        bne ctim_fail

        lda #$81
        sta CIA1_ICR
        lda #$10
        sta CIA1_TALO
        stz CIA1_TAHI
        lda cia_control
        ora #$19
        sta CIA1_CRA
        jsr cia_wait_1_underflow
        bcc ctim_fail
        lda cia_icr_value
        and #$81
        cmp #$81
        bne ctim_fail
        lda #STATUS_PASS
        bra ctim_leave
ctim_fail:
        lda cia_icr_value
        sta test_actual
        lda #$81
        sta test_expect
        lda #$0D
        sta test_address
        lda #$DC
        sta test_address+1
        stz test_address+2
        lda #STATUS_FAIL
ctim_leave:
        sta cia_status
        lda #$01
        sta CIA1_ICR
        jsr cia_restore_1
        plp
        lda cia_status
        rts

cia_wait_1_underflow:
        ldx #0
cw1u_loop:
        lda CIA1_ICR
        sta cia_icr_value
        and #$01
        bne cw1u_yes
        dex
        bne cw1u_loop
        clc
        rts
cw1u_yes:
        sec
        rts

; Exercise the ordinary KERNAL IRQ indirection at $0314 using CIA1 Timer A.
cia_test_irq_vector:
        jsr clear_test_detail
        php
        sei
        jsr cia_save_1
        lda IRQVEC
        sta cia_irq_vec_save
        lda IRQVEC+1
        sta cia_irq_vec_save+1
        lda #<cia_irq_hook
        sta IRQVEC
        lda #>cia_irq_hook
        sta IRQVEC+1
        stz cia_irq_seen
        lda #$01
        sta CIA1_ICR
        lda CIA1_ICR
        lda #$80
        sta CIA1_TALO
        stz CIA1_TAHI
        lda #$81
        sta CIA1_ICR
        lda cia1_cra_save
        and #$80
        ora #$19
        sta CIA1_CRA
        cli
        ldy #8
ctiv_outer:
        ldx #0
ctiv_wait:
        lda cia_irq_seen
        bne ctiv_seen
        dex
        bne ctiv_wait
        dey
        bne ctiv_outer
ctiv_seen:
        sei
        lda cia_irq_seen
        beq ctiv_fail
        lda #STATUS_PASS
        bra ctiv_cleanup
ctiv_fail:
        lda #STATUS_FAIL
ctiv_cleanup:
        sta cia_status
        lda #$01
        sta CIA1_ICR
        lda cia_irq_vec_save
        sta IRQVEC
        lda cia_irq_vec_save+1
        sta IRQVEC+1
        jsr cia_restore_1
        plp
        lda cia_status
        rts

cia_irq_hook:
        pha
        lda CIA1_ICR
        sta cia_irq_icr
        inc cia_irq_seen
        pla
        jmp (cia_irq_vec_save)

; Exercise the ordinary KERNAL NMI indirection at $0318 using CIA2 Timer A.
cia_test_nmi_vector:
        jsr clear_test_detail
        php
        sei
        jsr save_cia2_timers
        lda NMIVEC
        sta cia_nmi_vec_save
        lda NMIVEC+1
        sta cia_nmi_vec_save+1
        lda #<cia_nmi_hook
        sta NMIVEC
        lda #>cia_nmi_hook
        sta NMIVEC+1
        stz cia_nmi_seen
        lda #$01
        sta CIA2_ICR
        lda CIA2_ICR
        lda #$80
        sta CIA2_TALO
        stz CIA2_TAHI
        lda #$81
        sta CIA2_ICR
        lda cia2_cra_old
        and #$80
        ora #$19
        sta CIA2_CRA
        ldy #8
ctnv_outer:
        ldx #0
ctnv_wait:
        lda cia_nmi_seen
        bne ctnv_seen
        dex
        bne ctnv_wait
        dey
        bne ctnv_outer
ctnv_seen:
        lda cia_nmi_seen
        beq ctnv_fail
        lda #STATUS_PASS
        bra ctnv_cleanup
ctnv_fail:
        lda #STATUS_FAIL
ctnv_cleanup:
        sta cia_status
        lda #$01
        sta CIA2_ICR
        lda cia_nmi_vec_save
        sta NMIVEC
        lda cia_nmi_vec_save+1
        sta NMIVEC+1
        jsr restore_cia2_timers
        plp
        lda cia_status
        rts

cia_nmi_hook:
        pha
        lda CIA2_ICR
        sta cia_nmi_icr
        inc cia_nmi_seen
        pla
        jmp (cia_nmi_vec_save)

; Validate BCD ranges and the hours-first/tenths-last latch sequence.
cia_test_tod_bcd:
        php
        sei
        lda CIA2_TODHOUR
        sta cia_tod_snapshot+0
        lda CIA2_TODMIN
        sta cia_tod_snapshot+1
        lda CIA2_TODSEC
        sta cia_tod_snapshot+2
        lda CIA2_TOD10
        sta cia_tod_snapshot+3
        plp
        lda cia_tod_snapshot+3
        and #$0F
        cmp #$0A
        bcs cttod_fail
        lda cia_tod_snapshot+2
        and #$0F
        cmp #$0A
        bcs cttod_fail
        lda cia_tod_snapshot+2
        and #$70
        cmp #$60
        bcs cttod_fail
        lda cia_tod_snapshot+1
        and #$0F
        cmp #$0A
        bcs cttod_fail
        lda cia_tod_snapshot+1
        and #$70
        cmp #$60
        bcs cttod_fail
        lda cia_tod_snapshot+0
        and #$7F
        beq cttod_fail
        cmp #$13
        bcs cttod_fail
        and #$0F
        cmp #$0A
        bcs cttod_fail
        lda #STATUS_PASS
        rts
cttod_fail:
        lda #STATUS_FAIL
        rts

; CIA2 PA0/PA1 are the VIC bank outputs. Test all four output combinations
; and restore both latch and DDR before interrupts resume.
cia_test_port_ddr:
        php
        sei
        lda CIA2_PA
        sta cia2_pa_save
        lda CIA2_DDRA
        sta cia2_ddra_save
        ora #$03
        sta CIA2_DDRA
        ldx #0
ctpd_loop:
        lda cia2_pa_save
        and #$FC
        sta cia_control
        txa
        ora cia_control
        sta CIA2_PA
        lda CIA2_PA
        and #$03
        sta XR_RAW+$20,x
        sta cia_port_readback
        txa
        cmp cia_port_readback
        bne ctpd_fail
        inx
        cpx #4
        bne ctpd_loop
        lda #STATUS_PASS
        bra ctpd_restore
ctpd_fail:
        lda cia_port_readback
        sta test_actual
        stx test_expect
        lda #$00
        sta test_address
        lda #$DD
        sta test_address+1
        stz test_address+2
        lda #STATUS_FAIL
ctpd_restore:
        sta cia_status
        lda cia2_pa_save
        sta CIA2_PA
        lda cia2_ddra_save
        sta CIA2_DDRA
        plp
        lda cia_status
        rts

; Install a native IRQ vector in RAM under KERNAL while retaining I/O at
; D000, enter native mode with 8-bit widths, and sleep in WAI until CIA1.
cia_test_native_irq:
        jsr clear_test_detail
        lda #$69
        sta XR_LAST_CODE
        php
        sei
        jsr cia_save_1
        lda D01A
        sta cia_vic_mask_save
        stz D01A
        lda $00
        sta cia_port_ddr_save
        ora #$07
        sta $00
        lda $01
        sta cia_port_save
        and #$F8
        ora #$05
        sta $01
        lda $FFEE
        sta cia_native_vec_save
        lda $FFEF
        sta cia_native_vec_save+1
        lda #<cia_native_irq_handler
        sta $FFEE
        lda #>cia_native_irq_handler
        sta $FFEF
        stz cia_native_seen
        lda #$01
        sta CIA1_ICR
        lda CIA1_ICR
        lda #$80
        sta CIA1_TALO
        stz CIA1_TAHI
        lda #$81
        sta CIA1_ICR
        lda cia1_cra_save
        and #$80
        ora #$19
        sta CIA1_CRA

        clc
        xce
        sep #$30
        .as
        .xs
        cli
.if DANGEROUS
        wai
.else
        ldy #8
ctni_outer:
        ldx #0
ctni_wait:
        lda cia_native_seen
        bne ctni_seen
        dex
        bne ctni_wait
        dey
        bne ctni_outer
ctni_seen:
.endif
        sei
        sec
        xce
        lda cia_native_seen
        beq ctni_fail
        lda #STATUS_PASS
        bra ctni_restore
ctni_fail:
        lda #STATUS_FAIL
ctni_restore:
        sta cia_status
        lda cia_native_vec_save
        sta $FFEE
        lda cia_native_vec_save+1
        sta $FFEF
        lda cia_port_save
        sta $01
        lda cia_port_ddr_save
        sta $00
        lda cia_vic_mask_save
        sta D01A
        lda #$01
        sta CIA1_ICR
        jsr cia_restore_1
        plp
        lda cia_status
        rts

cia_native_irq_handler:
        php
        sep #$30
        .as
        .xs
        pha
        phx
        phy
        lda CIA1_ICR
        sta cia_irq_icr
        inc cia_native_seen
        ply
        plx
        pla
        plp
        rti

; Native NMI uses the corresponding $FFEA vector and CIA2 Timer A. Unlike
; WAI/IRQ this uses a bounded busy loop so a missing NMI reports FAIL.
cia_test_native_nmi:
        jsr clear_test_detail
        lda #$6B
        sta XR_LAST_CODE
        php
        sei
        jsr save_cia2_timers
        lda $00
        sta cia_port_ddr_save
        ora #$07
        sta $00
        lda $01
        sta cia_port_save
        and #$F8
        ora #$05
        sta $01
        lda $FFEA
        sta cia_native_vec_save
        lda $FFEB
        sta cia_native_vec_save+1
        lda #<cia_native_nmi_handler
        sta $FFEA
        lda #>cia_native_nmi_handler
        sta $FFEB
        stz cia_native_seen
        lda #$01
        sta CIA2_ICR
        lda CIA2_ICR
        lda #$80
        sta CIA2_TALO
        stz CIA2_TAHI
        lda #$81
        sta CIA2_ICR
        lda cia2_cra_old
        and #$80
        ora #$19
        sta CIA2_CRA

        clc
        xce
        sep #$30
        .as
        .xs
        ldy #4
ctnn_wait:
        ldx #0
ctnn_inner:
        lda cia_native_seen
        bne ctnn_seen
        dex
        bne ctnn_inner
        dey
        bne ctnn_wait
ctnn_seen:
        sec
        xce
        lda cia_native_seen
        beq ctnn_fail
        lda #STATUS_PASS
        bra ctnn_restore
ctnn_fail:
        lda #STATUS_FAIL
ctnn_restore:
        sta cia_status
        lda cia_native_vec_save
        sta $FFEA
        lda cia_native_vec_save+1
        sta $FFEB
        lda cia_port_save
        sta $01
        lda cia_port_ddr_save
        sta $00
        lda #$01
        sta CIA2_ICR
        jsr restore_cia2_timers
        plp
        lda cia_status
        rts

cia_native_nmi_handler:
        php
        sep #$30
        .as
        .xs
        pha
        phx
        phy
        lda CIA2_ICR
        sta cia_nmi_icr
        inc cia_native_seen
        ply
        plx
        pla
        plp
        rti

msg_cia_ext:
        .text 13,"CIA/65816 IRQ RESULTS",13,0

cia_status:          .byte 0
cia_control:         .byte 0
cia_icr_value:       .byte 0
cia1_cra_save:       .byte 0
cia1_crb_save:       .byte 0
cia1_ta_save:        .fill 2,0
cia1_tb_save:        .fill 2,0
cia_irq_vec_save:    .fill 2,0
cia_nmi_vec_save:    .fill 2,0
cia_irq_seen:        .byte 0
cia_nmi_seen:        .byte 0
cia_irq_icr:         .byte 0
cia_nmi_icr:         .byte 0
cia_tod_snapshot:    .fill 4,0
cia2_pa_save:        .byte 0
cia2_ddra_save:      .byte 0
cia_port_readback:   .byte 0
cia_port_save:       .byte 0
cia_port_ddr_save:   .byte 0
cia_vic_mask_save:   .byte 0
cia_native_vec_save: .fill 2,0
cia_native_seen:     .byte 0
cia_native_result:   .byte 0
