; ======================================================================
; SuperCPU C64-Mode Qualification Suite
; 64tass source
;
; Load address : $2000
; Entry        : $2000
;
; Designed primarily for:
;   SuperCPU 128 operating in C64 mode on a C128
;
; Tests:
;   SuperCPU detection/status
;   65C816 native mode
;   16-bit binary arithmetic
;   16-bit BCD arithmetic
;   6510 $00/$01 memory mapping
;   RAM-under-ROM / RAM-under-I/O
;   active BASIC/KERNAL/CHAR ROM fingerprints
;   SCPU bank $01 read-only checksum
;   SuperRAM allocation registers
;   non-destructive SuperRAM page test
;   Color RAM
;   CIA Timer A / ICR clear-on-read
;   CIA Timer B cascading from Timer A
;   CIA TOD snapshot
;   VIC raster IRQ / $D019 W1C
;   all four VIC banks via sprite collision
;   CPU speed benchmark
;   mirrored host-RAM writes
;   VIC read/write timing
;   CIA timing
;   $01 processor-port timing
;   badline vs border host-write timing
;   VDC availability in C64 mode
;   VDC sequential R31 access
;   VDC auto-increment
;   VDC block fill
;   VDC $0000/$4000 alias observation
;   VDC access timing
;
; Results are also written to:
;
;       $7E00-$7EFF
;
; Signatures:
;
;       "SCPU64T1"
;       "S64FULL2" at $7A00 for the extended per-test record
;
; The optional SEQ export contains the complete $7A00-$7EFF image: the
; extended record, raw observations/failure log, and legacy result page.
;
; Completion marker:
;
;       $7E0C = $A5
;
; After a qualification run, reset the machine rather than relying on
; every peripheral's internal state being exactly as it was beforehand.
;
; ======================================================================

        .cpu "65816"
        .as
        .xs

; ----------------------------------------------------------------------
; Configuration
; ----------------------------------------------------------------------

C128_HOST      = 0             ; 1 = C128 hardware currently in C64 mode
                                ; 0 = genuine C64; skips VDC tests

.weak
AUTOMATED      = 0             ; 1 = no key waits; visual/destructive tests skip
DANGEROUS      = 0             ; 1 = run tests that can halt the CPU/emulator
AUTO_SAVE_RESULTS = 0          ; 1 = unattended build writes the SEQ result
.endweak

; ----------------------------------------------------------------------
; KERNAL
; ----------------------------------------------------------------------

CHROUT         = $FFD2
GETIN          = $FFE4
SCNKEY         = $FF9F
READST         = $FFB7
SETLFS         = $FFBA
SETNAM         = $FFBD
KOPEN          = $FFC0
KCLOSE         = $FFC3
CHKOUT         = $FFC9
CLRCHN         = $FFCC

; ----------------------------------------------------------------------
; VIC-II / VIC-IIe
; ----------------------------------------------------------------------

D000           = $D000
D001           = $D001
D002           = $D002
D003           = $D003
D010           = $D010
D011           = $D011
D012           = $D012
D015           = $D015
D016           = $D016
D017           = $D017
D018           = $D018
D019           = $D019
D01A           = $D01A
D01B           = $D01B
D01C           = $D01C
D01D           = $D01D
D01E           = $D01E
D01F           = $D01F
D020           = $D020
D021           = $D021
D022           = $D022
D023           = $D023
D024           = $D024
D025           = $D025
D026           = $D026
D027           = $D027
D028           = $D028
D029           = $D029
D02A           = $D02A
D02B           = $D02B
D02C           = $D02C
D02D           = $D02D
D02E           = $D02E
D030           = $D030

; ----------------------------------------------------------------------
; CIA #1
; ----------------------------------------------------------------------

CIA1_PA        = $DC00
CIA1_PB        = $DC01
CIA1_DDRA      = $DC02
CIA1_DDRB      = $DC03
CIA1_ICR       = $DC0D

; ----------------------------------------------------------------------
; CIA #2
; ----------------------------------------------------------------------

CIA2_PA        = $DD00
CIA2_PB        = $DD01
CIA2_DDRA      = $DD02
CIA2_DDRB      = $DD03

CIA2_TALO      = $DD04
CIA2_TAHI      = $DD05
CIA2_TBLO      = $DD06
CIA2_TBHI      = $DD07

CIA2_TOD10     = $DD08
CIA2_TODSEC    = $DD09
CIA2_TODMIN    = $DD0A
CIA2_TODHOUR   = $DD0B

CIA2_ICR       = $DD0D
CIA2_CRA       = $DD0E
CIA2_CRB       = $DD0F

; ----------------------------------------------------------------------
; VDC
; ----------------------------------------------------------------------

VDCSEL         = $D600
VDCDATA        = $D601

; ----------------------------------------------------------------------
; SuperCPU
; ----------------------------------------------------------------------

SCPU_MODE      = $D0B0
SCPU_GATE      = $D0B2
SCPU_SPEED     = $D0B8
SCPU_DETECT    = $D0BC
SCPU_TURBO     = $D07B
SCPU_NORMAL    = $D07A
SCPU_HW_ENABLE = $D07E
SCPU_HW_DISABLE = $D07F
SCPU_OPT       = $D0B3

SR_FIRST_PAGE  = $D27C
SR_FIRST_BANK  = $D27D
SR_END_PAGE    = $D27E
SR_END_BANK    = $D27F

; ----------------------------------------------------------------------
; BASIC/KERNAL vectors
; ----------------------------------------------------------------------

IRQVEC         = $0314

; ----------------------------------------------------------------------
; Scratch ZP
; ----------------------------------------------------------------------

PTRLO          = $FB
PTRHI          = $FC

; ----------------------------------------------------------------------
; Machine-readable result block
; ----------------------------------------------------------------------

RESULT         = $7E00

R_SIGNATURE    = RESULT+$00
R_FORMAT       = RESULT+$08
R_MAJOR        = RESULT+$09
R_MINOR        = RESULT+$0A
R_HOST         = RESULT+$0B
R_DONE         = RESULT+$0C
R_FAIL0        = RESULT+$0D
R_FAIL1        = RESULT+$0E

R_D0BC         = RESULT+$10
R_D0B0         = RESULT+$11
R_D0B2         = RESULT+$12
R_D0B8_A       = RESULT+$13
R_D0B8_B       = RESULT+$14
R_D030         = RESULT+$15

R_SR_FP        = RESULT+$16
R_SR_FB        = RESULT+$17
R_SR_EP        = RESULT+$18
R_SR_EB        = RESULT+$19

R_BASIC_SUM    = RESULT+$1A
R_KERNAL_SUM   = RESULT+$1C
R_CHAR_SUM     = RESULT+$1E
R_BANK1_SUM    = RESULT+$20

R_NATIVE       = RESULT+$22
R_DECIMAL      = RESULT+$23
R_MEMMAP       = RESULT+$24
R_COLOR        = RESULT+$25
R_CIA_ICR      = RESULT+$26
R_CIA_CASCADE  = RESULT+$27
R_VIC_IRQ      = RESULT+$28
R_VIC_BANKS    = RESULT+$29
R_SUPERRAM     = RESULT+$2A
R_VDC_SEQ      = RESULT+$2B
R_VDC_FILL     = RESULT+$2C
R_VDC_ALIAS    = RESULT+$2D
R_VDC_R28      = RESULT+$2E

; eight 16-bit benchmarks
R_BENCH_A      = RESULT+$30
R_BENCH_B      = RESULT+$40

R_CIA_RAW      = RESULT+$50
R_VDC_RAW      = RESULT+$60

R_CHECKSUM     = RESULT+$FE

; Extended deterministic result block. The same image is collected from
; xscpu64 and hardware, so timing values can be compared without relying on
; photographs or transcribing the screen.
XRESULT         = $7A00
XR_SIGNATURE    = XRESULT+$000
XR_FORMAT       = XRESULT+$008
XR_DONE         = XRESULT+$009
XR_FIRST_FAIL_T = XRESULT+$00A
XR_FIRST_FAIL_N = XRESULT+$00B
XR_PASS_T       = XRESULT+$00C
XR_FAIL_T       = XRESULT+$00D
XR_SKIP_T       = XRESULT+$00E
XR_PASS_N       = XRESULT+$00F
XR_FAIL_N       = XRESULT+$010
XR_SKIP_N       = XRESULT+$011
XR_LAST_CODE    = XRESULT+$012
XR_LAST_EXPECT  = XRESULT+$013
XR_LAST_ACTUAL  = XRESULT+$014
XR_LAST_ADDR    = XRESULT+$015       ; 24-bit logical address
XR_IMAGE_PAGES  = XRESULT+$018       ; $05 = $7A00-$7EFF
XR_CHECKSUM_LO  = XRESULT+$019       ; additive checksum, fields excluded
XR_CHECKSUM_HI  = XRESULT+$01A
XR_FAILURES     = XRESULT+$01B
XR_STATUS_T     = XRESULT+$040       ; codes $00-$7F
XR_STATUS_N     = XRESULT+$0C0       ; codes $00-$7F
XR_RAW          = XRESULT+$140
XR_FAIL_LOG     = XRESULT+$200

