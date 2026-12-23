; ======================================================================
; sprite64.asm - VIC sprites: display, collision, expansion, banks
; 64tass source.  Load address $2000, run with SYS 8192.
;
;   LOAD"SPRITE64",8,1
;   SYS 8192
;
; WHY THIS TEST EXISTS
;
; Sprites are the VIC's most demanding fetch: it reads sprite pointers
; from the end of the video matrix and 63 bytes of sprite data from the
; current 16K bank, every frame, during badlines it does not control.
; On an accelerator all of that data has to be in the REAL machine's
; DRAM, so sprites are a direct test of whether the write mirror covers
; the address a program actually chose - including sprite pointers,
; which live at matrix+$3F8 and are easy to miss.
;
; Checked here:
;   T1  the eight sprite pointers and their data are visible to the VIC
;       (eight sprites appear on screen, held for a photograph)
;   T2  sprite-to-sprite collision, $D01E, and its clear-on-read
;   T3  sprite-to-background collision, $D01F
;   T4  X expansion, Y expansion and multicolour registers read back
;
; T1 is a picture, not a pass/fail: eight solid blocks in a row means the
; VIC is fetching sprite data correctly.  Missing or corrupted blocks
; mean the data or the pointers never reached host DRAM.
;
; Output is paged - nothing scrolls without a keypress.
; ======================================================================

        .cpu "65816"

        * = $2000

D001            = $D001
D015            = $D015         ; sprite enable
D017            = $D017         ; Y expand
D01B            = $D01B         ; sprite/background priority
D01C            = $D01C         ; multicolour
D01D            = $D01D         ; X expand
D01E            = $D01E         ; sprite-sprite collision
D01F            = $D01F         ; sprite-background collision
D025            = $D025
D026            = $D026
D027            = $D027         ; sprite 0 colour
SPRPTR          = $07F8         ; matrix $0400 + $3F8

start:
        lda #147
        jsr CHROUT
        lda #0
        sta line_count

        lda #<msg_title
        ldy #>msg_title
        jsr prl
        jsr newline

        jsr save_vic
        jsr build_sprite

        jsr test_display
        jsr test_ss_collide
        jsr test_sb_collide
        jsr test_registers

        jsr restore_vic

        jsr newline
        lda #<msg_done
        ldy #>msg_done
        jsr prl
        jsr wait_key
        rts

; ----------------------------------------------------------------------
; Save and restore everything we disturb.  A test that leaves sprites
; enabled and a collision latched makes the NEXT test lie.
; ----------------------------------------------------------------------
save_vic:
        ldx #$2F
sv_loop:
        lda $D000,x
        sta vic_save,x
        dex
        bpl sv_loop
        ldx #7
sv_ptr:
        lda SPRPTR,x
        sta ptr_save,x
        dex
        bpl sv_ptr
        rts

restore_vic:
        lda #0
        sta D015                ; sprites off first, then the rest
        ldx #$2F
rv_loop:
        lda vic_save,x
        sta $D000,x
        dex
        bpl rv_loop
        ldx #7
rv_ptr:
        lda ptr_save,x
        sta SPRPTR,x
        dex
        bpl rv_ptr
        lda D01E                ; clear latched collisions on the way out
        lda D01F
        rts

; ----------------------------------------------------------------------
; Build a solid 24x21 sprite at $0340 (cassette buffer, block $0D).
;
; $0340 is inside VIC bank 0 and is not used while this program runs.
; Block number is $0340/64 = $0D.
; ----------------------------------------------------------------------
SPRITE_ADDR     = $0340
SPRITE_BLOCK    = SPRITE_ADDR / 64

build_sprite:
        ldx #0
        lda #$FF
bs_loop:
        sta SPRITE_ADDR,x
        inx
        cpx #63
        bne bs_loop
        rts

; ----------------------------------------------------------------------
; TEST 1 - eight sprites on screen, held.
;
; All eight point at the same block and are spread across the screen at
; the same Y.  This exercises the pointer fetch at $07F8-$07FF and the
; 63-byte data fetch, both of which the VIC reads from host DRAM.
; ----------------------------------------------------------------------
test_display:
        lda #<msg_t1
        ldy #>msg_t1
        jsr prl
        lda #<msg_t1b
        ldy #>msg_t1b
        jsr prl
        jsr wait_key

        lda #0
        sta D015                ; off while we set up
        lda #0
        sta D01C                ; not multicolour
        sta D017
        sta D01D                ; no expansion

        ldx #0
td_setup:
        lda #SPRITE_BLOCK
        sta SPRPTR,x

        txa
        asl                     ; sprite n uses $D000+2n / $D001+2n
        tay
        txa
        asl
        asl
        asl
        asl                     ; n*16
        clc
        adc #40                 ; first sprite at X=40
        sta $D000,y
        lda #120
        sta $D001,y

        txa
        clc
        adc #1                  ; colours 1..8, all visible on black
        sta D027,x

        inx
        cpx #8
        bne td_setup

        lda #0
        sta $D010               ; all X positions under 256
        lda #$FF
        sta D015                ; all eight on

        jsr wait_key            ; hold for the camera

        lda #0
        sta D015
        rts

