; ======================================================================
; vicstress64.asm - focused C64-mode VIC/CIA/host-bus diagnostic
; 64tass source. Load at $2000 and start with SYS 8192.
;
; The same PRG is intended for VICE xscpu64, this FPGA cartridge, and a
; real SuperCPU. It separates five workloads that games currently mix:
;
;   1. Metal Dust's immediate CIA1 keyboard-matrix scan, compared with
;      a four-NOP settling delay and a sacrificial first read.
;   2. Raster-line timing plus Metal Dust-style two-phase raster IRQs.
;   3. Character/sprite fetches while Turbo mirrors unrelated RAM, then
;      while it repeatedly rewrites the displayed data.
;   4. Multicolor bitmap, matrix, and color-RAM fetches under the same
;      traffic. No intended display color is black or white.
;   5. Mario's ASL-direct-page/ROL-A unpack geometry, expanded to fill a
;      bank-3 bitmap across $D000-$DFFF while I/O is banked out.
;
; Visual phases use the border as a workload marker:
;   purple = image built at Normal, then 4.5 min WAI with no CPU/mirror writes
;   green  = Turbo, display static
;   yellow = Turbo, unrelated host-RAM mirror flood
;   red    = Turbo, displayed data repeatedly rewritten
;   cyan   = Normal, displayed data rewritten once
;   blue   = final static hold; press a key to return
; ======================================================================

        .cpu "65816"

        * = $2000

PORT01          = $01
KERNAL_PAL      = $02A6
IRQVEC          = $0314
SCREEN0         = $0400
COLOR           = $D800

VIC_SPR0_X      = $D000
VIC_SPR_ENABLE  = $D015
VIC_CTRL1       = $D011
VIC_RASTER      = $D012
VIC_CTRL2       = $D016
VIC_SPR_YEXP    = $D017
VIC_MEMPTR      = $D018
VIC_IRQ         = $D019
VIC_IRQ_EN      = $D01A
VIC_SPR_PRI     = $D01B
VIC_SPR_MC      = $D01C
VIC_SPR_XEXP    = $D01D
VIC_BORDER      = $D020
VIC_BG          = $D021
VIC_SPR_COLOR   = $D027

CIA1_PA         = $DC00
CIA1_PB         = $DC01
CIA1_DDRA       = $DC02
CIA1_DDRB       = $DC03
CIA1_TALO       = $DC04
CIA1_TAHI       = $DC05
CIA2_PA         = $DD00
CIA2_DDRA       = $DD02
CIA2_TALO       = $DD04
CIA2_TAHI       = $DD05

SCPU_NORMAL     = $D07A
SCPU_TURBO      = $D07B
SCPU_SPEED      = $D0B8

TEXT_SCREEN     = $4400
TEXT_CHARSET    = $5000
TEXT_SPRITES    = $5C00
BITMAP_SCREEN   = $4400
BITMAP_DATA     = $6000
MARIO_BITMAP    = $C000
MARIO_SCREEN    = $E000

DEFAULT_VISUAL_TICKS = 180
FREEZE_TB       = 4095          ; about 4.5 minutes at a 1 MHz host clock

start:
        php
        pla
        sta saved_p
        cld
        sei
        jsr save_machine
        cli

main_menu:
        jsr prepare_basic_screen
        lda #147
        jsr CHROUT
        lda #0
        sta line_count
        lda #<msg_title
        ldy #>msg_title
        jsr prl
        jsr newline
        lda #<msg_menu1
        ldy #>msg_menu1
        jsr prl
        lda #<msg_menu2
        ldy #>msg_menu2
        jsr prl
        lda #<msg_menu3
        ldy #>msg_menu3
        jsr prl
        lda #<msg_menu4
        ldy #>msg_menu4
        jsr prl
        lda #<msg_menu5
        ldy #>msg_menu5
        jsr prl
        lda #<msg_menuq
        ldy #>msg_menuq
        jsr prl

menu_wait:
        jsr wait_key
        cmp #'1'
        bne menu_not_1
        jsr test_keyboard
        jmp main_menu
menu_not_1:
        cmp #'2'
        bne menu_not_2
        jsr test_raster
        jmp main_menu
menu_not_2:
        cmp #'3'
        bne menu_not_3
        jsr test_text_sprites
        jmp main_menu
menu_not_3:
        cmp #'4'
        bne menu_not_4
        jsr test_bitmap
        jmp main_menu
menu_not_4:
        cmp #'5'
        bne menu_not_5
        jsr test_mario
        jmp main_menu
menu_not_5:
        cmp #'Q'
        bne menu_wait

exit:
        sei
        jsr restore_machine
        lda saved_p
        pha
        plp
        rts

; ----------------------------------------------------------------------
; Test 1: exact Metal Dust keyboard scan versus two settling strategies.
;
; D and G are column 2 on adjacent matrix rows (2 and 3). If the CIA read
; returns the previously selected row, these two keys become each other.
; Hold D, then G. EXACT must agree with WAIT and DOUBLE on both rows.
; ----------------------------------------------------------------------
test_keyboard:
        jsr prepare_basic_screen
        lda #147
        jsr CHROUT
        lda #0
        sta line_count
        lda #<msg_kt0
        ldy #>msg_kt0
        jsr prl
        lda #<msg_kt1
        ldy #>msg_kt1
        jsr prl
        lda #<msg_kt2
        ldy #>msg_kt2
        jsr prl
        lda #<msg_kt3
        ldy #>msg_kt3
        jsr prl
        lda #<msg_kt4
        ldy #>msg_kt4
        jsr prl
        lda #<msg_kt5
        ldy #>msg_kt5
        jsr prl
        lda #<msg_kt6
        ldy #>msg_kt6
        jsr prl
        lda #<msg_kt7
        ldy #>msg_kt7
        jsr prl
        lda #<msg_kt8
        ldy #>msg_kt8
        jsr prl
        lda #<msg_kt9
        ldy #>msg_kt9
        jsr prl
        lda #<msg_kt10
        ldy #>msg_kt10
        jsr prl

        php
        sei
        lda CIA1_PA
        sta key_saved_pa
        lda CIA1_DDRA
        sta key_saved_ddra
        lda CIA1_DDRB
        sta key_saved_ddrb
        lda #$FF
        sta CIA1_DDRA
        lda #$00
        sta CIA1_DDRB
        ; Read the setup back to prove whether the writes committed.
        lda CIA1_DDRA
        sta rb_ddra
        lda CIA1_DDRB
        sta rb_ddrb
        lda #0
        sta mm_d_ew
        sta mm_d_ew+1
        sta mm_g_ew
        sta mm_g_ew+1
        lda #$FF
        ldx #11