; ======================================================================
; Program
; ======================================================================

        * = $2000

start:
        sei

        lda PTRLO
        sta saved_fb
        lda PTRHI
        sta saved_fc

        lda $FD
        sta saved_fd
        lda $FE
        sta saved_fe

        lda $00
        sta saved_00
        lda $01
        sta saved_01

        jsr init_results
        jsr init_extended_results

        cli

        lda #147
        jsr CHROUT
        stz line_count

        lda #<msg_title
        ldy #>msg_title
        jsr puts

        jsr test_scpu

        lda scpu_present
        bne have_scpu

        lda #<msg_abort
        ldy #>msg_abort
        jsr puts
        jmp finalise

have_scpu:
        lda SCPU_SPEED
        sta saved_speed_status

        ; Every automated test is run under a known software speed. The
        ; physical switch still has final authority; T03 reports when it
        ; prevents the requested Turbo state.
        stz qualification_pass
        jsr force_turbo
        jsr print_pass_header
        jsr run_functional_pass

        lda #0
        sta benchmark_pass_id
        jsr run_benchmarks

        lda #1
        sta qualification_pass
        jsr force_normal
        jsr print_pass_header
        jsr run_functional_pass

        lda #1
        sta benchmark_pass_id
        jsr run_benchmarks

        jsr restore_entry_speed
        jsr run_full_memory_option
        jsr run_visual_gallery

.if C128_HOST
        jsr test_vdc
.else
        lda #$FF
        sta R_VDC_SEQ
        sta R_VDC_FILL
        sta R_VDC_ALIAS
.endif

        jmp finalise

run_functional_pass:
        jsr test_cpu816
        jsr test_memory_map
        jsr test_roms
        jsr test_bank1
        jsr test_superram
        jsr test_color_ram
        jsr test_cia
        jsr test_vic_irq
        jsr test_vic_banks
        jsr record_legacy_results
        jsr test_cpu_extended
        jsr test_memory_extended
        jsr test_superram_extended
        jsr test_cia_extended
        jsr test_vic_extended
        rts

finalise:
        jsr make_failure_bitmap
        jsr finalise_results
        lda #$A5
        sta XR_DONE
        jsr finalise_extended_results

        jsr print_extended_summary

        lda #<msg_result
        ldy #>msg_result
        jsr puts

        lda R_FAIL0
        jsr hex8
        lda R_FAIL1
        jsr hex8
        jsr newline

        lda #<msg_checksum
        ldy #>msg_checksum
        jsr puts

        lda R_CHECKSUM+1
        jsr hex8
        lda R_CHECKSUM
        jsr hex8
        jsr newline

        lda #<msg_complete
        ldy #>msg_complete
        jsr puts

.if AUTOMATED
.if AUTO_SAVE_RESULTS
        jsr save_result_seq
.endif
.else
        jsr offer_result_save
.endif

        sei

        lda saved_00
        sta $00
        lda saved_01
        sta $01

        lda saved_fb
        sta PTRLO
        lda saved_fc
        sta PTRHI

        lda saved_fd
        sta $FD
        lda saved_fe
        sta $FE

        cli
suite_exit:
        rts

; ======================================================================
; Result block initialization
; ======================================================================

init_results:
        lda #0
        ldx #0

ir_clear:
        sta RESULT,x
        inx
        bne ir_clear

        ldx #0

ir_signature:
        lda result_signature,x
        sta R_SIGNATURE,x
        inx
        cpx #8
        bne ir_signature

        lda #1
        sta R_FORMAT
        sta R_MAJOR

        lda #0
        sta R_MINOR

        lda #C128_HOST
        sta R_HOST

        rts

result_signature:
        .text "SCPU64T1"

; ======================================================================
; SuperCPU registers
; ======================================================================

test_scpu:
        lda #<msg_scpu
        ldy #>msg_scpu
        jsr puts

        lda SCPU_DETECT
        sta R_D0BC

        lda #<msg_d0bc
        ldy #>msg_d0bc
        jsr puts

        lda R_D0BC
        jsr hex8
        jsr newline

        lda R_D0BC
        bmi ts_no

        lda #1
        sta scpu_present

        lda SCPU_MODE
        sta R_D0B0

        lda SCPU_GATE
        sta R_D0B2

        lda SCPU_SPEED
        sta R_D0B8_A

        lda #<msg_d0b0
        ldy #>msg_d0b0
        jsr puts

        lda R_D0B0
        jsr hex8

        lda #<msg_mode
        ldy #>msg_mode
        jsr puts

        lda R_D0B0
        and #$C0

        cmp #$00
        beq ts_v2_128

        cmp #$40
        beq ts_v2_64

        cmp #$C0
        beq ts_v1

        lda #<msg_unknown
        ldy #>msg_unknown
        jsr puts
        bra ts_more

ts_v2_128:
        lda #<msg_v2_128
        ldy #>msg_v2_128
        jsr puts
        bra ts_more

ts_v2_64:
        lda #<msg_v2_64
        ldy #>msg_v2_64
        jsr puts
        bra ts_more

ts_v1:
        lda #<msg_v1
        ldy #>msg_v1
        jsr puts

ts_more:
        lda #<msg_d0b2
        ldy #>msg_d0b2
        jsr puts

        lda R_D0B2
        jsr hex8

        lda #<msg_d0b8
        ldy #>msg_d0b8
        jsr puts

        lda R_D0B8_A
        jsr hex8
        jsr newline

        rts

ts_no:
        stz scpu_present

        lda #<msg_no_scpu
        ldy #>msg_no_scpu
        jsr puts

        rts

; ======================================================================
; 65C816 native mode
; ======================================================================

test_cpu816:
        lda #<msg_cpu
        ldy #>msg_cpu
        jsr puts

        stz R_NATIVE
        stz R_DECIMAL

        php
        sei

        clc
        xce

        rep #$30
        .al
        .xl

        lda #$1234
        clc
        adc #$1111
        cmp #$2345
        bne tc_native_fail

        ldx #$BEEF
        cpx #$BEEF
        bne tc_native_fail

        lda #$FFFF
        inc a
        cmp #$0000
        bne tc_native_fail

        sep #$30
        .as
        .xs

        lda #1
        sta R_NATIVE

        ; enter 16-bit accumulator again for packed BCD test

        rep #$20
        .al

        sed
        lda #$0099
        clc
        adc #$0001
        cld

        cmp #$0100
        bne tc_decimal_fail

        sep #$20
        .as

        lda #1
        sta R_DECIMAL
        bra tc_leave

tc_decimal_fail:
        cld

        sep #$20
        .as

        stz R_DECIMAL
        bra tc_leave

tc_native_fail:
        cld

        sep #$30
        .as
        .xs

        stz R_NATIVE
        stz R_DECIMAL

tc_leave:
        sec
        xce

        plp

        lda #<msg_native
        ldy #>msg_native
        jsr puts

        lda R_NATIVE
        jsr print_pf

        lda #<msg_decimal
        ldy #>msg_decimal
        jsr puts

        lda R_DECIMAL
        jsr print_pf

        rts

; ======================================================================
; 6510 processor port and memory map
; ======================================================================

test_memory_map:
        lda #<msg_mmap
        ldy #>msg_mmap
        jsr puts

        php
        sei

        lda $00
        sta mmap_ddr

        ora #$07
        sta $00

        lda $01
        sta mmap_port

        ; BASIC + KERNAL + I/O visible

        and #$F8
        ora #$07
        sta $01

        lda $A123
        sta mmap_rom_a

        lda $E123
        sta mmap_rom_e

        lda D020
        and #$0F
        sta mmap_border

        ; all RAM

        lda mmap_port
        and #$F8
        sta $01

        lda $A123
        sta mmap_ram_a

        lda $E123
        sta mmap_ram_e

        lda $D020
        sta mmap_ram_d

        lda #$A5
        sta $A123

        lda #$5A
        sta $E123

        lda #$C3
        sta $D020

        ; restore ROM/I/O view

        lda mmap_port
        and #$F8
        ora #$07
        sta $01

        stz R_MEMMAP

        lda $A123
        cmp mmap_rom_a
        bne tm_restore

        lda $E123
        cmp mmap_rom_e
        bne tm_restore

        lda D020
        and #$0F
        cmp mmap_border
        bne tm_restore

        ; verify hidden RAM

        lda mmap_port
        and #$F8
        sta $01

        lda $A123
        cmp #$A5
        bne tm_restore

        lda $E123
        cmp #$5A
        bne tm_restore

        lda $D020
        cmp #$C3
        bne tm_restore

        lda #1
        sta R_MEMMAP