; ----------------------------------------------------------------------
; TEST 2 - sprite-to-sprite collision and clear-on-read.
;
; Put two sprites at the same position, let a frame pass, and read
; $D01E.  Both bits must set.  The register clears on read, so a second
; read in the same breath must return zero - a model that keeps the bits
; latched will fail here, and games that poll collisions depend on the
; clear.
; ----------------------------------------------------------------------
test_ss_collide:
        lda #<msg_t2
        ldy #>msg_t2
        jsr prl

        lda #0
        sta D015
        lda D01E                ; clear any stale latch

        lda #SPRITE_BLOCK
        sta SPRPTR
        sta SPRPTR+1
        lda #100
        sta $D000
        sta $D002               ; sprite 1 exactly on top of sprite 0
        lda #120
        sta $D001
        sta $D003
        lda #0
        sta $D010
        lda #$03
        sta D015

        jsr wait_frames

        lda D01E
        sta t2_first
        lda D01E
        sta t2_second

        lda #0
        sta D015

        lda #<msg_coll
        ldy #>msg_coll
        jsr puts
        lda t2_first
        jsr hex8
        jsr space
        lda t2_second
        jsr hex8
        jsr newline

        lda t2_first
        cmp #$03                ; sprites 0 and 1
        bne t2_fail
        lda t2_second
        bne t2_fail             ; must have cleared on read
        lda #<msg_t2r
        ldy #>msg_t2r
        jmp prl_ok
t2_fail:
        lda #<msg_t2r
        ldy #>msg_t2r
        jmp prl_bad

; ----------------------------------------------------------------------
; TEST 3 - sprite-to-background collision.
;
; The screen is full of text from this program's own output, so placing a
; sprite over the text area collides with foreground pixels.  Sprite 0 is
; parked over the top-left of the text and $D01F must report it.
; ----------------------------------------------------------------------
test_sb_collide:
        lda #<msg_t3
        ldy #>msg_t3
        jsr prl

        lda #0
        sta D015
        lda D01F                ; clear stale

        lda #SPRITE_BLOCK
        sta SPRPTR
        lda #40
        sta $D000
        lda #60
        sta $D001
        lda #0
        sta $D010
        sta D01B                ; sprite in front, still collides
        lda #$01
        sta D015

        jsr wait_frames

        lda D01F
        sta t3_val

        lda #0
        sta D015

        lda #<msg_bgcoll
        ldy #>msg_bgcoll
        jsr puts
        lda t3_val
        jsr hex8
        jsr newline

        lda t3_val
        and #$01
        beq t3_fail
        lda #<msg_t3r
        ldy #>msg_t3r
        jmp prl_ok
t3_fail:
        lda #<msg_t3r
        ldy #>msg_t3r
        jmp prl_bad

; ----------------------------------------------------------------------
; TEST 4 - expansion and multicolour registers read back what is written.
;
; These are plain VIC registers, but on an accelerator a register write
; has to reach the real chip rather than a shadow copy, so a read-back
; mismatch means I/O writes are not landing where they should.
; ----------------------------------------------------------------------
test_registers:
        lda #<msg_t4
        ldy #>msg_t4
        jsr prl

        ldy #0                  ; mismatch count
        ldx #0
t4_loop:
        lda t4_regs,x
        sta PTRLO
        lda #$D0
        sta PTRHI
        lda #$A5
        sta t4_tmp
        phy
        ldy #0
        lda t4_tmp
        sta (PTRLO),y
        lda (PTRLO),y
        ply
        cmp #$A5
        beq t4_next
        iny
t4_next:
        inx
        cpx #3
        bne t4_loop
        sty t4_bad

        lda #<msg_regs
        ldy #>msg_regs
        jsr puts
        lda t4_bad
        jsr hex8
        jsr newline

        lda t4_bad
        bne t4_fail
        lda #<msg_t4r
        ldy #>msg_t4r
        jmp prl_ok
t4_fail:
        lda #<msg_t4r
        ldy #>msg_t4r
        jmp prl_bad

; ----------------------------------------------------------------------
; wait_frames - let the VIC scan a few whole frames so the collision
; latches have something to latch.  Uses the jiffy clock so it does not
; depend on CPU speed, which on this machine is the whole point.
; ----------------------------------------------------------------------
wait_frames:
        lda $A2
        clc
        adc #5
        sta wf_target
wf_loop:
        lda $A2
        cmp wf_target
        bne wf_loop
        rts

; ----------------------------------------------------------------------

        .include "common.inc"

; ----------------------------------------------------------------------
; Data
; ----------------------------------------------------------------------
vic_save:       .fill 48, 0
ptr_save:       .fill 8, 0
t2_first:       .byte 0
t2_second:      .byte 0
t3_val:         .byte 0
t4_bad:         .byte 0
t4_tmp:         .byte 0
wf_target:      .byte 0

; $D017 Y expand, $D01C multicolour, $D01D X expand
t4_regs:        .byte $17, $1C, $1D

msg_title:
        .text "SCPU128 - SPRITES"
        .byte 0
msg_t1:
        .text "T1 EIGHT SPRITES - PHOTOGRAPH IT"
        .byte 0
msg_t1b:
        .text "   EXPECT 8 BLOCKS IN A ROW"
        .byte 0
msg_t2:
        .text "T2 SPRITE-SPRITE COLLISION"
        .byte 0
msg_t2r:
        .text "   RESULT (EXPECT 03 THEN 00)"
        .byte 0
msg_coll:
        .text "   $D01E: "
        .byte 0
msg_t3:
        .text "T3 SPRITE-BACKGROUND COLLISION"
        .byte 0
msg_t3r:
        .text "   RESULT"
        .byte 0
msg_bgcoll:
        .text "   $D01F: "
        .byte 0
msg_t4:
        .text "T4 EXPAND / MULTICOLOUR REGS"
        .byte 0
msg_t4r:
        .text "   RESULT"
        .byte 0
msg_regs:
        .text "   MISMATCHES $"
        .byte 0
msg_done:
        .text "END - PRESS A KEY"
        .byte 0
