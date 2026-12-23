; ======================================================================
; mdsync64.asm - Metal Dust's intro raster-phase search, isolated
; 64tass source.  Load address $2000, run with SYS 8192.  C64 mode.
;
;   LOAD"MDSYNC64",8,1
;   SYS 8192
;
; WHY THIS TEST EXISTS
;
; Metal Dust freezes on this hardware at the hand-over from its loader to
; the Protovision intro.  The frozen code (bank 0 $080A-$0848, taken from
; the FPGA RAM capture) is a cycle-exact raster-phase search: request
; 1 MHz, detect PAL/NTSC, then
;
;       wait for raster $FE
;       delay a calibrated ~64 cycles
;       verify the raster is STILL $FE      - else retry next frame
;
; On NTSC the two reads are 64 cycles apart against a 65-cycle line, so
; the verify only passes when the poll caught cycle 0 of line $FE.  The
; routine relies on the entry phase walking a little each retry until it
; lands there; a 6510 converges within a handful of frames.
;
; This program runs THAT loop, byte for byte, with nothing added inside
; it.  The timed section is left untouched; the instrumentation lives
; around it:
;
;   - CIA2's timers are a deadman.  Timer B counts Timer A underflows
;     and raises an NMI after ~10 s, which abandons the search and
;     reports FAIL.  On success the remaining counts give the elapsed
;     time, and one retry costs one frame, so elapsed frames ~= retries.
;   - The IRQ and NMI vectors live in RAM under the KERNAL: the game runs
;     with $01=$35 and I clear, and so does this.  Any interrupt that is
;     not the deadman is counted as spurious and dismissed.
;
; Two passes:
;   A  as the game does it - STA $D07A first, so the search runs at 1 MHz
;      after a stretch of 20 MHz execution.  This is the configuration
;      that fails with the game.
;   B  the same search without $D07A, at whatever speed the switch gives.
;
; A healthy machine passes both within a few frames.  If A hits the
; deadman and B converges, the turbo-on/turbo-off split is reproduced
; here, without the game, in a form that can be run after every build.
;
; The game's own PAL/NTSC verdict is printed next to the KERNAL's ($02A6).
; They should agree; if they do not, the timing-based detect misfired.
;
; Output is paged - nothing scrolls without a keypress.
; ======================================================================

        .cpu "65816"

        * = $2000

D011            = $D011
D012            = $D012
D015            = $D015
D019            = $D019
D01A            = $D01A
CIA1_PA         = $DC00
CIA1_TALO       = $DC04
CIA1_TAHI       = $DC05
CIA1_ICR        = $DC0D
CIA1_CRA        = $DC0E
CIA2_TALO       = $DD04
CIA2_TAHI       = $DD05
CIA2_TBLO       = $DD06
CIA2_TBHI       = $DD07
CIA2_ICR        = $DD0D
CIA2_CRA        = $DD0E
CIA2_CRB        = $DD0F
SCPU_NORMAL     = $D07A
SCPU_TURBO      = $D07B
SCPU_SPEED      = $D0B8
NMI_RAM         = $FFFA
IRQ_RAM         = $FFFE
KERNAL_PAL      = $02A6         ; 0 = NTSC, 1 = PAL, set by the KERNAL at reset

DEADMAN_B       = 156           ; Timer A underflows of 65536 cycles: ~10 s

FRAME_NTSC      = 17095         ; 263 lines x 65 cycles
FRAME_PAL       = 19656         ; 312 lines x 63 cycles

start:
        lda #147
        jsr CHROUT
        lda #0
        sta line_count

        lda #<msg_title
        ldy #>msg_title
        jsr prl
        jsr newline

        lda SCPU_SPEED
        sta speed_entry
        lda #<msg_speed
        ldy #>msg_speed
        jsr puts
        lda speed_entry
        jsr hex8
        jsr newline
        jsr newline

        ; Pass A: the game's sequence, STA $D07A included.
        lda #1
        sta mode
        lda #<msg_pass_a
        ldy #>msg_pass_a
        jsr prl
        jsr run_search
        jsr report

        ; Pass B: the identical search without the 1 MHz request.
        lda #0
        sta mode
        lda #<msg_pass_b
        ldy #>msg_pass_b
        jsr prl
        jsr run_search
        jsr report

        jsr newline
        lda #<msg_done
        ldy #>msg_done
        jsr prl
        jsr wait_key
        rts