tm_restore:
        ; Every exit restores the hidden bytes through the all-RAM mapping.
        ; The early ROM/I/O comparison failures arrive here with I/O visible,
        ; where an unqualified $D020 store would alter the border instead.
        lda mmap_port
        and #$F8
        sta $01

        lda mmap_ram_a
        sta $A123

        lda mmap_ram_e
        sta $E123

        lda mmap_ram_d
        sta $D020

        lda mmap_port
        sta $01

        lda mmap_ddr
        sta $00

        plp

        lda #<msg_mmap_result
        ldy #>msg_mmap_result
        jsr puts

        lda R_MEMMAP
        jsr print_pf

        rts

; ======================================================================
; Active ROM fingerprints
; ======================================================================

test_roms:
        lda #<msg_rom
        ldy #>msg_rom
        jsr puts

        php
        sei

        lda $00
        sta rom_ddr

        ora #7
        sta $00

        lda $01
        sta rom_port

        ; BASIC ROM $A000-$BFFF

        and #$F8
        ora #$07
        sta $01

        lda #$00
        sta PTRLO
        lda #$A0
        sta PTRHI
        ldx #32
        jsr checksum_pages

        lda checksum_lo
        sta R_BASIC_SUM
        lda checksum_hi
        sta R_BASIC_SUM+1

        ; KERNAL $E000-$FFFF

        lda #$00
        sta PTRLO
        lda #$E0
        sta PTRHI
        ldx #32
        jsr checksum_pages

        lda checksum_lo
        sta R_KERNAL_SUM
        lda checksum_hi
        sta R_KERNAL_SUM+1

        ; Character ROM $D000-$DFFF
        ; LORAM/HIRAM = 1, CHAREN = 0

        lda rom_port
        and #$F8
        ora #$03
        sta $01

        lda #$00
        sta PTRLO
        lda #$D0
        sta PTRHI
        ldx #16
        jsr checksum_pages

        lda checksum_lo
        sta R_CHAR_SUM
        lda checksum_hi
        sta R_CHAR_SUM+1

        lda rom_port
        sta $01

        lda rom_ddr
        sta $00

        plp

        lda #<msg_basic_sum
        ldy #>msg_basic_sum
        jsr puts

        lda R_BASIC_SUM+1
        jsr hex8
        lda R_BASIC_SUM
        jsr hex8
        jsr newline

        lda #<msg_kernal_sum
        ldy #>msg_kernal_sum
        jsr puts

        lda R_KERNAL_SUM+1
        jsr hex8
        lda R_KERNAL_SUM
        jsr hex8
        jsr newline

        lda #<msg_char_sum
        ldy #>msg_char_sum
        jsr puts

        lda R_CHAR_SUM+1
        jsr hex8
        lda R_CHAR_SUM
        jsr hex8
        jsr newline

        rts

checksum_pages:
        stz checksum_lo
        stz checksum_hi

cp_page:
        ldy #0

cp_byte:
        lda (PTRLO),y
        clc
        adc checksum_lo
        sta checksum_lo

        bcc cp_nocarry
        inc checksum_hi

cp_nocarry:
        iny
        bne cp_byte

        inc PTRHI

        dex
        bne cp_page

        rts

; ======================================================================
; SuperCPU bank $01 read-only checksum
; ======================================================================

test_bank1:
        lda #<msg_bank1
        ldy #>msg_bank1
        jsr puts

        stz checksum_lo
        stz checksum_hi

        php
        sei

        ldy #0

tb1_page:
        sty tb1_read+2

        ldx #0

tb1_byte:

tb1_read:
        lda $010000,x

        clc
        adc checksum_lo
        sta checksum_lo

        bcc tb1_nocarry
        inc checksum_hi

tb1_nocarry:
        inx
        bne tb1_byte

        iny
        bne tb1_page

        plp

        lda checksum_lo
        sta R_BANK1_SUM

        lda checksum_hi
        sta R_BANK1_SUM+1

        lda R_BANK1_SUM+1
        jsr hex8

        lda R_BANK1_SUM
        jsr hex8

        jsr newline

        rts

; ======================================================================
; SuperRAM
; ======================================================================

test_superram:
        lda #<msg_sr
        ldy #>msg_sr
        jsr puts

        lda SR_FIRST_PAGE
        sta R_SR_FP
        sta sr_page

        lda SR_FIRST_BANK
        sta R_SR_FB
        sta sr_bank

        lda SR_END_PAGE
        sta R_SR_EP
        sta sr_end_page_v

        lda SR_END_BANK
        sta R_SR_EB
        sta sr_end_bank_v

        lda #<msg_sr_range
        ldy #>msg_sr_range
        jsr puts

        lda sr_bank
        jsr hex8
        lda sr_page
        jsr hex8

        lda #'-'
        jsr CHROUT

        lda sr_end_bank_v
        jsr hex8
        lda sr_end_page_v
        jsr hex8
        jsr newline

        ; default skipped

        lda #$FF
        sta R_SUPERRAM

        ; old no-RAM indication

        lda sr_page
        ora sr_bank
        ora sr_end_page_v
        ora sr_end_bank_v
        bne tsr_nonzero
        jmp tsr_skip

tsr_nonzero:
        lda sr_bank
        cmp sr_end_bank_v
        bne tsr_have

        lda sr_page
        cmp sr_end_page_v
        bne tsr_have
        jmp tsr_skip

tsr_have:
        ; SuperRAM proper begins at bank $02

        lda sr_bank
        cmp #2
        bcc tsr_skip

        ; patch long address bank/page

        lda sr_page
        sta sr_save_load+2
        sta sr_test_store+2
        sta sr_test_load+2
        sta sr_restore_store+2

        lda sr_bank
        sta sr_save_load+3
        sta sr_test_store+3
        sta sr_test_load+3
        sta sr_restore_store+3

        php
        sei

        ; save page

        ldx #0

tsr_save:

sr_save_load:
        lda $020000,x
        sta sr_backup,x

        inx
        bne tsr_save

        ; pattern

        ldx #0

tsr_write:
        txa
        eor #$A5

sr_test_store:
        sta $020000,x

        inx
        bne tsr_write

        lda #1
        sta R_SUPERRAM

        ; verify

        ldx #0

tsr_verify:

sr_test_load:
        lda $020000,x
        sta sr_temp

        txa
        eor #$A5
        cmp sr_temp
        beq tsr_goodbyte

        stz R_SUPERRAM

tsr_goodbyte:
        inx
        bne tsr_verify

        ; restore page regardless

        ldx #0

tsr_restore:
        lda sr_backup,x

sr_restore_store:
        sta $020000,x

        inx
        bne tsr_restore

        plp

        lda #<msg_sr_result
        ldy #>msg_sr_result
        jsr puts

        lda R_SUPERRAM
        jsr print_pfs

        rts

tsr_skip:
        lda #<msg_sr_result
        ldy #>msg_sr_result
        jsr puts

        lda #$FF
        jsr print_pfs

        rts

; ======================================================================
; Color RAM
; ======================================================================

test_color_ram:
        lda #<msg_color
        ldy #>msg_color
        jsr puts

        lda $D800
        sta color_old

        lda #$0A
        sta $D800

        lda $D800
        and #$0F
        cmp #$0A
        bne tcr_fail

        lda #1
        sta R_COLOR
        bra tcr_restore

tcr_fail:
        stz R_COLOR

tcr_restore:
        lda color_old
        sta $D800

        lda R_COLOR
        jsr print_pf

        rts

; ======================================================================
; CIA tests
; ======================================================================

test_cia:
        lda #<msg_cia
        ldy #>msg_cia
        jsr puts

        lda CIA1_DDRA
        sta R_CIA_RAW+0

        lda CIA1_DDRB
        sta R_CIA_RAW+1

        lda CIA2_DDRA
        sta R_CIA_RAW+2

        lda CIA2_DDRB
        sta R_CIA_RAW+3

        lda CIA2_PA
        sta R_CIA_RAW+4

        lda CIA2_PB
        sta R_CIA_RAW+5

        lda #<msg_cia_ddr
        ldy #>msg_cia_ddr
        jsr puts

        lda R_CIA_RAW+0
        jsr hex8

        lda #' '
        jsr CHROUT

        lda R_CIA_RAW+1
        jsr hex8

        lda #' '
        jsr CHROUT

        lda R_CIA_RAW+2
        jsr hex8

        lda #' '
        jsr CHROUT

        lda R_CIA_RAW+3
        jsr hex8
        jsr newline

        jsr test_cia_icr
        jsr test_cia_cascade
        jsr print_cia_tod

        rts

; ----------------------------------------------------------------------
; CIA Timer A flag + ICR clear-on-read
; ----------------------------------------------------------------------

test_cia_icr:
        php
        sei

        jsr save_cia2_timers

        ; clear currently pending flags
        lda CIA2_ICR

        ; stop Timer A
        lda CIA2_CRA
        and #$FE
        sta CIA2_CRA

        ; 32 clocks
        lda #$20
        sta CIA2_TALO

        lda #0
        sta CIA2_TAHI

        ; preserve TOD frequency bit
        ; start + force load + PHI2 source

        lda cia2_cra_old
        and #$80
        ora #$11
        sta CIA2_CRA

        ; enough real time even at 20 MHz

        ldx #0