kt_clr:
        sta dh_de,x
        dex
        bpl kt_clr

        ; Static read-back row (DDRA, DDRB captured once above).
        lda rb_ddra
        ldx #<(SCREEN0+1*40+5)
        ldy #>(SCREEN0+1*40+5)
        jsr put_hex_screen
        lda rb_ddrb
        ldx #<(SCREEN0+1*40+13)
        ldy #>(SCREEN0+1*40+13)
        jsr put_hex_screen

kt_loop:
        jsr scan_exact
        jsr scan_wait
        jsr scan_double
        lda CIA1_PA             ; read PA back after the walk (last col = $7F)
        sta rb_pa

        ; Per-row EXACT!=WAIT: D = index 5, G = index 4.
        lda key_exact+5
        cmp key_wait+5
        beq kt_deq
        lda #<mm_d_ew
        ldy #>mm_d_ew
        jsr inc16_sat
kt_deq:
        lda key_exact+4
        cmp key_wait+4
        beq kt_geq
        lda #<mm_g_ew
        ldy #>mm_g_ew
        jsr inc16_sat
kt_geq:
        ; D-held snapshot: captured while D's column (idx5) reads pressed.
        lda key_exact+5
        and #$04
        bne kt_nod
        lda key_exact+5
        sta dh_de
        lda key_wait+5
        sta dh_dw
        lda key_double+5
        sta dh_dd
        lda key_exact+4
        sta dh_ge
        lda key_wait+4
        sta dh_gw
        lda key_double+4
        sta dh_gd
kt_nod:
        ; G-held snapshot: captured while G's column (idx4) reads pressed.
        lda key_exact+4
        and #$04
        bne kt_nog
        lda key_exact+5
        sta gh_de
        lda key_wait+5
        sta gh_dw
        lda key_double+5
        sta gh_dd
        lda key_exact+4
        sta gh_ge
        lda key_wait+4
        sta gh_gw
        lda key_double+4
        sta gh_gd