; ----------------------------------------------------------------------
; run_search - one complete pass.  Sets result, std_flag, spur_irq,
; spur_nmi, tb_left and ta_left.  Everything it disturbs is put back.
; ----------------------------------------------------------------------
run_search:
        sei

        lda $01
        sta saved_01
        lda D011
        sta saved_d011
        lda D01A
        sta saved_d01a
        lda D015
        sta saved_d015
        lda CIA2_CRA
        sta saved_cra
        lda CIA2_CRB
        sta saved_crb
        lda CIA2_TALO
        sta saved_ta
        lda CIA2_TAHI
        sta saved_ta+1
        lda CIA2_TBLO
        sta saved_tb
        lda CIA2_TBHI
        sta saved_tb+1

        ; The vectors live in RAM under the KERNAL.  Reading that RAM needs
        ; the ROM out of the way; the writes below land in RAM regardless.
        lda #$35
        sta $01
        ldx #5
sv_vec:
        lda NMI_RAM,x
        sta saved_vec,x
        dex
        bpl sv_vec

        ; Install ours while the ROM is still out, so no memory model can
        ; route these stores anywhere but the RAM the vectors are read from.
        lda #<nmi_entry
        sta NMI_RAM
        lda #>nmi_entry
        sta NMI_RAM+1
        lda #<irq_entry
        sta IRQ_RAM
        lda #>irq_entry
        sta IRQ_RAM+1
        lda saved_01
        sta $01

        lda #0
        sta spur_irq
        sta spur_nmi
        sta result
        sta D01A                ; the game arrives with raster IRQs off
        lda #$FF
        sta D019                ; and nothing latched

        ; Deadman.  Timer A free-runs from $FFFF; Timer B counts its
        ; underflows once and raises NMI when it runs out.  B is started
        ; first so it is already counting when A begins.
        lda #$7F
        sta CIA2_ICR
        lda CIA2_ICR
        lda #$FF
        sta CIA2_TALO
        sta CIA2_TAHI
        lda #DEADMAN_B
        sta CIA2_TBLO
        lda #0
        sta CIA2_TBHI
        lda #$82
        sta CIA2_ICR
        lda saved_crb
        and #$80
        ora #$59                ; one-shot, force load, count A underflows, start
        sta CIA2_CRB
        lda saved_cra
        and #$80
        ora #$11                ; continuous, force load, start
        sta CIA2_CRA

        ; ---- Metal Dust $080A-$0848 ---------------------------------
        ; From here to 'converged' the bytes match the capture, except
        ; the $D07A store (pass B skips it) and the address of the
        ; PAL/NTSC flag, which the game keeps at $2800.
        lda mode
        beq no_slow
        sta SCPU_NORMAL         ; 8D 7A D0  request 1 MHz
no_slow:
        lda #$7F
        sta CIA1_ICR            ; 8D 0D DC  mask every CIA1 source
        sta CIA1_PA             ; 8D 00 DC
        lda #$35
        sta $01                 ; 85 01     I/O in, both ROMs out
        ldx #$00
        stx D015                ; 8E 15 D0  sprites off
        cli                     ; the game runs all of this with I clear

        ; PAL/NTSC: wait for the frame wrap and see whether the last line
        ; before it read $37 (PAL, line $137).
detect:
        lda D012                ; AD 12 D0
det_w:
        cmp D012                ; CD 12 D0
        beq det_w               ; F0 FB
        bmi detect              ; 30 F6
        cmp #$37                ; C9 37
        beq det_ok              ; F0 01
        dex                     ; CA        X = $FF: NTSC
det_ok:
        stx std_flag            ; 8E xx xx  (game: STX $2800)

        ; The search.  Do not add, remove or reorder anything in here.
        lda #$FE                ; A9 FE
poll:
        cmp D012                ; CD 12 D0  4
        bne poll                ; D0 FB     3 taken / 2
        ldy #$09                ; A0 09     2