tci_wait:
        nop
        nop
        nop
        nop
        dex
        bne tci_wait

        ; Freeze the source before checking clear-on-read. Otherwise another
        ; underflow can legitimately occur between the two ICR reads.
        lda CIA2_CRA
        and #$FE
        sta CIA2_CRA

        lda CIA2_ICR
        sta cia_icr_first
        sta R_CIA_RAW+6

        lda CIA2_ICR
        sta cia_icr_second
        sta R_CIA_RAW+7

        stz R_CIA_ICR

        lda cia_icr_first
        and #1
        beq tci_done

        lda cia_icr_second
        and #1
        bne tci_done

        lda #1
        sta R_CIA_ICR

tci_done:
        jsr restore_cia2_timers

        plp

        lda #<msg_cia_icr
        ldy #>msg_cia_icr
        jsr puts

        lda R_CIA_ICR
        jsr print_pf

        rts

; ----------------------------------------------------------------------
; Timer B counts Timer A underflows
; ----------------------------------------------------------------------

test_cia_cascade:
        php
        sei

        jsr save_cia2_timers

        lda CIA2_ICR

        ; stop both timers

        lda CIA2_CRA
        and #$FE
        sta CIA2_CRA

        lda CIA2_CRB
        and #$FE
        sta CIA2_CRB

        ; Timer A = 32 clocks, continuous

        lda #$20
        sta CIA2_TALO

        lda #0
        sta CIA2_TAHI

        ; Timer B = 1 Timer-A underflow

        lda #1
        sta CIA2_TBLO

        lda #0
        sta CIA2_TBHI

        ; Timer B:
        ; bit6=1 bit5=0 => count Timer A underflows
        ; bit4 force load
        ; bit0 start
        ; preserve CRB bit7

        lda cia2_crb_old
        and #$80
        ora #$51
        sta CIA2_CRB

        ; Timer A start / force load

        lda cia2_cra_old
        and #$80
        ora #$11
        sta CIA2_CRA

        ; several Timer-A underflows

        ldx #0

tcc_wait:
        nop
        nop
        nop
        nop
        nop
        nop
        dex
        bne tcc_wait

        lda CIA2_ICR
        sta cia_cascade_icr

        stz R_CIA_CASCADE

        ; timer B underflow flag must have occurred

        lda cia_cascade_icr
        and #$02
        beq tcc_done

        lda #1
        sta R_CIA_CASCADE

tcc_done:
        jsr restore_cia2_timers

        plp

        lda #<msg_cia_cascade
        ldy #>msg_cia_cascade
        jsr puts

        lda R_CIA_CASCADE
        jsr print_pf

        rts

; ----------------------------------------------------------------------
; TOD
; ----------------------------------------------------------------------

print_cia_tod:
        lda #<msg_tod
        ldy #>msg_tod
        jsr puts

        ; hours first latches TOD snapshot

        lda CIA2_TODHOUR
        jsr hex8

        lda #':'
        jsr CHROUT

        lda CIA2_TODMIN
        jsr hex8

        lda #':'
        jsr CHROUT

        lda CIA2_TODSEC
        jsr hex8

        lda #'.'
        jsr CHROUT

        ; tenths releases latch

        lda CIA2_TOD10
        jsr hex8

        jsr newline
        rts

; ======================================================================
; Save/restore CIA2 timer state
; ======================================================================

save_cia2_timers:
        lda CIA2_CRA
        sta cia2_cra_old

        lda CIA2_CRB
        sta cia2_crb_old

        lda CIA2_TALO
        sta cia2_ta_lo_old

        lda CIA2_TAHI
        sta cia2_ta_hi_old

        lda CIA2_TBLO
        sta cia2_tb_lo_old

        lda CIA2_TBHI
        sta cia2_tb_hi_old

        rts

restore_cia2_timers:
        lda CIA2_CRA
        and #$FE
        sta CIA2_CRA

        lda CIA2_CRB
        and #$FE
        sta CIA2_CRB

        lda cia2_ta_lo_old
        sta CIA2_TALO

        lda cia2_ta_hi_old
        sta CIA2_TAHI

        lda cia2_tb_lo_old
        sta CIA2_TBLO

        lda cia2_tb_hi_old
        sta CIA2_TBHI

        lda cia2_crb_old
        sta CIA2_CRB

        lda cia2_cra_old
        sta CIA2_CRA

        ; clear any test flags

        lda CIA2_ICR
        rts

; ======================================================================
; VIC raster IRQ
; ======================================================================

test_vic_irq:
        lda #<msg_vicirq
        ldy #>msg_vicirq
        jsr puts

        php
        sei

        lda IRQVEC
        sta old_irq

        lda IRQVEC+1
        sta old_irq+1

        lda D01A
        sta old_d01a

        lda D012
        sta old_d012

        lda D011
        sta old_d011

        stz irq_count
        stz R_VIC_IRQ

        lda #<vic_test_irq
        sta IRQVEC

        lda #>vic_test_irq
        sta IRQVEC+1

        ; raster 100, high raster bit clear

        lda old_d011
        and #$7F
        sta D011

        lda #100
        sta D012

        ; explicit W1C

        lda #1
        sta D019

        lda old_d01a
        ora #1
        sta D01A

        cli

        ldx #8

tvi_wait:
        jsr wait_raster_250

        lda irq_count
        cmp #3
        bcs tvi_pass

        dex
        bne tvi_wait

        bra tvi_cleanup

tvi_pass:
        lda #1
        sta R_VIC_IRQ

tvi_cleanup:
        sei

        lda old_d01a
        sta D01A

        lda #1
        sta D019

        lda old_d012
        sta D012

        lda old_d011
        sta D011

        lda old_irq
        sta IRQVEC

        lda old_irq+1
        sta IRQVEC+1

        plp

        lda R_VIC_IRQ
        jsr print_pf

        rts

vic_test_irq:
        lda D019
        and #1
        beq vti_chain

        lda #1
        sta D019

        inc irq_count

vti_chain:
        jmp (old_irq)

; ======================================================================
; Four VIC banks
;
; Automated using sprite/sprite collision.
;
; For each bank:
;   all four possible sprite-memory areas are zeroed
;   ONLY the bank under test gets solid sprite data
;   VIC bank is selected
;   sprites 0 and 1 overlap
;   $D01E should report collision bits 0 and 1
;
; Result:
;
;   R_VIC_BANKS bit0 = bank $0000
;               bit1 = bank $4000
;               bit2 = bank $8000
;               bit3 = bank $C000
;
; Ideal result = $0F
; ======================================================================

test_vic_banks:
        lda #<msg_vicbanks
        ldy #>msg_vicbanks
        jsr puts

        php
        sei

        lda CIA2_PA
        sta vb_old_pa

        lda CIA2_DDRA
        sta vb_old_ddra

        lda D010
        sta vb_old_d010

        lda D015
        sta vb_old_d015

        lda D017
        sta vb_old_d017

        lda D018
        sta vb_old_d018

        lda D01B
        sta vb_old_d01b

        lda D01C
        sta vb_old_d01c

        lda D01D
        sta vb_old_d01d

        lda D027
        sta vb_old_d027

        lda D028
        sta vb_old_d028

        lda D000
        sta vb_old_x0

        lda D001
        sta vb_old_y0

        lda D002
        sta vb_old_x1

        lda D003
        sta vb_old_y1

        lda $07F8
        sta vb_ptr0_0
        lda $07F9
        sta vb_ptr1_0

        ; Bank 1 cannot use its traditional $47F8/$4800 test area: the
        ; expanded qualification image occupies that RAM. Use screen $6800
        ; (pointer table $6BF8) and sprite data $7000 in that bank instead.
        lda $6BF8
        sta vb_ptr0_1
        lda $6BF9
        sta vb_ptr1_1

        lda $87F8
        sta vb_ptr0_2
        lda $87F9
        sta vb_ptr1_2

        lda $C7F8
        sta vb_ptr0_3
        lda $C7F9
        sta vb_ptr1_3

        ldx #0

tvb_save:
        lda $0800,x
        sta vb_save0,x

        lda $7000,x
        sta vb_save1,x

        lda $8800,x
        sta vb_save2,x

        lda $C800,x
        sta vb_save3,x

        inx
        cpx #64
        bne tvb_save

        ; CIA2 bits 0/1 outputs

        lda CIA2_DDRA
        ora #3
        sta CIA2_DDRA

        ; sprites 0 and 1 normal hires, foreground

        lda D010
        and #$FC
        sta D010

        lda D017
        and #$FC
        sta D017

        lda D01B
        and #$FC
        sta D01B

        lda D01C
        and #$FC
        sta D01C

        lda D01D
        and #$FC
        sta D01D

        lda #120
        sta D000
        sta D002

        lda #100
        sta D001
        sta D003

        lda #1
        sta D027

        lda #7
        sta D028

        lda D015
        ora #3
        sta D015

        ; sprite pointer $20 -> bank + $0800

        lda #$20
        sta $07F8
        sta $07F9
        sta $87F8
        sta $87F9
        sta $C7F8
        sta $C7F9

        lda #$C0                 ; bank 1 + $3000 = $7000
        sta $6BF8
        sta $6BF9

        stz R_VIC_BANKS
        stz vb_bank