kt_nog:
        ; PA read-back (live).
        lda rb_pa
        ldx #<(SCREEN0+1*40+19)
        ldy #>(SCREEN0+1*40+19)
        jsr put_hex_screen

        ; LIVE C2 (D's column, idx5), row 3.
        lda key_exact+5
        ldx #<(SCREEN0+3*40+8)
        ldy #>(SCREEN0+3*40+8)
        jsr put_hex_screen
        lda key_wait+5
        ldx #<(SCREEN0+3*40+13)
        ldy #>(SCREEN0+3*40+13)
        jsr put_hex_screen
        lda key_double+5
        ldx #<(SCREEN0+3*40+18)
        ldy #>(SCREEN0+3*40+18)
        jsr put_hex_screen
        ; LIVE C3 (G's column, idx4), row 4.
        lda key_exact+4
        ldx #<(SCREEN0+4*40+8)
        ldy #>(SCREEN0+4*40+8)
        jsr put_hex_screen
        lda key_wait+4
        ldx #<(SCREEN0+4*40+13)
        ldy #>(SCREEN0+4*40+13)
        jsr put_hex_screen
        lda key_double+4
        ldx #<(SCREEN0+4*40+18)
        ldy #>(SCREEN0+4*40+18)
        jsr put_hex_screen

        ; DHLD C2 (row 5) and DHLD C3 (row 6).
        lda dh_de
        ldx #<(SCREEN0+5*40+8)
        ldy #>(SCREEN0+5*40+8)
        jsr put_hex_screen
        lda dh_dw
        ldx #<(SCREEN0+5*40+13)
        ldy #>(SCREEN0+5*40+13)
        jsr put_hex_screen
        lda dh_dd
        ldx #<(SCREEN0+5*40+18)
        ldy #>(SCREEN0+5*40+18)
        jsr put_hex_screen
        lda dh_ge
        ldx #<(SCREEN0+6*40+8)
        ldy #>(SCREEN0+6*40+8)
        jsr put_hex_screen
        lda dh_gw
        ldx #<(SCREEN0+6*40+13)
        ldy #>(SCREEN0+6*40+13)
        jsr put_hex_screen
        lda dh_gd
        ldx #<(SCREEN0+6*40+18)
        ldy #>(SCREEN0+6*40+18)
        jsr put_hex_screen

        ; GHLD C2 (row 7) and GHLD C3 (row 8).
        lda gh_de
        ldx #<(SCREEN0+7*40+8)
        ldy #>(SCREEN0+7*40+8)
        jsr put_hex_screen
        lda gh_dw
        ldx #<(SCREEN0+7*40+13)
        ldy #>(SCREEN0+7*40+13)
        jsr put_hex_screen
        lda gh_dd
        ldx #<(SCREEN0+7*40+18)
        ldy #>(SCREEN0+7*40+18)
        jsr put_hex_screen
        lda gh_ge
        ldx #<(SCREEN0+8*40+8)
        ldy #>(SCREEN0+8*40+8)
        jsr put_hex_screen
        lda gh_gw
        ldx #<(SCREEN0+8*40+13)
        ldy #>(SCREEN0+8*40+13)
        jsr put_hex_screen
        lda gh_gd
        ldx #<(SCREEN0+8*40+18)
        ldy #>(SCREEN0+8*40+18)
        jsr put_hex_screen

        ; Per-row counters, row 9.
        lda mm_d_ew+1
        ldx #<(SCREEN0+9*40+6)
        ldy #>(SCREEN0+9*40+6)
        jsr put_hex_screen
        lda mm_d_ew
        ldx #<(SCREEN0+9*40+8)
        ldy #>(SCREEN0+9*40+8)
        jsr put_hex_screen
        lda mm_g_ew+1
        ldx #<(SCREEN0+9*40+17)
        ldy #>(SCREEN0+9*40+17)
        jsr put_hex_screen
        lda mm_g_ew
        ldx #<(SCREEN0+9*40+19)
        ldy #>(SCREEN0+9*40+19)
        jsr put_hex_screen

        lda key_wait+0          ; Space is column 7, read bit 4
        and #$10
        beq kt_done
        jmp kt_loop

kt_done:
        lda key_saved_pa
        sta CIA1_PA
        lda key_saved_ddra
        sta CIA1_DDRA
        lda key_saved_ddrb
        sta CIA1_DDRB
        plp
test_keyboard_done:
        rts

; Byte-for-byte scan loop at Metal Dust $0B8C.
scan_exact:
        ldx #$07
        lda #$FE
scan_exact_loop:
        sta CIA1_PA
        pha
        lda CIA1_PB
        sta key_exact,x
        pla
        sec
        rol a
        dex
        bpl scan_exact_loop
        rts

; Four quiet CPU cycles between row select and read.
scan_wait:
        ldx #$07
        lda #$FE
scan_wait_loop:
        sta CIA1_PA
        pha
        nop
        nop
        nop
        nop
        lda CIA1_PB
        sta key_wait,x
        pla
        sec
        rol a
        dex
        bpl scan_wait_loop
        rts

; Read once and discard, then take the value used by software.
scan_double:
        ldx #$07
        lda #$FE
scan_double_loop:
        sta CIA1_PA
        pha
        lda CIA1_PB
        lda CIA1_PB
        sta key_double,x
        pla
        sec
        rol a
        dex
        bpl scan_double_loop
        rts

compare_key_scans:
        ldx #7
cks_loop:
        lda key_exact,x
        cmp key_wait,x
        beq cks_double
        lda #<key_mismatch_wait
        ldy #>key_mismatch_wait
        jsr inc16_sat
cks_double:
        lda key_double,x
        cmp key_wait,x
        beq cks_next
        lda #<key_mismatch_double
        ldy #>key_mismatch_double
        jsr inc16_sat
cks_next:
        dex
        bpl cks_loop
        rts

; ----------------------------------------------------------------------
; Test 2: raster-line timing and a two-phase Metal Dust-style IRQ load.
; ----------------------------------------------------------------------
test_raster:
        jsr prepare_basic_screen
        lda #147
        jsr CHROUT
        lda #0
        sta line_count
        lda #<msg_raster_title
        ldy #>msg_raster_title
        jsr prl
        lda #<msg_raster_wait
        ldy #>msg_raster_wait
        jsr prl

        lda #0
        sta SCPU_NORMAL
        jsr measure_line_period
        jsr measure_irq_path
        jsr restore_entry_speed

        jsr prepare_basic_screen
        lda #147
        jsr CHROUT
        lda #0
        sta line_count
        lda #<msg_raster_result
        ldy #>msg_raster_result
        jsr prl
        lda #<msg_line_minmax
        ldy #>msg_line_minmax
        jsr puts
        lda line_min
        jsr hex8
        jsr space
        lda line_max
        jsr hex8
        jsr newline
        lda #<msg_line_bad
        ldy #>msg_line_bad
        jsr puts
        lda line_bad+1
        jsr hex8
        lda line_bad
        jsr hex8
        lda #<msg_line_hi
        ldy #>msg_line_hi
        jsr puts
        lda line_hi_seen
        jsr hex8
        jsr newline
        lda #<msg_irq_counts
        ldy #>msg_irq_counts
        jsr puts
        lda irq_total+1
        jsr hex8
        lda irq_total
        jsr hex8
        lda #<msg_irq_frames
        ldy #>msg_irq_frames
        jsr puts
        lda irq_frames
        jsr hex8
        jsr newline
        lda #<msg_irq_phase0
        ldy #>msg_irq_phase0
        jsr puts
        lda irq_min0
        jsr hex8
        jsr space
        lda irq_max0
        jsr hex8
        jsr newline
        lda #<msg_irq_phase1
        ldy #>msg_irq_phase1
        jsr puts
        lda irq_min1
        jsr hex8
        jsr space
        lda irq_max1
        jsr hex8
        jsr newline
        jsr newline
        lda #<msg_press
        ldy #>msg_press
        jsr prl
        jsr wait_key
test_raster_done:
        rts

measure_line_period:
        lda #$FF
        sta line_min
        lda #0
        sta line_max
        sta line_bad
        sta line_bad+1
        sta line_hi_seen
        lda #$00
        sta line_left
        lda #$03                ; 768 transitions, over two PAL frames
        sta line_left+1

mlp_loop:
        ; Resynchronise for every sample. Processing the previous result can
        ; take longer than a raster line, so carrying its timestamp forward
        ; would measure skipped lines rather than one complete line.
        lda VIC_RASTER
mlp_first_change:
        cmp VIC_RASTER
        beq mlp_first_change
        pha                     ; balance the two timestamp paths exactly
        lda CIA1_TALO
        sta line_prev_ta
        lda CIA1_TAHI
        sta line_prev_ta+1
        pla                     ; A was the line immediately before the edge
        clc
        adc #1
        sta line_prev_raster
        lda line_prev_raster
mlp_wait:
        cmp VIC_RASTER
        beq mlp_wait
        pha
        lda CIA1_TALO
        sta line_cur_ta
        lda CIA1_TAHI
        sta line_cur_ta+1
        pla
        lda VIC_CTRL1
        and #$80
        beq mlp_hi_clear
        lda line_hi_seen
        ora #$01
        sta line_hi_seen
        bra mlp_capture
mlp_hi_clear:
        lda line_hi_seen
        ora #$02
        sta line_hi_seen
mlp_capture:
        ; Skip only CIA timer reloads. Every accepted sample should be one
        ; 63-cycle PAL or 65-cycle NTSC raster line.
        sec
        lda line_prev_ta
        sbc line_cur_ta
        sta line_delta
        lda line_prev_ta+1
        sbc line_cur_ta+1
        bne mlp_advance
        lda line_delta
        cmp line_min
        bcs mlp_not_min
        sta line_min
mlp_not_min:
        lda line_delta
        cmp line_max
        bcc mlp_check_range
        sta line_max
mlp_check_range:
        lda line_delta
        cmp #55
        bcc mlp_bad
        cmp #76
        bcc mlp_advance
mlp_bad:
        lda #<line_bad
        ldy #>line_bad
        jsr inc16_sat

mlp_advance:
        lda line_left
        bne mlp_dec_low
        dec line_left+1
mlp_dec_low:
        dec line_left
        lda line_left
        ora line_left+1
        beq mlp_done
        jmp mlp_loop
mlp_done:
        rts

measure_irq_path:
        sei
        lda IRQVEC
        sta irq_saved_vec
        lda IRQVEC+1
        sta irq_saved_vec+1
        lda VIC_IRQ_EN
        sta irq_saved_en
        lda VIC_CTRL1
        sta irq_saved_d011
        lda VIC_MEMPTR
        sta irq_saved_d018

        lda #<stress_irq
        sta IRQVEC
        lda #>stress_irq
        sta IRQVEC+1
        lda #0
        sta irq_phase
        sta irq_frames
        sta irq_total
        sta irq_total+1
        lda #$FF
        sta irq_min0
        sta irq_min1
        lda #0
        sta irq_max0
        sta irq_max1
        lda VIC_CTRL1
        and #$7F
        ora #$10
        sta VIC_CTRL1
        lda #$10
        sta VIC_RASTER
        lda #$01
        sta VIC_IRQ_EN
        lda #$FF
        sta VIC_IRQ
        cli

mip_busy:
        ldx #0
mip_copy:
        txa
        eor irq_total
        sta $3000,x
        eor #$5A
        sta $3400,x
        eor #$A5
        sta $3800,x
        inx
        bne mip_copy
        lda irq_frames
        cmp #120
        bcc mip_busy

        sei
        lda #0
        sta VIC_IRQ_EN
        lda #$FF
        sta VIC_IRQ
        lda irq_saved_d011
        sta VIC_CTRL1
        lda irq_saved_d018
        sta VIC_MEMPTR
        lda irq_saved_en
        sta VIC_IRQ_EN
        lda irq_saved_vec
        sta IRQVEC
        lda irq_saved_vec+1
        sta IRQVEC+1
        cli
        rts

stress_irq:
        lda VIC_IRQ
        and #$01
        bne stress_irq_raster
        jmp $EA31
stress_irq_raster:
        lda CIA1_TALO
        ldx irq_phase
        bne stress_irq_phase1
        cmp irq_min0
        bcs sir0_not_min
        sta irq_min0
sir0_not_min:
        cmp irq_max0
        bcc sir0_values
        sta irq_max0
sir0_values:
        ldx #$10
sir0_vic_loop:
        lda irq_vic_template,x
        sta VIC_SPR0_X,x
        dex
        bpl sir0_vic_loop
        lda #$15
        sta VIC_MEMPTR
        lda #$FA
        sta VIC_RASTER
        lda #1
        sta irq_phase
        bra stress_irq_ack

stress_irq_phase1:
        cmp irq_min1
        bcs sir1_not_min
        sta irq_min1
sir1_not_min:
        cmp irq_max1
        bcc sir1_values
        sta irq_max1
sir1_values:
        lda #$17
        sta VIC_CTRL1
        jsr scan_exact
        lda #$10
        sta VIC_RASTER
        lda #0
        sta irq_phase
        inc irq_frames
        lda irq_frames
        cmp #120
        bcc stress_irq_ack
        lda #0                  ; prevent a 241st event before main observes 120
        sta VIC_IRQ_EN

stress_irq_ack:
        inc VIC_IRQ             ; exact 6502 RMW acknowledge used by the game
        inc irq_total
        bne sir_done
        inc irq_total+1
sir_done:
        jmp $EA31

; ----------------------------------------------------------------------
; Test 3: text and sprites in VIC bank 1 under controlled traffic.
; ----------------------------------------------------------------------
test_text_sprites:
        jsr visual_instructions
        lda #0                  ; establish a known-clean retention baseline
        sta SCPU_NORMAL
        sei
        jsr set_vic_bank1
        jsr build_text_display
        lda #$14                ; screen $4400, charset $5000
        sta VIC_MEMPTR
        lda #$1B
        sta VIC_CTRL1
        lda #$08
        sta VIC_CTRL2
        lda #6
        sta VIC_BG
        lda #$FF
        sta VIC_SPR_ENABLE
        cli

        lda #4                  ; purple: true no-write retention interval
        sta VIC_BORDER
        jsr freeze_and_watch

        lda #5                  ; green: static Turbo display
        sta VIC_BORDER
        lda #0
        sta SCPU_TURBO
        lda visual_ticks
        jsr idle_for_ticks

        lda #7                  ; yellow: unrelated RAM writes
        sta VIC_BORDER
        lda visual_ticks
        jsr flood_for_ticks

        lda #2                  ; red: rewrite displayed data
        sta VIC_BORDER
        lda visual_ticks
        jsr text_rewrite_for_ticks

        lda #3                  ; cyan: one rewrite at Normal
        sta VIC_BORDER
        lda #0
        sta SCPU_NORMAL
        jsr build_text_display
        lda #90
        jsr idle_for_ticks

        lda #6                  ; blue: final static hold
        sta VIC_BORDER
        jsr wait_key
        jsr restore_entry_speed
        jsr prepare_basic_screen
test_text_sprites_done:
        rts

build_text_display:
        jsr build_charset
        jsr build_sprites
        ldx #0
btd_screen:
        txa
        sta TEXT_SCREEN+$000,x
        eor #$55
        sta TEXT_SCREEN+$100,x
        eor #$AA
        sta TEXT_SCREEN+$200,x
        eor #$3C
        sta TEXT_SCREEN+$300,x
        txa
        and #$07
        tay
        lda safe_colors,y
        sta COLOR+$000,x
        lda safe_colors+1,y
        sta COLOR+$100,x
        lda safe_colors+2,y
        sta COLOR+$200,x
        lda safe_colors+3,y
        sta COLOR+$300,x
        inx
        bne btd_screen

        ldx #7
btd_pointers:
        txa
        clc
        adc #$70
        sta TEXT_SCREEN+$3F8,x
        lda sprite_x,x
        pha
        txa
        asl a
        tay
        pla
        sta VIC_SPR0_X,y
        lda sprite_y,x
        sta VIC_SPR0_X+1,y
        lda safe_colors,x
        sta VIC_SPR_COLOR,x
        dex
        bpl btd_pointers
        lda #$00
        sta $D010
        lda #0
        sta VIC_SPR_YEXP
        sta VIC_SPR_PRI
        sta VIC_SPR_MC
        sta VIC_SPR_XEXP
        rts

build_charset:
        lda #$50
        sta bc_store+2
        lda #0
        sta build_page
bc_page_loop:
        ldx #0
bc_byte_loop:
        txa
        eor build_page
        clc
        rol a
        eor #$5A
bc_store:
        sta TEXT_CHARSET,x
        inx
        bne bc_byte_loop
        inc bc_store+2
        inc build_page
        lda build_page
        cmp #8
        bne bc_page_loop
        rts

build_sprites:
        ldx #0
bs_loop:
        txa
        and #7
        tay
        lda sprite_pattern,y
        sta TEXT_SPRITES+$000,x
        eor #$FF
        sta TEXT_SPRITES+$100,x
        inx
        bne bs_loop
        rts

text_rewrite_for_ticks:
        sta phase_ticks
        lda $A2
        sta phase_start
trft_loop:
        jsr build_text_display
        lda $A2
        sec
        sbc phase_start
        cmp phase_ticks
        bcc trft_loop
        rts

; ----------------------------------------------------------------------
; Test 4: multicolor bitmap, matrix and color RAM in VIC bank 1.
; No intended color is black or white, making either color an error marker.
; ----------------------------------------------------------------------
test_bitmap:
        jsr visual_instructions
        lda #0                  ; establish a known-clean retention baseline
        sta SCPU_NORMAL
        sei
        jsr set_vic_bank1
        lda #0
        sta VIC_SPR_ENABLE
        jsr build_bitmap_display
        lda #$18                ; screen $4400, bitmap $6000
        sta VIC_MEMPTR
        lda #$3B                ; display on, bitmap mode
        sta VIC_CTRL1
        lda #$18                ; multicolor, 40 columns
        sta VIC_CTRL2
        lda #6
        sta VIC_BG
        cli

        lda #4
        sta VIC_BORDER
        jsr freeze_and_watch

        lda #5
        sta VIC_BORDER
        lda #0
        sta SCPU_TURBO
        lda visual_ticks
        jsr idle_for_ticks

        lda #7
        sta VIC_BORDER
        lda visual_ticks
        jsr flood_for_ticks

        lda #2
        sta VIC_BORDER
        lda visual_ticks
        jsr bitmap_rewrite_for_ticks

        lda #3
        sta VIC_BORDER
        lda #0
        sta SCPU_NORMAL
        jsr build_bitmap_display
        lda #90
        jsr idle_for_ticks

        lda #6
        sta VIC_BORDER
        jsr wait_key
        jsr restore_entry_speed
        jsr prepare_basic_screen
test_bitmap_done:
        rts

build_bitmap_display:
        jsr build_bitmap_bytes
        ldx #0
bbd_matrix:
        lda #$26
        sta BITMAP_SCREEN+$000,x
        lda #$5A
        sta BITMAP_SCREEN+$100,x
        lda #$E3
        sta BITMAP_SCREEN+$200,x
        lda #$7D
        sta BITMAP_SCREEN+$300,x
        lda #4
        sta COLOR+$000,x
        lda #8
        sta COLOR+$100,x
        lda #10
        sta COLOR+$200,x
        lda #13
        sta COLOR+$300,x
        inx
        bne bbd_matrix
        rts

build_bitmap_bytes:
        lda #$60
        sta bbb_store+2
        lda #0
        sta build_page
bbb_page:
        ldx #0
bbb_byte:
        txa
        eor build_page
        and #3
        tay
        lda bitmap_patterns,y
bbb_store:
        sta BITMAP_DATA,x
        inx
        bne bbb_byte
        inc bbb_store+2
        inc build_page
        lda build_page
        cmp #32
        bne bbb_page
        rts

bitmap_rewrite_for_ticks:
        sta phase_ticks
        lda $A2
        sta phase_start
brft_loop:
        jsr build_bitmap_display
        lda $A2
        sec
        sbc phase_start
        cmp phase_ticks
        bcc brft_loop
        rts

; ----------------------------------------------------------------------
; Test 5: Mario's captured unpack primitive filling a real bank-3 bitmap.
; The bitmap's second half crosses RAM under I/O at $D000 exactly as Mario's
; does. The CPU-side verifier checks every generated byte afterward.
; ----------------------------------------------------------------------
test_mario:
        lda #0
        sta mario_stage
        jsr prepare_basic_screen
        lda #147
        jsr CHROUT
        lda #0
        sta line_count
        lda #<msg_mario_title
        ldy #>msg_mario_title
        jsr prl
        lda #<msg_mario_1
        ldy #>msg_mario_1
        jsr prl
        lda #<msg_mario_2
        ldy #>msg_mario_2
        jsr prl
        lda #<msg_mario_3
        ldy #>msg_mario_3
        jsr prl
        jsr wait_key

        inc mario_stage           ; 1: operator prompt complete
        jsr mario_save_workspace
        lda #0
        sta SCPU_NORMAL           ; establish a known-clean retention baseline
        jsr mario_build_display
        inc mario_stage           ; 2: bitmap and matrix built
        jsr mario_verify
        inc mario_stage           ; 3: initial CPU-side verify complete
        lda mario_errors
        ora mario_errors+1
        sta mario_initial_bad

        sei
        jsr set_vic_bank3
        lda #0
        sta VIC_SPR_ENABLE
        lda #$80                ; screen $E000, bitmap $C000
        sta VIC_MEMPTR
        lda #$3B
        sta VIC_CTRL1
        lda #$08                ; hires, 40 columns
        sta VIC_CTRL2
        lda #6
        sta VIC_BG
        cli
        inc mario_stage           ; 4: VIC bank-3 display enabled

        lda #4
        sta VIC_BORDER
        jsr freeze_and_watch
        inc mario_stage           ; 5: no-write retention interval complete

        lda #5
        sta VIC_BORDER
        lda #0
        sta SCPU_TURBO
        lda visual_ticks
        jsr idle_for_ticks
        inc mario_stage           ; 6: Turbo static/core-only interval complete

        lda #7
        sta VIC_BORDER
        lda visual_ticks
        jsr flood_for_ticks
        inc mario_stage           ; 7: unrelated-RAM flood complete

        lda #2
        sta VIC_BORDER
        lda visual_ticks
        jsr mario_rewrite_for_ticks
        inc mario_stage           ; 8: repeated bitmap rewrite complete

        lda #3
        sta VIC_BORDER
        lda #0
        sta SCPU_NORMAL
        jsr mario_unpack_bitmap
        inc mario_stage           ; 9: normal-speed bitmap rewrite complete
        lda #90
        jsr idle_for_ticks
        inc mario_stage           ; 10: final static interval complete

        lda #6
        sta VIC_BORDER
        jsr wait_key
        jsr mario_verify
        inc mario_stage           ; 11: final CPU-side verify complete
        jsr mario_restore_workspace
        inc mario_stage           ; 12: workspace restored
        jsr restore_entry_speed
        jsr prepare_basic_screen

        lda #147
        jsr CHROUT
        lda #0
        sta line_count
        lda #<msg_mario_result
        ldy #>msg_mario_result
        jsr prl
        lda #<msg_mario_initial
        ldy #>msg_mario_initial
        jsr puts
        lda mario_initial_bad
        jsr hex8
        jsr newline
        lda #<msg_mario_errors
        ldy #>msg_mario_errors
        jsr puts
        lda mario_errors+1
        jsr hex8
        lda mario_errors
        jsr hex8
        jsr newline
        lda #<msg_press
        ldy #>msg_press
        jsr prl
        jsr wait_key
test_mario_done:
        rts

mario_save_workspace:
        ldx #mario_kernel_end-mario_kernel-1
msw_kernel:
        lda $0260,x
        sta mario_kernel_backup,x
        lda mario_kernel,x
        sta $0260,x
        dex
        bpl msw_kernel
        ldx #8
msw_zp:
        lda $F7,x
        sta mario_zp_backup,x
        dex
        bpl msw_zp
        rts

mario_restore_workspace:
        ldx #mario_kernel_end-mario_kernel-1
mrw_kernel:
        lda mario_kernel_backup,x
        sta $0260,x
        dex
        bpl mrw_kernel
        ldx #8
mrw_zp:
        lda mario_zp_backup,x
        sta $F7,x
        dex
        bpl mrw_zp
        rts

mario_build_display:
        jsr mario_unpack_bitmap
        php
        sei
        lda #$34
        sta PORT01
        ldx #0
mbd_matrix:
        lda #$26
        sta MARIO_SCREEN+$000,x
        lda #$5A
        sta MARIO_SCREEN+$100,x
        lda #$E3
        sta MARIO_SCREEN+$200,x
        lda #$7D
        sta MARIO_SCREEN+$300,x
        inx
        bne mbd_matrix
        lda #$37
        sta PORT01
        plp
        rts

mario_unpack_bitmap:
        php
        sei
        ; $0260 overlaps live KERNAL tables. Mario owns that workspace, but
        ; this harness leaves the KERNAL IRQ running between passes, so renew
        ; the captured helper immediately before executing it.
        ldx #mario_kernel_end-mario_kernel-1
mub_install:
        lda mario_kernel,x
        sta $0260,x
        dex
        bpl mub_install
        lda #$34                ; all RAM, including RAM under I/O
        sta PORT01
        lda #<MARIO_BITMAP
        sta $F9
        lda #>MARIO_BITMAP
        sta $FA
        lda #$A0                ; 4000 calls x 2 bytes = 8000 bytes
        sta mario_count
        lda #$0F
        sta mario_count+1
mub_loop:
        ldy #0
        jsr $0260
        clc
        lda $F9
        adc #2
        sta $F9
        bcc mub_no_carry
        inc $FA
mub_no_carry:
        lda mario_count
        bne mub_dec_low
        dec mario_count+1
mub_dec_low:
        dec mario_count
        lda mario_count
        ora mario_count+1
        bne mub_loop
        lda #$37
        sta PORT01
        plp
        rts

mario_verify:
        php
        sei
        lda #$34
        sta PORT01
        lda #<MARIO_BITMAP
        sta $F9
        lda #>MARIO_BITMAP
        sta $FA
        lda #$40                ; 8000 bytes = $1F40
        sta mario_count
        lda #$1F
        sta mario_count+1
        lda #$96
        sta mario_expect
        lda #0
        sta mario_errors
        sta mario_errors+1
mv_loop:
        ldy #0
        lda ($F9),y
        cmp mario_expect
        beq mv_match
        lda #<mario_errors
        ldy #>mario_errors
        jsr inc16_sat
mv_match:
        lda mario_expect
        eor #$FF                ; $96 <-> $69
        sta mario_expect
        inc $F9
        bne mv_no_carry
        inc $FA
mv_no_carry:
        lda mario_count
        bne mv_dec_low
        dec mario_count+1
mv_dec_low:
        dec mario_count
        lda mario_count
        ora mario_count+1
        bne mv_loop
        lda #$37
        sta PORT01
        plp
        rts

mario_rewrite_for_ticks:
        sta phase_ticks
        lda $A2
        sta phase_start
mrft_loop:
        jsr mario_unpack_bitmap
        lda $A2
        sec
        sbc phase_start
        cmp phase_ticks
        bcc mrft_loop
        rts

; This byte image is the operation first found diverging in Mario's loader.
; It executes at $0260 and emits $96,$69 through ($F9),Y.
mario_kernel:
        .byte $A9,$96,$85,$FD,$18,$A9,$00
        .byte $06,$FD,$2A,$06,$FD,$2A,$06,$FD,$2A,$06,$FD,$2A
        .byte $06,$FD,$2A,$06,$FD,$2A,$06,$FD,$2A,$06,$FD,$2A
        .byte $91,$F9,$C8
        .byte $A9,$69,$85,$FD,$18,$A9,$00
        .byte $06,$FD,$2A,$06,$FD,$2A,$06,$FD,$2A,$06,$FD,$2A
        .byte $06,$FD,$2A,$06,$FD,$2A,$06,$FD,$2A,$06,$FD,$2A
        .byte $91,$F9,$60
mario_kernel_end:

; ----------------------------------------------------------------------
; Shared visual workloads and machine-state helpers.
; ----------------------------------------------------------------------
visual_instructions:
        jsr prepare_basic_screen
        lda #147
        jsr CHROUT
        lda #0
        sta line_count
        lda #<msg_visual_title
        ldy #>msg_visual_title
        jsr prl
        lda #<msg_visual_purple
        ldy #>msg_visual_purple
        jsr prl
        lda #<msg_visual_green
        ldy #>msg_visual_green
        jsr prl
        lda #<msg_visual_yellow
        ldy #>msg_visual_yellow
        jsr prl
        lda #<msg_visual_red
        ldy #>msg_visual_red
        jsr prl
        lda #<msg_visual_cyan
        ldy #>msg_visual_cyan
        jsr prl
        lda #<msg_visual_blue
        ldy #>msg_visual_blue
        jsr prl
        jsr newline
        lda #<msg_visual_note
        ldy #>msg_visual_note
        jsr prl
        jsr wait_key
        rts

; Stop the accelerated CPU and all target-side mirror writes for roughly
; 4.5 minutes. CIA2 Timer A free-runs and Timer B counts its underflows, then
; raises the sole enabled NMI to release WAI. The displayed VIC image stays
; live throughout, making this a direct DRAM-retention/refresh observation.
freeze_and_watch:
        php
        sei
        lda PORT01
        sta freeze_saved_01
        lda CIA2_TALO
        sta freeze_saved_ta
        lda CIA2_TAHI
        sta freeze_saved_ta+1
        lda $DD06
        sta freeze_saved_tb
        lda $DD07
        sta freeze_saved_tb+1
        lda $DD0E
        sta freeze_saved_cra
        lda $DD0F
        sta freeze_saved_crb

        lda #$35
        sta PORT01
        lda $FFFA
        sta freeze_saved_vec
        lda $FFFB
        sta freeze_saved_vec+1
        lda #<freeze_nmi
        sta $FFFA
        lda #>freeze_nmi
        sta $FFFB

        lda #$7F
        sta $DC0D              ; no maskable wakeups or target-side writes
        sta $DD0D
        lda $DC0D
        lda $DD0D
        lda #$FF
        sta CIA2_TALO
        sta CIA2_TAHI
        lda #<FREEZE_TB
        sta $DD06
        lda #>FREEZE_TB
        sta $DD07
        lda #$82
        sta $DD0D
        lda freeze_saved_crb
        and #$80
        ora #$59               ; Timer B: one-shot, count Timer A underflows
        sta $DD0F
        lda freeze_saved_cra
        and #$80
        ora #$11               ; Timer A: continuous, force load, start
        sta $DD0E
        lda #0
        sta freeze_done
        wai

        ; Ignore any non-timer wake and wait until our deadman has fired.
freeze_wait_done:
        lda freeze_done
        beq freeze_wait_done
        sei
        lda #$7F
        sta $DD0D
        lda $DD0D
        lda freeze_saved_cra
        and #$FE
        sta $DD0E
        lda freeze_saved_crb
        and #$FE
        sta $DD0F
        lda freeze_saved_ta
        sta CIA2_TALO
        lda freeze_saved_ta+1
        sta CIA2_TAHI
        lda freeze_saved_tb
        sta $DD06
        lda freeze_saved_tb+1
        sta $DD07
        lda freeze_saved_crb
        sta $DD0F
        lda freeze_saved_cra
        sta $DD0E
        lda freeze_saved_vec
        sta $FFFA
        lda freeze_saved_vec+1
        sta $FFFB
        lda freeze_saved_01
        sta PORT01
        lda #$81               ; restore the KERNAL's CIA1 Timer A IRQ
        sta $DC0D
        plp
        rts

freeze_nmi:
        pha
        lda $DD0D
        and #$02
        beq freeze_nmi_other
        lda #1
        sta freeze_done
freeze_nmi_other:
        pla
        rti

idle_for_ticks:
        sta phase_ticks
        lda $A2
        sta phase_start
ift_loop:
        lda $A2
        sec
        sbc phase_start
        cmp phase_ticks
        bcc ift_loop
        rts

flood_for_ticks:
        sta phase_ticks
        lda $A2
        sta phase_start
fft_loop:
        jsr flood_unrelated_ram
        lda $A2
        sec
        sbc phase_start
        cmp phase_ticks
        bcc fft_loop
        rts

; 8192 stores under BASIC ROM. They are not part of any displayed bank-1
; or bank-3 object, so corruption during this phase is bus contention rather
; than a bad destination address in the test itself.
flood_unrelated_ram:
        inc flood_value
        ldx #0
fur_loop:
        txa
        eor flood_value
        sta $A000,x
        sta $A100,x
        sta $A200,x
        sta $A300,x
        sta $A400,x
        sta $A500,x
        sta $A600,x
        sta $A700,x
        sta $A800,x
        sta $A900,x
        sta $AA00,x
        sta $AB00,x
        sta $AC00,x
        sta $AD00,x
        sta $AE00,x
        sta $AF00,x
        sta $B000,x
        sta $B100,x
        sta $B200,x
        sta $B300,x
        sta $B400,x
        sta $B500,x
        sta $B600,x
        sta $B700,x
        sta $B800,x
        sta $B900,x
        sta $BA00,x
        sta $BB00,x
        sta $BC00,x
        sta $BD00,x
        sta $BE00,x
        sta $BF00,x
        inx
        bne fur_loop
        rts

set_vic_bank1:
        lda CIA2_DDRA
        ora #$03
        sta CIA2_DDRA
        lda CIA2_PA
        and #$FC
        ora #$02                ; inverted VIC bank select: $4000-$7FFF
        sta CIA2_PA
        rts

set_vic_bank3:
        lda CIA2_DDRA
        ora #$03
        sta CIA2_DDRA
        lda CIA2_PA
        and #$FC                ; inverted VIC bank select: $C000-$FFFF
        sta CIA2_PA
        rts

prepare_basic_screen:
        sei
        lda #$37
        sta PORT01
        lda #0
        sta VIC_IRQ_EN
        lda #$FF
        sta VIC_IRQ
        lda saved_ddra
        ora #$03
        sta CIA2_DDRA
        lda saved_dd00
        and #$FC
        ora #$03
        sta CIA2_PA             ; VIC bank 0
        lda #0
        sta VIC_SPR_ENABLE
        sta VIC_SPR_YEXP
        sta VIC_SPR_PRI
        sta VIC_SPR_MC
        sta VIC_SPR_XEXP
        lda #$1B
        sta VIC_CTRL1
        lda #$C8
        sta VIC_CTRL2
        lda #$15
        sta VIC_MEMPTR
        lda #14
        sta VIC_BORDER
        lda #6
        sta VIC_BG
        cli
        rts

save_machine:
        lda PORT01
        sta saved_01
        lda SCPU_SPEED
        sta saved_speed
        lda CIA2_PA
        sta saved_dd00
        lda CIA2_DDRA
        sta saved_ddra
        lda CIA1_PA
        sta saved_dc00
        lda CIA1_DDRA
        sta saved_dc02
        lda CIA1_DDRB
        sta saved_dc03
        lda VIC_CTRL1
        sta saved_d011
        lda VIC_CTRL2
        sta saved_d016
        lda VIC_MEMPTR
        sta saved_d018
        lda VIC_IRQ_EN
        sta saved_d01a
        lda VIC_SPR_ENABLE
        sta saved_d015
        lda VIC_BORDER
        sta saved_d020
        lda VIC_BG
        sta saved_d021
        lda IRQVEC
        sta saved_irqvec
        lda IRQVEC+1
        sta saved_irqvec+1
        rts

restore_machine:
        lda #$37
        sta PORT01
        lda #0
        sta VIC_IRQ_EN
        lda #$FF
        sta VIC_IRQ
        lda saved_irqvec
        sta IRQVEC
        lda saved_irqvec+1
        sta IRQVEC+1
        lda saved_dd00
        sta CIA2_PA
        lda saved_ddra
        sta CIA2_DDRA
        lda saved_dc00
        sta CIA1_PA
        lda saved_dc02
        sta CIA1_DDRA
        lda saved_dc03
        sta CIA1_DDRB
        lda saved_d011
        sta VIC_CTRL1
        lda saved_d016
        sta VIC_CTRL2
        lda saved_d018
        sta VIC_MEMPTR
        lda saved_d015
        sta VIC_SPR_ENABLE
        lda saved_d020
        sta VIC_BORDER
        lda saved_d021
        sta VIC_BG
        lda saved_d01a
        sta VIC_IRQ_EN
        jsr restore_entry_speed
        lda saved_01
        sta PORT01
        rts

restore_entry_speed:
        lda saved_speed
        and #$C0
        beq res_turbo
        lda #0
        sta SCPU_NORMAL
        rts
res_turbo:
        lda #0
        sta SCPU_TURBO
        rts

; Increment the little-endian word at Y:A unless already $FFFF.
inc16_sat:
        sta PTRLO
        sty PTRHI
        ldy #0
        lda (PTRLO),y
        cmp #$FF
        bne i16_inc
        iny
        lda (PTRLO),y
        cmp #$FF
        beq i16_done
i16_inc:
        ldy #0
        lda (PTRLO),y
        clc
        adc #1
        sta (PTRLO),y
        bcc i16_done
        iny
        lda (PTRLO),y
        adc #0
        sta (PTRLO),y
i16_done:
        rts

; Put A as two screen-code hex digits at address Y:X.
put_hex_screen:
        stx phs_store_hi+1
        sty phs_store_hi+2
        stx phs_store_lo+1
        sty phs_store_lo+2
        inc phs_store_lo+1      ; low digit lands at addr+1
        bne phs_hi
        inc phs_store_lo+2
phs_hi:
        pha
        lsr a
        lsr a
        lsr a
        lsr a
        tax
        lda hex_screen,x
phs_store_hi:
        sta $FFFF
        pla
        and #$0F
        tax
        lda hex_screen,x
phs_store_lo:
        sta $FFFF
        rts

        .include "common.inc"

; ----------------------------------------------------------------------
; Data
; ----------------------------------------------------------------------
saved_p:        .byte 0
saved_01:       .byte 0
saved_speed:    .byte 0
saved_dd00:     .byte 0
saved_ddra:     .byte 0
saved_dc00:     .byte 0
saved_dc02:     .byte 0
saved_dc03:     .byte 0
saved_d011:     .byte 0
saved_d016:     .byte 0
saved_d018:     .byte 0
saved_d01a:     .byte 0
saved_d015:     .byte 0
saved_d020:     .byte 0
saved_d021:     .byte 0
saved_irqvec:   .word 0

key_saved_pa:   .byte 0
key_saved_ddra: .byte 0
key_saved_ddrb: .byte 0
key_exact:      .fill 8, $FF
key_wait:       .fill 8, $FF
key_double:     .fill 8, $FF
key_mismatch_wait:   .word 0
key_mismatch_double: .word 0
; Per-row EXACT!=WAIT mismatch counters (D = matrix index 5, G = index 4).
mm_d_ew:        .word 0
mm_g_ew:        .word 0
; Held snapshots. dh_* = captured while D's column (idx5) reads pressed;
; gh_* = while G's column (idx4) reads pressed. Within each, ..de/dw/dd is the
; D-column read (exact/wait/double) and ..ge/gw/gd is the G-column read, so a
; swap (D's press lighting the G column, or vice versa) is visible after release.
dh_de:  .byte $FF
dh_dw:  .byte $FF
dh_dd:  .byte $FF
dh_ge:  .byte $FF
dh_gw:  .byte $FF
dh_gd:  .byte $FF
gh_de:  .byte $FF
gh_dw:  .byte $FF
gh_dd:  .byte $FF
gh_ge:  .byte $FF
gh_gw:  .byte $FF
gh_gd:  .byte $FF
; CIA1 register read-back, to prove whether the setup writes commit.
rb_ddra: .byte 0
rb_ddrb: .byte 0
rb_pa:   .byte 0

line_min:       .byte 0
line_max:       .byte 0
line_bad:       .word 0
line_hi_seen:   .byte 0
line_left:      .word 0
line_prev_raster: .byte 0
line_cur_raster:  .byte 0
line_prev_ta:   .word 0
line_cur_ta:    .word 0
line_delta:     .byte 0

irq_saved_vec:  .word 0
irq_saved_en:   .byte 0
irq_saved_d011: .byte 0
irq_saved_d018: .byte 0
irq_phase:      .byte 0
irq_frames:     .byte 0
irq_total:      .word 0
irq_min0:       .byte 0
irq_max0:       .byte 0
irq_min1:       .byte 0
irq_max1:       .byte 0

phase_ticks:    .byte 0
phase_start:    .byte 0
visual_ticks:   .byte DEFAULT_VISUAL_TICKS
flood_value:    .byte 0
build_page:     .byte 0
freeze_saved_01:  .byte 0
freeze_saved_ta:  .word 0
freeze_saved_tb:  .word 0
freeze_saved_cra: .byte 0
freeze_saved_crb: .byte 0
freeze_saved_vec: .word 0
freeze_done:      .byte 0

mario_count:    .word 0
mario_expect:   .byte 0
mario_errors:   .word 0
mario_initial_bad: .byte 0
mario_stage:     .byte 0
mario_kernel_backup:
        .fill mario_kernel_end-mario_kernel, 0
mario_zp_backup:
        .fill 9, 0

hex_screen:
        .byte $30,$31,$32,$33,$34,$35,$36,$37,$38,$39
        .byte $01,$02,$03,$04,$05,$06
safe_colors:
        .byte 2,5,7,8,10,13,14,4,2,5,7
sprite_x:
        .byte 48,96,144,192,48,96,144,192
sprite_y:
        .byte 70,70,70,70,160,160,160,160
sprite_pattern:
        .byte $81,$42,$24,$18,$18,$24,$42,$81
bitmap_patterns:
        .byte $1B,$6C,$B1,$C6
irq_vic_template:
        .byte 24,55,64,55,104,55,144,55
        .byte 184,55,224,55,8,56,48,56
        .byte 0

msg_title:      .text "C64 VIC/CIA BUS STRESS",0
msg_menu1:      .text "1  CIA D/G TURNAROUND",0
msg_menu2:      .text "2  RASTER + IRQ TIMING",0
msg_menu3:      .text "3  TEXT + SPRITE STRESS",0
msg_menu4:      .text "4  BITMAP + COLOR STRESS",0
msg_menu5:      .text "5  MARIO BANK-3 PATH",0
msg_menuq:      .text "Q  RESTORE AND EXIT",0

msg_kt0:  .text "CIA1 KBD  BOTH PORTS EMPTY",0
msg_kt1:  .text "DDRA=00 DDRB=00 PA=00",0
msg_kt2:  .text "        EXACT WAIT DBL",0
msg_kt3:  .text "LIVE C2 00   00   00",0
msg_kt4:  .text "LIVE C3 00   00   00",0
msg_kt5:  .text "DHLD C2 00   00   00",0
msg_kt6:  .text "DHLD C3 00   00   00",0
msg_kt7:  .text "GHLD C2 00   00   00",0
msg_kt8:  .text "GHLD C3 00   00   00",0
msg_kt9:  .text "C2 EW=0000 C3 EW=0000",0
msg_kt10: .text "HOLD D,G  SPACE=EXIT",0

msg_raster_title:  .text "C64 RASTER/CIA TIMING",0
msg_raster_wait:   .text "MEASURING AT 1 MHZ...",0
msg_raster_result: .text "RESULTS (COMPARE ALL THREE SYSTEMS)",0
msg_line_minmax:   .text "LINE CIA-TICKS MIN/MAX $",0
msg_line_bad:      .text "OUTSIDE 55..75 $",0
msg_line_hi:       .text "  D011 HI $",0
msg_irq_counts:    .text "IRQ EVENTS $",0
msg_irq_frames:    .text " FRAMES $",0
msg_irq_phase0:    .text "IRQ $10 TIMER-LO MIN/MAX $",0
msg_irq_phase1:    .text "IRQ $FA TIMER-LO MIN/MAX $",0

msg_visual_title:  .text "WATCH THE PICTURE THROUGH 6 PHASES",0
msg_visual_purple: .text "PURPLE WAI 4.5M: NO CPU/MIRROR WRITES",0
msg_visual_green:  .text "GREEN  TURBO STATIC",0
msg_visual_yellow: .text "YELLOW TURBO UNRELATED RAM WRITES",0
msg_visual_red:    .text "RED    TURBO DISPLAY REWRITES",0
msg_visual_cyan:   .text "CYAN   NORMAL DISPLAY REWRITE",0
msg_visual_blue:   .text "BLUE   FINAL HOLD; PRESS A KEY",0
msg_visual_note:   .text "REPORT FIRST PHASE WITH ANY DEFECT",0

msg_mario_title:   .text "MARIO BANK-3 UNPACK/FETCH PATH",0
msg_mario_1:       .text "ASL DP + ROL A WRITES $C000-$DF3F",0
msg_mario_2:       .text "$D000 HALF IS RAM WITH I/O OUT",0
msg_mario_3:       .text "PRESS KEY; WATCH PHASE COLORS",0
msg_mario_result:  .text "MARIO CPU-SIDE VERIFY",0
msg_mario_initial: .text "INITIAL BAD FLAG $",0
msg_mario_errors:  .text "FINAL BAD BYTES $",0
msg_press:         .text "PRESS A KEY",0

        .cerror * > $4000, "VICSTRESS64 code overlaps its display RAM"