delay:
        dey                     ; 88        2  } x9 = 44
        bne delay               ; D0 FD     3  }
        lda std_flag            ; AD xx xx  4
        .byte $D0, $00          ; BNE *+2   3 on NTSC (Z clear), 2 on PAL
        .byte $D0, $00          ; BNE *+2   the game's NTSC padding
        lda #$FE                ; A9 FE     2
        cmp D012                ; CD 12 D0  4  read lands 64 cycles after the poll's (NTSC)
        bne poll                ; D0 E8     retry: back to the poll, A still $FE

        ; Converged.  The game's next steps, kept so the same writes happen.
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
        sty CIA1_TAHI           ; Y = 0 after the delay loop
        lda std_flag
        and #$02
        clc
        adc #$3E                ; 62 (PAL) / 64 (NTSC): one raster line per period
        sta CIA1_TALO
        lda #$11
        sta CIA1_CRA
wait_hi:
        bit D011
        bpl wait_hi             ; raster >= 256
        lda #$1B
        sta D011
        ; ---- end of the captured sequence -----------------------------

        sei
        lda #1
        sta result
        bra finish

; Deadman NMI, or a spurious one.  Timer B's flag says which.
nmi_entry:
        pha
        lda CIA2_ICR            ; the read acknowledges
        and #$02
        bne deadman
        inc spur_nmi
        pla
        rti
deadman:
        pla                     ; our push, then the interrupted P and PC:
        pla                     ; the search is abandoned, not resumed
        pla
        pla
        sei
        lda #0
        sta result
        jmp finish              ; NOT a fall-through: irq_entry sits below

; IRQ with I clear and the KERNAL out: nothing should get here.
irq_entry:
        pha
        inc spur_irq
        lda CIA1_ICR            ; acknowledge whatever it was
        pla
        rti

finish:
        ; How far the deadman had got, before it is stopped.
        lda CIA2_TBLO
        sta tb_left
        lda CIA2_TALO
        sta ta_left
        lda CIA2_TAHI
        sta ta_left+1

        ; CIA2 back as found.
        lda #$7F
        sta CIA2_ICR
        lda CIA2_ICR
        lda saved_cra
        and #$FE
        sta CIA2_CRA
        lda saved_crb
        and #$FE
        sta CIA2_CRB
        lda saved_ta
        sta CIA2_TALO
        lda saved_ta+1
        sta CIA2_TAHI
        lda saved_tb
        sta CIA2_TBLO
        lda saved_tb+1
        sta CIA2_TBHI
        lda saved_crb
        sta CIA2_CRB
        lda saved_cra
        sta CIA2_CRA

        ; CIA1: the captured code retargets Timer A to one raster line.
        ; The KERNAL's jiffy period is put back from its own PAL/NTSC flag,
        ; then its interrupt re-enabled.
        lda #$7F
        sta CIA1_ICR
        lda CIA1_ICR
        ldx #$25
        ldy #$40                ; NTSC $4025
        lda KERNAL_PAL
        beq c1_set
        ldx #$95
        ldy #$42                ; PAL $4295
c1_set:
        stx CIA1_TALO
        sty CIA1_TAHI
        lda #$11
        sta CIA1_CRA
        lda #$81
        sta CIA1_ICR

        ldx #5
rs_vec:
        lda saved_vec,x
        sta NMI_RAM,x
        dex
        bpl rs_vec

        lda saved_d015
        sta D015
        lda saved_d011
        sta D011
        lda #$FF
        sta D019
        lda saved_d01a
        sta D01A
        lda saved_01
        sta $01

        ; Speed: only pass A asked for 1 MHz.  Undo it, unless software
        ; 1 MHz was already on when the program started.
        lda mode
        beq sp_done
        lda speed_entry
        bmi sp_done             ; bit 7: soft 1 MHz already set
        sta SCPU_TURBO
sp_done:
        cli
        rts