tvb_next:
        jsr vb_zero_all
        jsr vb_fill_selected

        ; Most banks use screen offset $0400. Bank 1 uses $2800 so neither
        ; its pointer table nor its sprite data overlaps this program.
        lda vb_old_d018
        and #$0F
        ldx vb_bank
        cpx #1
        bne tvb_d018_normal
        ora #$A0
        bra tvb_d018_store
tvb_d018_normal:
        ora #$10
tvb_d018_store:
        sta D018

        ; clear old sprite collision result

        lda D01E

        lda vb_bank
        jsr select_vic_bank

        ; start near end of frame; collision occurs next frame at Y=100

        jsr wait_raster_250
        jsr wait_raster_250

        lda D01E
        and #3
        cmp #3
        bne tvb_failed

        ldx vb_bank
        lda vic_bank_bits,x
        ora R_VIC_BANKS
        sta R_VIC_BANKS

tvb_failed:
        inc vb_bank

        lda vb_bank
        cmp #4
        bne tvb_next

        ; restore old VIC bank before restoring memory/display state

        lda vb_old_pa
        sta CIA2_PA

        lda vb_old_d018
        sta D018

        lda vb_old_d010
        sta D010

        lda vb_old_d015
        sta D015

        lda vb_old_d017
        sta D017

        lda vb_old_d01b
        sta D01B

        lda vb_old_d01c
        sta D01C

        lda vb_old_d01d
        sta D01D

        lda vb_old_d027
        sta D027

        lda vb_old_d028
        sta D028

        lda vb_old_x0
        sta D000

        lda vb_old_y0
        sta D001

        lda vb_old_x1
        sta D002

        lda vb_old_y1
        sta D003

        lda vb_ptr0_0
        sta $07F8
        lda vb_ptr1_0
        sta $07F9

        lda vb_ptr0_1
        sta $6BF8
        lda vb_ptr1_1
        sta $6BF9

        lda vb_ptr0_2
        sta $87F8
        lda vb_ptr1_2
        sta $87F9

        lda vb_ptr0_3
        sta $C7F8
        lda vb_ptr1_3
        sta $C7F9

        ldx #0

tvb_restore:
        lda vb_save0,x
        sta $0800,x

        lda vb_save1,x
        sta $7000,x

        lda vb_save2,x
        sta $8800,x

        lda vb_save3,x
        sta $C800,x

        inx
        cpx #64
        bne tvb_restore

        lda vb_old_ddra
        sta CIA2_DDRA

        plp

        lda #<msg_vicbank_result
        ldy #>msg_vicbank_result
        jsr puts

        lda R_VIC_BANKS
        jsr hex8
        jsr newline

        rts

vic_bank_bits:
        .byte $01,$02,$04,$08

vb_zero_all:
        ldx #0
        lda #0

vbz_loop:
        sta $0800,x
        sta $7000,x
        sta $8800,x
        sta $C800,x

        inx
        cpx #64
        bne vbz_loop

        rts

vb_fill_selected:
        lda vb_bank
        beq vbf_0

        cmp #1
        beq vbf_1

        cmp #2
        beq vbf_2

        ; bank 3

        ldx #0
        lda #$FF

vbf_3_loop:
        sta $C800,x
        inx
        cpx #63
        bne vbf_3_loop
        rts

vbf_2:
        ldx #0
        lda #$FF

vbf_2_loop:
        sta $8800,x
        inx
        cpx #63
        bne vbf_2_loop
        rts

vbf_1:
        ldx #0
        lda #$FF

vbf_1_loop:
        sta $7000,x
        inx
        cpx #63
        bne vbf_1_loop
        rts

vbf_0:
        ldx #0
        lda #$FF

vbf_0_loop:
        sta $0800,x
        inx
        cpx #63
        bne vbf_0_loop
        rts

; A = logical VIC bank 0..3

select_vic_bank:
        eor #3
        and #3
        sta vb_bank_bits

        lda CIA2_PA
        and #$FC
        ora vb_bank_bits
        sta CIA2_PA
        rts

; ======================================================================
; Benchmark suite
;
; Uses CIA2 Timer A as a host-clock timebase.
;
; Eight 16-bit results per pass:
;
;   +0   core loop
;   +2   host RAM stores
;   +4   VIC writes
;   +6   VIC reads
;   +8   CIA reads
;   +10  $01 writes
;   +12  host writes beginning on badline
;   +14  host writes in lower border
;
; Lower value = faster.
; ======================================================================

run_benchmarks:
        lda #<msg_bench
        ldy #>msg_bench
        jsr puts

        lda benchmark_pass_id
        bne rb_pass_b

        lda SCPU_SPEED
        sta R_D0B8_A
        bra rb_status_done

rb_pass_b:
        lda SCPU_SPEED
        sta R_D0B8_B

rb_status_done:
        lda #<msg_speed_status
        ldy #>msg_speed_status
        jsr puts

        lda SCPU_SPEED
        jsr hex8
        jsr newline

        ldx #0
        lda #<msg_b_core
        ldy #>msg_b_core
        jsr puts
        jsr bench_core
        ldx #0
        jsr store_bench
        jsr print_ticks

        lda #<msg_b_ram
        ldy #>msg_b_ram
        jsr puts
        jsr bench_ram
        ldx #2
        jsr store_bench
        jsr print_ticks

        lda #<msg_b_vicw
        ldy #>msg_b_vicw
        jsr puts
        jsr bench_vic_write
        ldx #4
        jsr store_bench
        jsr print_ticks

        lda #<msg_b_vicr
        ldy #>msg_b_vicr
        jsr puts
        jsr bench_vic_read
        ldx #6
        jsr store_bench
        jsr print_ticks

        lda #<msg_b_cia
        ldy #>msg_b_cia
        jsr puts
        jsr bench_cia_read
        ldx #8
        jsr store_bench
        jsr print_ticks

        lda #<msg_b_port
        ldy #>msg_b_port
        jsr puts
        jsr bench_port
        ldx #10
        jsr store_bench
        jsr print_ticks

        lda #<msg_b_badline
        ldy #>msg_b_badline
        jsr puts
        jsr bench_badline
        ldx #12
        jsr store_bench
        jsr print_ticks

        lda #<msg_b_border
        ldy #>msg_b_border
        jsr puts
        jsr bench_border
        ldx #14
        jsr store_bench
        jsr print_ticks

        rts

store_bench:
        lda benchmark_pass_id
        bne sb_pass_b

        lda ticks_lo
        sta R_BENCH_A,x

        lda ticks_hi
        sta R_BENCH_A+1,x

        rts

sb_pass_b:
        lda ticks_lo
        sta R_BENCH_B,x

        lda ticks_hi
        sta R_BENCH_B+1,x

        rts

; ----------------------------------------------------------------------
; Timer timebase
; ----------------------------------------------------------------------

bench_timer_begin:
        jsr save_cia2_timers

        ; clear flags
        lda CIA2_ICR

        ; stop Timer A

        lda CIA2_CRA
        and #$FE
        sta CIA2_CRA

        lda #$FF
        sta CIA2_TALO
        sta CIA2_TAHI

        lda cia2_cra_old
        and #$80
        ora #$11
        sta CIA2_CRA

        rts

bench_timer_end:
        lda CIA2_TALO
        sta timer_remaining_lo

        lda CIA2_TAHI
        sta timer_remaining_hi

        ; elapsed = $FFFF - counter

        lda timer_remaining_lo
        eor #$FF
        sta ticks_lo

        lda timer_remaining_hi
        eor #$FF
        sta ticks_hi

        jsr restore_cia2_timers
        rts

; ----------------------------------------------------------------------
; CPU-only
; ----------------------------------------------------------------------

bench_core:
        php
        sei

        jsr bench_timer_begin

        ldy #32

bc_outer:
        ldx #0

bc_inner:
        dex
        bne bc_inner

        dey
        bne bc_outer

        jsr bench_timer_end

        plp
        rts

; ----------------------------------------------------------------------
; Host RAM writes
; ----------------------------------------------------------------------

bench_ram:
        lda $0400
        sta bench_old_ram

        php
        sei

        jsr bench_timer_begin

        lda #$55
        ldy #8

br_outer:
        ldx #0

br_inner:
        sta $0400

        inx
        bne br_inner

        dey
        bne br_outer

        jsr bench_timer_end

        plp

        lda bench_old_ram
        sta $0400

        rts

; ----------------------------------------------------------------------
; VIC writes
; ----------------------------------------------------------------------

bench_vic_write:
        lda D020
        sta bench_old_border

        php
        sei

        jsr bench_timer_begin

        lda #6
        ldy #8

bvw_outer:
        ldx #0

bvw_inner:
        sta D020

        inx
        bne bvw_inner

        dey
        bne bvw_outer

        jsr bench_timer_end

        plp

        lda bench_old_border
        sta D020

        rts

; ----------------------------------------------------------------------
; VIC reads
; ----------------------------------------------------------------------

bench_vic_read:
        php
        sei

        jsr bench_timer_begin

        ldy #8

bvr_outer:
        ldx #0

bvr_inner:
        lda D012

        inx
        bne bvr_inner

        dey
        bne bvr_outer

        jsr bench_timer_end

        plp
        rts

; ----------------------------------------------------------------------
; CIA reads
; ----------------------------------------------------------------------

bench_cia_read:
        php
        sei

        jsr bench_timer_begin

        ldy #8

bcr_outer:
        ldx #0

bcr_inner:
        lda CIA1_PA

        inx
        bne bcr_inner

        dey
        bne bcr_outer

        jsr bench_timer_end

        plp
        rts

; ----------------------------------------------------------------------
; Processor port writes
; ----------------------------------------------------------------------

bench_port:
        lda $01
        sta bench_old_port

        php
        sei

        jsr bench_timer_begin

        lda bench_old_port
        ldy #8

bp_outer:
        ldx #0

bp_inner:
        sta $01

        inx
        bne bp_inner

        dey
        bne bp_outer

        jsr bench_timer_end

        plp

        lda bench_old_port
        sta $01

        rts

; ----------------------------------------------------------------------
; Badline-start host writes
; ----------------------------------------------------------------------

bench_badline:
        jsr bench_save_ram_window

        lda D011
        sta bench_old_d011
        ora #$10
        sta D011

        ; Choose the first possible visible badline according to YSCROLL.
        ; Observe one occurrence and leave it before arming the timer, giving
        ; timer setup almost a full frame. The measured stores begin at the
        ; next occurrence without the Normal-speed one-line setup race.

        lda D011
        and #7
        clc
        adc #$30
        sta raster_target

        php
        sei

        jsr wait_target_raster
        jsr wait_target_leave
        jsr bench_timer_begin
        jsr wait_target_raster

        lda #$33

        sta $0400
        sta $0401
        sta $0402
        sta $0403
        sta $0404
        sta $0405
        sta $0406
        sta $0407
        sta $0408
        sta $0409
        sta $040A
        sta $040B
        sta $040C
        sta $040D
        sta $040E
        sta $040F

        jsr bench_timer_end

        plp

        lda bench_old_d011
        sta D011

        jsr bench_restore_ram_window

        rts

; ----------------------------------------------------------------------
; Lower-border host writes
; ----------------------------------------------------------------------

bench_border:
        jsr bench_save_ram_window

        lda D011
        sta bench_old_d011
        ora #$10
        sta D011

        lda #250
        sta raster_target

        php
        sei

        jsr wait_target_raster
        jsr wait_target_leave
        jsr bench_timer_begin
        jsr wait_target_raster

        lda #$66

        sta $0400
        sta $0401
        sta $0402
        sta $0403
        sta $0404
        sta $0405
        sta $0406
        sta $0407
        sta $0408
        sta $0409
        sta $040A
        sta $040B
        sta $040C
        sta $040D
        sta $040E
        sta $040F

        jsr bench_timer_end

        plp

        lda bench_old_d011
        sta D011

        jsr bench_restore_ram_window

        rts

; The mirror write combiner intentionally merges adjacent writes to one
; address. Use distinct addresses here so test $47 measures VIC/BA arbitration
; rather than the combiner, while still restoring the visible screen bytes.
bench_save_ram_window:
        ldx #$0F
bsrw_loop:
        lda $0400,x
        sta bench_ram_backup,x
        dex
        bpl bsrw_loop
        rts

bench_restore_ram_window:
        ldx #$0F
brrw_loop:
        lda bench_ram_backup,x
        sta $0400,x
        dex
        bpl brrw_loop
        rts

wait_target_raster:
wtr_loop:
        ; All callers use a target below $100. D012 repeats its low byte on
        ; PAL rasters $100-$137, so qualify it with raster bit 8 as well.
        lda D011
        bmi wtr_loop
        lda D012
        cmp raster_target
        bne wtr_loop

        rts

; ======================================================================
; VDC - C128 hardware while operating in C64 mode
; ======================================================================

.if C128_HOST

test_vdc:
        lda #<msg_vdc
        ldy #>msg_vdc
        jsr puts

        lda D030
        sta R_D030

        lda #<msg_d030
        ldy #>msg_d030
        jsr puts

        lda R_D030
        jsr hex8
        jsr newline

        ; R28

        ldx #$1C
        jsr vdc_read
        sta R_VDC_R28
        sta vdc_r28

        lda #<msg_vdcr28
        ldy #>msg_vdcr28
        jsr puts

        lda vdc_r28
        jsr hex8
        jsr newline

        jsr test_vdc_seq
        jsr test_vdc_fill
        jsr test_vdc_alias
        jsr bench_vdc

        rts

; ----------------------------------------------------------------------
; VDC sequential R31 / autoincrement
; ----------------------------------------------------------------------

test_vdc_seq:
        ; save $3FF0/$3FF1

        lda #$3F
        ldy #$F0
        jsr vdc_set_addr

        ldx #$1F
        jsr vdc_read
        sta vdc_seq_old0

        ldx #$1F
        jsr vdc_read
        sta vdc_seq_old1

        ; write sequentially

        lda #$3F
        ldy #$F0
        jsr vdc_set_addr

        ldx #$1F
        lda #$A5
        jsr vdc_write

        ldx #$1F
        lda #$5A
        jsr vdc_write

        ; read back sequentially

        lda #$3F
        ldy #$F0
        jsr vdc_set_addr

        stz R_VDC_SEQ

        ldx #$1F
        jsr vdc_read
        cmp #$A5
        bne tvs_restore

        ldx #$1F
        jsr vdc_read
        cmp #$5A
        bne tvs_restore

        lda #1
        sta R_VDC_SEQ

tvs_restore:
        lda #$3F
        ldy #$F0
        jsr vdc_set_addr

        ldx #$1F
        lda vdc_seq_old0
        jsr vdc_write

        ldx #$1F
        lda vdc_seq_old1
        jsr vdc_write

        lda #<msg_vdc_seq
        ldy #>msg_vdc_seq
        jsr puts

        lda R_VDC_SEQ
        jsr print_pf

        rts

; ----------------------------------------------------------------------
; VDC block fill
; ----------------------------------------------------------------------

test_vdc_fill:
        ; save R24

        ldx #$18
        jsr vdc_read
        sta vdc_r24

        ; save 16 bytes $3F00-$3F0F

        lda #$3F
        ldy #$00
        jsr vdc_set_addr

        ldy #0

tvf_save:
        ldx #$1F
        jsr vdc_read

        sta vdc_fill_backup,y

        iny
        cpy #16
        bne tvf_save

        ; first byte

        lda #$3F
        ldy #$00
        jsr vdc_set_addr

        ldx #$1F
        lda #$5A
        jsr vdc_write

        ; R24 bit7 clear = fill

        ldx #$18
        lda vdc_r24
        and #$7F
        jsr vdc_write

        ; 15 additional writes

        ldx #$1E
        lda #15
        jsr vdc_write

        ; verify

        lda #$3F
        ldy #$00
        jsr vdc_set_addr

        lda #1
        sta R_VDC_FILL

        ldy #0

tvf_verify:
        ldx #$1F
        jsr vdc_read

        cmp #$5A
        beq tvf_good

        stz R_VDC_FILL

tvf_good:
        iny
        cpy #16
        bne tvf_verify

        ; restore bytes

        lda #$3F
        ldy #$00
        jsr vdc_set_addr

        ldy #0

tvf_restore:
        ldx #$1F
        lda vdc_fill_backup,y
        jsr vdc_write

        iny
        cpy #16
        bne tvf_restore

        ; restore R24

        ldx #$18
        lda vdc_r24
        jsr vdc_write

        lda #<msg_vdc_fill
        ldy #>msg_vdc_fill
        jsr puts

        lda R_VDC_FILL
        jsr print_pf

        rts

; ----------------------------------------------------------------------
; $4000 alias observation
;
; This reports CURRENT VDC addressing behavior.  It does not blindly
; equate aliasing with physical RAM capacity because R28 matters.
; ----------------------------------------------------------------------