; ----------------------------------------------------------------------
; report - one pass's verdict and numbers, five counted lines.
; ----------------------------------------------------------------------
report:
        lda #<msg_std
        ldy #>msg_std
        jsr puts
        lda std_flag
        jsr hex8
        lda #<msg_std2
        ldy #>msg_std2
        jsr puts
        lda KERNAL_PAL
        jsr hex8
        jsr newline

        lda #<msg_result
        ldy #>msg_result
        jsr puts
        lda result
        beq rp_fail
        lda #<msg_converged
        ldy #>msg_converged
        jsr prl
        bra rp_elapsed
rp_fail:
        lda #<msg_deadman
        ldy #>msg_deadman
        jsr prl

rp_elapsed:
        ; elapsed = (DEADMAN_B - tb_left) * 65536 + (65535 - ta_left),
        ; 24 bits, then divided down to frames by repeated subtraction.
        lda #DEADMAN_B
        sec
        sbc tb_left
        sta el+2
        lda #$FF
        sec
        sbc ta_left
        sta el
        lda #$FF
        sbc ta_left+1
        sta el+1

        ldx #<FRAME_NTSC
        ldy #>FRAME_NTSC
        lda KERNAL_PAL
        beq fpf_set
        ldx #<FRAME_PAL
        ldy #>FRAME_PAL
fpf_set:
        stx fpf
        sty fpf+1

        lda #0
        sta dec_val
        sta dec_val+1
fr_loop:
        lda el+2
        bne fr_sub              ; >= 65536, certainly >= one frame
        lda el+1
        cmp fpf+1
        bcc fr_done
        bne fr_sub
        lda el
        cmp fpf
        bcc fr_done
fr_sub:
        sec
        lda el
        sbc fpf
        sta el
        lda el+1
        sbc fpf+1
        sta el+1
        lda el+2
        sbc #0
        sta el+2
        inc dec_val
        bne fr_loop
        inc dec_val+1
        bra fr_loop
fr_done:
        lda #<msg_frames
        ldy #>msg_frames
        jsr puts
        jsr print_dec
        lda #<msg_frames2
        ldy #>msg_frames2
        jsr prl

        lda #<msg_raw
        ldy #>msg_raw
        jsr puts
        lda tb_left
        jsr hex8
        jsr space
        lda ta_left
        ldx ta_left+1
        jsr hex16
        jsr newline

        lda #<msg_spur
        ldy #>msg_spur
        jsr puts
        lda spur_irq
        jsr hex8
        jsr space
        lda spur_nmi
        jsr hex8
        jsr newline
        rts

; ----------------------------------------------------------------------

        .include "common.inc"

; ----------------------------------------------------------------------
; Data
; ----------------------------------------------------------------------

mode:           .byte 0         ; 1 = STA $D07A before the search
result:         .byte 0         ; 1 = converged, 0 = deadman
std_flag:       .byte 0         ; the game's verdict: $00 PAL, $FF NTSC
spur_irq:       .byte 0
spur_nmi:       .byte 0
speed_entry:    .byte 0
tb_left:        .byte 0
ta_left:        .word 0
el:             .fill 3, 0
fpf:            .word 0

saved_01:       .byte 0
saved_d011:     .byte 0
saved_d01a:     .byte 0
saved_d015:     .byte 0
saved_cra:      .byte 0
saved_crb:      .byte 0
saved_ta:       .word 0
saved_tb:       .word 0
saved_vec:      .fill 6, 0

msg_title:      .text "METAL DUST RASTER SYNC - ISOLATED", 0
msg_speed:      .text "$D0B8 AT ENTRY: $", 0
msg_pass_a:     .text "A: STA $D07A, THEN SEARCH AT 1MHZ", 0
msg_pass_b:     .text "B: SEARCH AT SWITCH SPEED", 0
msg_std:        .text " GAME PAL/NTSC $", 0
msg_std2:       .text "  KERNAL $02A6 $", 0
msg_result:     .text " RESULT: ", 0
msg_converged:  .text "CONVERGED", 0
msg_deadman:    .text "DEADMAN - NEVER CONVERGED", 0
msg_frames:     .text " ELAPSED ", 0
msg_frames2:    .text " FRAMES (~1.5 = NO RETRY)", 0
msg_raw:        .text " TB/TA LEFT $", 0
msg_spur:       .text " SPURIOUS IRQ/NMI $", 0
msg_done:       .text "DONE - PRESS A KEY", 0