test_vdc_alias:
        ; save $0000

        lda #$00
        ldy #$00
        jsr vdc_set_addr

        ldx #$1F
        jsr vdc_read
        sta vdc_old_0000

        ; save $4000

        lda #$40
        ldy #$00
        jsr vdc_set_addr

        ldx #$1F
        jsr vdc_read
        sta vdc_old_4000

        ; write different values

        lda #$00
        ldy #$00
        jsr vdc_set_addr

        ldx #$1F
        lda #$12
        jsr vdc_write

        lda #$40
        ldy #$00
        jsr vdc_set_addr

        ldx #$1F
        lda #$34
        jsr vdc_write

        ; see what appears at $0000

        lda #$00
        ldy #$00
        jsr vdc_set_addr

        ldx #$1F
        jsr vdc_read

        cmp #$34
        beq tva_alias

        stz R_VDC_ALIAS
        bra tva_restore

tva_alias:
        lda #1
        sta R_VDC_ALIAS

tva_restore:
        ; if aliased, restoring $0000 restores same physical cell

        lda #$00
        ldy #$00
        jsr vdc_set_addr

        ldx #$1F
        lda vdc_old_0000
        jsr vdc_write

        lda R_VDC_ALIAS
        bne tva_report

        lda #$40
        ldy #$00
        jsr vdc_set_addr

        ldx #$1F
        lda vdc_old_4000
        jsr vdc_write

tva_report:
        lda #<msg_vdc_alias
        ldy #>msg_vdc_alias
        jsr puts

        lda R_VDC_ALIAS
        beq tva_no

        lda #<msg_yes
        ldy #>msg_yes
        jsr puts
        rts

tva_no:
        lda #<msg_no
        ldy #>msg_no
        jsr puts
        rts

; ----------------------------------------------------------------------
; 256 VDC register reads measured by host CIA clock
; ----------------------------------------------------------------------

bench_vdc:
        lda #<msg_vdc_bench
        ldy #>msg_vdc_bench
        jsr puts

        php
        sei

        ldx #0
        stx VDCSEL

        jsr bench_timer_begin

        ldx #0

bvd_loop:

bvd_wait:
        bit VDCSEL
        bpl bvd_wait

        lda VDCDATA

        inx
        bne bvd_loop

        jsr bench_timer_end

        plp

        lda ticks_lo
        sta R_VDC_RAW+0

        lda ticks_hi
        sta R_VDC_RAW+1

        jsr print_ticks

        rts

; ----------------------------------------------------------------------
; VDC primitives
; ----------------------------------------------------------------------

; A = address high
; Y = address low

vdc_set_addr:
        pha

        ldx #$12
        jsr vdc_write

        tya
        ldx #$13
        jsr vdc_write

        pla
        rts

; X = VDC register
; A = value

vdc_write:
        stx VDCSEL

vdw_wait:
        bit VDCSEL
        bpl vdw_wait

        sta VDCDATA
        rts

; X = VDC register
; returns A

vdc_read:
        stx VDCSEL

vdr_wait:
        bit VDCSEL
        bpl vdr_wait

        lda VDCDATA
        rts

.endif

; ======================================================================
; Raster helper
; ======================================================================

wait_raster_250:
        lda #250

wr250_find:
        cmp D012
        bne wr250_find

wr250_leave:
        cmp D012
        beq wr250_leave

        rts

; ======================================================================
; Failure bitmap
; ======================================================================

make_failure_bitmap:
        stz R_FAIL0
        stz R_FAIL1

        lda R_NATIVE
        cmp #1
        beq mfb_1

        lda R_FAIL0
        ora #$01
        sta R_FAIL0

mfb_1:
        lda R_DECIMAL
        cmp #1
        beq mfb_2

        lda R_FAIL0
        ora #$02
        sta R_FAIL0

mfb_2:
        lda R_MEMMAP
        cmp #1
        beq mfb_3

        lda R_FAIL0
        ora #$04
        sta R_FAIL0

mfb_3:
        lda R_COLOR
        cmp #1
        beq mfb_4

        lda R_FAIL0
        ora #$08
        sta R_FAIL0

mfb_4:
        lda R_CIA_ICR
        cmp #1
        beq mfb_5

        lda R_FAIL0
        ora #$10
        sta R_FAIL0

mfb_5:
        lda R_CIA_CASCADE
        cmp #1
        beq mfb_6

        lda R_FAIL0
        ora #$20
        sta R_FAIL0

mfb_6:
        lda R_VIC_IRQ
        cmp #1
        beq mfb_7

        lda R_FAIL0
        ora #$40
        sta R_FAIL0

mfb_7:
        lda R_VIC_BANKS
        cmp #$0F
        beq mfb_8

        lda R_FAIL0
        ora #$80
        sta R_FAIL0

mfb_8:
        lda R_SUPERRAM
        cmp #$FF
        beq mfb_9

        cmp #1
        beq mfb_9

        lda R_FAIL1
        ora #$01
        sta R_FAIL1

mfb_9:

.if C128_HOST
        lda R_VDC_SEQ
        cmp #1
        beq mfb_10

        lda R_FAIL1
        ora #$02
        sta R_FAIL1

mfb_10:
        lda R_VDC_FILL
        cmp #1
        beq mfb_done

        lda R_FAIL1
        ora #$04
        sta R_FAIL1
.endif

mfb_done:
        rts

; ======================================================================
; Final result checksum
; ======================================================================

finalise_results:
        lda #$A5
        sta R_DONE

        stz result_sum_lo
        stz result_sum_hi

        ldx #0

fr_sum:
        lda RESULT,x
        clc
        adc result_sum_lo
        sta result_sum_lo

        bcc fr_no_carry
        inc result_sum_hi

fr_no_carry:
        inx
        cpx #$FE
        bne fr_sum

        lda result_sum_lo
        sta R_CHECKSUM

        lda result_sum_hi
        sta R_CHECKSUM+1

        rts

; ======================================================================
; Console helpers
; ======================================================================

        .include "scpu64full_framework.inc"
        .include "scpu64full_cpu.inc"
        .include "scpu64full_memory.inc"
        .include "scpu64full_superram.inc"
        .include "scpu64full_cia.inc"
        .include "scpu64full_vic.inc"

puts:
        sta PTRLO
        sty PTRHI

        ldy #0

puts_loop:
        lda (PTRLO),y
        beq puts_done

        cmp #13
        bne puts_emit
        inc line_count

puts_emit:
        jsr CHROUT

        iny
        bne puts_loop

        inc PTRHI
        bra puts_loop

puts_done:
        lda page_hold
        bne puts_return
        lda line_count
        cmp #20
        bcc puts_return
        jsr page_pause
puts_return:
        rts

wait_target_leave:
        lda raster_target
wtrl_loop:
        cmp D012
        beq wtrl_loop
        rts

newline:
        lda #13
        jsr CHROUT
        inc line_count
        lda page_hold
        bne newline_done
        lda line_count
        cmp #20
        bcc newline_done
        jsr page_pause
newline_done:
        rts

page_pause:
.if AUTOMATED
        lda #147
        jsr CHROUT
        stz line_count
        rts
.else
        inc page_hold
        lda #<msg_page
        ldy #>msg_page
        jsr puts
        jsr wait_fresh_key
        lda #147
        jsr CHROUT
        stz line_count
        stz page_hold
        rts
.endif

page_break:
        lda line_count
        beq page_break_clear
        jsr page_pause
        rts
page_break_clear:
        lda #147
        jsr CHROUT
        rts

wait_key:
        jsr poll_key
        beq wait_key
        rts

wait_fresh_key:
wfk_drain:
        jsr poll_key
        bne wfk_drain
wfk_wait:
        jsr poll_key
        beq wfk_wait
        rts

poll_key:
        jsr SCNKEY
        jmp GETIN

hex8:
        pha

        lsr
        lsr
        lsr
        lsr

        jsr hex_nibble

        pla
        and #$0F

hex_nibble:
        cmp #10
        bcc hn_digit

        clc
        adc #('A'-10)
        jmp CHROUT

hn_digit:
        clc
        adc #'0'
        jmp CHROUT

print_ticks:
        lda ticks_hi
        jsr hex8

        lda ticks_lo
        jsr hex8

        lda #<msg_ticks
        ldy #>msg_ticks
        jmp puts

print_pf:
        cmp #1
        beq ppf_pass

        lda #<msg_fail
        ldy #>msg_fail
        jmp puts

ppf_pass:
        lda #<msg_pass
        ldy #>msg_pass
        jmp puts

print_pfs:
        cmp #$FF
        beq ppfs_skip

        jmp print_pf

ppfs_skip:
        lda #<msg_skip
        ldy #>msg_skip
        jmp puts

; ======================================================================
; Strings
; ======================================================================

msg_title:
        .text 13
        .text "SUPERCPU C64 MODE QUALIFICATION"
        .byte 13
        .text "-------------------------------"
        .byte 13,0

msg_scpu:
        .byte 13
        .text "SUPERCPU IDENTIFICATION"
        .byte 13,0

msg_d0bc:
        .text "$D0BC = $"
        .byte 0

msg_d0b0:
        .text "$D0B0 = $"
        .byte 0

msg_d0b2:
        .text "$D0B2 = $"
        .byte 0

msg_d0b8:
        .text "  $D0B8 = $"
        .byte 0

msg_mode:
        .text "  "
        .byte 0

msg_v2_128:
        .text "V2 C128 MODE"
        .byte 13,0

msg_v2_64:
        .text "V2 C64 MODE"
        .byte 13,0

msg_v1:
        .text "V1"
        .byte 13,0

msg_unknown:
        .text "UNKNOWN"
        .byte 13,0

msg_no_scpu:
        .text "NO ENABLED SUPERCPU DETECTED"
        .byte 13,0

msg_abort:
        .text "SCPU-SPECIFIC TESTS SKIPPED."
        .byte 13,0

msg_cpu:
        .byte 13
        .text "65C816 CORE"
        .byte 13,0

msg_native:
        .text "NATIVE 16 BIT: "
        .byte 0

msg_decimal:
        .text "16 BIT BCD ADC: "
        .byte 0

msg_mmap:
        .byte 13
        .text "6510 PORT / MEMORY MAP"
        .byte 13,0

msg_mmap_result:
        .text "ROM/RAM/I-O SEPARATION: "
        .byte 0

msg_rom:
        .byte 13
        .text "ACTIVE ROM FINGERPRINTS"
        .byte 13,0

msg_basic_sum:
        .text "BASIC   SUM16 $"
        .byte 0

msg_kernal_sum:
        .text "KERNAL  SUM16 $"
        .byte 0

msg_char_sum:
        .text "CHARGEN SUM16 $"
        .byte 0

msg_bank1:
        .byte 13
        .text "SCPU BANK $01 READ-ONLY SUM16 $"
        .byte 0

msg_sr:
        .byte 13
        .text "SUPERRAM"
        .byte 13,0

msg_sr_range:
        .text "AVAILABLE $"
        .byte 0

msg_sr_result:
        .text "SAVE/TEST/RESTORE PAGE: "
        .byte 0

msg_color:
        .byte 13
        .text "COLOR RAM LOW-NIBBLE: "
        .byte 0

msg_cia:
        .byte 13
        .text "CIA"
        .byte 13,0

msg_cia_ddr:
        .text "DDR DC02 DC03 DD02 DD03: "
        .byte 0

msg_cia_icr:
        .text "TIMER-A / ICR READ-CLEAR: "
        .byte 0

msg_cia_cascade:
        .text "TIMER-B <- TIMER-A: "
        .byte 0

msg_tod:
        .text "CIA2 TOD RAW BCD: "
        .byte 0

msg_vicirq:
        .byte 13
        .text "VIC RASTER IRQ / W1C: "
        .byte 0

msg_vicbanks:
        .byte 13
        .text "VIC BANK FETCH TEST"
        .byte 13,0

msg_vicbank_result:
        .text "BANK PASS MASK: $"
        .byte 0

msg_bench:
        .byte 13
        .text "TIMING - CIA2 HOST CLOCK TICKS"
        .byte 13,0

msg_speed_status:
        .text "$D0B8 NOW $"
        .byte 0

msg_b_core:
        .text "CORE LOOP          $"
        .byte 0

msg_b_ram:
        .text "HOST RAM WRITES    $"
        .byte 0

msg_b_vicw:
        .text "VIC WRITES         $"
        .byte 0

msg_b_vicr:
        .text "VIC READS          $"
        .byte 0

msg_b_cia:
        .text "CIA READS          $"
        .byte 0

msg_b_port:
        .text "$01 WRITES         $"
        .byte 0

msg_b_badline:
        .text "BADLINE RAM WRITES $"
        .byte 0

msg_b_border:
        .text "BORDER RAM WRITES  $"
        .byte 0

msg_ticks:
        .text " TICKS"
        .byte 13,0

msg_vdc:
        .byte 13
        .text "VDC IN C64 MODE"
        .byte 13,0

msg_d030:
        .text "$D030 = $"
        .byte 0

msg_vdcr28:
        .text "VDC R28 = $"
        .byte 0

msg_vdc_seq:
        .text "R31 SEQUENTIAL/AUTOINC: "
        .byte 0

msg_vdc_fill:
        .text "BLOCK FILL: "
        .byte 0

msg_vdc_alias:
        .text "$4000 ALIASES $0000: "
        .byte 0

msg_vdc_bench:
        .text "256 VDC REG READS  $"
        .byte 0

msg_yes:
        .text "YES"
        .byte 13,0

msg_no:
        .text "NO"
        .byte 13,0

msg_pass:
        .text "PASS"
        .byte 13,0

msg_fail:
        .text "FAIL"
        .byte 13,0

msg_skip:
        .text "SKIP"
        .byte 13,0

msg_result:
        .byte 13
        .text "FAIL BITMAP $"
        .byte 0

msg_checksum:
        .text "RESULT CHECKSUM $"
        .byte 0

msg_complete:
        .byte 13
        .text "RESULT BLOCK $7E00-$7EFF"
        .byte 13
        .text "DONE MARKER SHOULD BE $A5."
        .byte 13
        .text "CAPTURE RESULTS, THEN RESET."
        .byte 13,0

msg_page:
        .text "PRESS KEY FOR MORE"
        .byte 0

; ======================================================================
; Variables
; ======================================================================

scpu_present:
        .byte 0

line_count:
        .byte 0

page_hold:
        .byte 0

qualification_pass:
        .byte 0

saved_speed_status:
        .byte 0

saved_00:
        .byte 0
saved_01:
        .byte 0
saved_fb:
        .byte 0
saved_fc:
        .byte 0
saved_fd:
        .byte 0
saved_fe:
        .byte 0

mmap_ddr:
        .byte 0
mmap_port:
        .byte 0
mmap_rom_a:
        .byte 0
mmap_rom_e:
        .byte 0
mmap_border:
        .byte 0
mmap_ram_a:
        .byte 0
mmap_ram_e:
        .byte 0
mmap_ram_d:
        .byte 0

rom_ddr:
        .byte 0
rom_port:
        .byte 0

checksum_lo:
        .byte 0
checksum_hi:
        .byte 0

sr_page:
        .byte 0
sr_bank:
        .byte 0
sr_end_page_v:
        .byte 0
sr_end_bank_v:
        .byte 0
sr_temp:
        .byte 0

color_old:
        .byte 0

cia2_cra_old:
        .byte 0
cia2_crb_old:
        .byte 0

cia2_ta_lo_old:
        .byte 0
cia2_ta_hi_old:
        .byte 0
cia2_tb_lo_old:
        .byte 0
cia2_tb_hi_old:
        .byte 0

cia_icr_first:
        .byte 0
cia_icr_second:
        .byte 0
cia_cascade_icr:
        .byte 0

old_irq:
        .word 0

old_d01a:
        .byte 0
old_d012:
        .byte 0
old_d011:
        .byte 0
irq_count:
        .byte 0

benchmark_pass_id:
        .byte 0

bench_old_ram:
        .byte 0
bench_ram_backup:
        .fill 16,0
bench_old_border:
        .byte 0
bench_old_port:
        .byte 0
bench_old_d011:
        .byte 0

timer_remaining_lo:
        .byte 0
timer_remaining_hi:
        .byte 0

ticks_lo:
        .byte 0
ticks_hi:
        .byte 0

raster_target:
        .byte 0

vb_old_pa:
        .byte 0
vb_old_ddra:
        .byte 0

vb_old_d010:
        .byte 0
vb_old_d015:
        .byte 0
vb_old_d017:
        .byte 0
vb_old_d018:
        .byte 0
vb_old_d01b:
        .byte 0
vb_old_d01c:
        .byte 0
vb_old_d01d:
        .byte 0
vb_old_d027:
        .byte 0
vb_old_d028:
        .byte 0

vb_old_x0:
        .byte 0
vb_old_y0:
        .byte 0
vb_old_x1:
        .byte 0
vb_old_y1:
        .byte 0

vb_ptr0_0:
        .byte 0
vb_ptr1_0:
        .byte 0
vb_ptr0_1:
        .byte 0
vb_ptr1_1:
        .byte 0
vb_ptr0_2:
        .byte 0
vb_ptr1_2:
        .byte 0
vb_ptr0_3:
        .byte 0
vb_ptr1_3:
        .byte 0

vb_bank:
        .byte 0
vb_bank_bits:
        .byte 0

vdc_r28:
        .byte 0
vdc_r24:
        .byte 0

vdc_seq_old0:
        .byte 0
vdc_seq_old1:
        .byte 0

vdc_old_0000:
        .byte 0
vdc_old_4000:
        .byte 0

result_sum_lo:
        .byte 0
result_sum_hi:
        .byte 0

; ======================================================================
; Non-destructive backups
; ======================================================================

sr_backup:
        .fill 256,0

vb_save0:
        .fill 64,0

vb_save1:
        .fill 64,0

vb_save2:
        .fill 64,0

vb_save3:
        .fill 64,0

vdc_fill_backup:
        .fill 16,0
