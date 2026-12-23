; ======================================================================
; breakout128.asm - Breakout for the SuperCPU 128
; 64tass source.  Load address $2000, run with SYS 8192.
;
;   LOAD"BREAKOUT128",8,1
;   SYS 8192
;
; C128 MODE, 40 COLUMNS.  Joystick in PORT 2.  RUN/STOP quits.
;
; WHAT IT IS FOR
;
; A game is a different kind of test from a qualification suite.  It runs
; the CPU flat out inside a frame-locked loop, mixes SuperRAM access with
; host screen writes at high rate, and any dropped or reordered write
; shows up immediately as a brick that will not die, a ball that tunnels
; through the paddle, or flicker.  Those are failure modes a pass/fail
; test would never produce.
;
; It is deliberately built on the parts of the machine that are ours:
;
;   65816 NATIVE MODE throughout - entered with CLC/XCE and never left
;   until exit.  Ball position and velocity are 16-bit, so the physics
;   runs in 16-bit accumulator mode (REP #$20) rather than as pairs of
;   8-bit adds.
;
;   SUPERRAM HOLDS THE PLAYFIELD ITSELF, not just a copy of it.  The
;   master levels are pushed from bank $00 up to $02:0000 with MVN at
;   startup.  Starting a level block-moves it to $02:1000 with a second
;   MVN whose source and destination banks are BOTH $02, so that transfer
;   never touches host memory at all.  From then on the game reads and
;   clears bricks at $02:1000 with LDA/STA long,X - there is no copy in
;   bank $00 to fall back on.
;
;   MVN block moves in three directions: bank $00 to $02 for the upload,
;   and $02 to $02 for the level start.  Both need 16-bit A, X and Y
;   together (REP #$30), and both leave the data bank register pointing
;   at the destination, which has to be put back.
;
;   LONG ADDRESSING on the hot path.  Every brick test and every brick
;   removal is a long access to bank $02, once per frame minimum.
;
; If there is no SuperCPU the banks above $01 do not exist, the level
; comes back as garbage and the screen fills with bricks that cannot be
; cleared.  That is the correct outcome for a SuperCPU test program, but
; it is worth knowing before assuming the game is broken.
;
; PHYSICS
;
; Ball position is 8.8 fixed point in character cells: the high byte is
; the cell and the low byte the fraction.  Velocity is signed 16-bit in
; the same units, so a velocity of $0080 is half a cell per frame.  The
; loop is locked to the raster, so the SuperCPU's speed buys headroom
; rather than a faster ball.
; ======================================================================

        .cpu "65816"
        .as
        .xs

        * = $2000

; ----------------------------------------------------------------------
; Hardware
; ----------------------------------------------------------------------
CHROUT          = $FFD2
SCREEN          = $0400
COLOUR          = $D800
RASTER          = $D012
D011            = $D011
D020            = $D020
D021            = $D021
CIA1_PRA        = $DC00
CIA1_PRB        = $DC01
CIA1_DDRA       = $DC02
MODE80          = $D7           ; C128: bit 7 set means 80 columns

SCPU_FAST       = $D07B
SCPU_SLOW       = $D07A

; Zero page.  $FB-$FE are free in C128 BASIC across a SYS.
sptr            = $FB           ; screen pointer
cptr            = $FD           ; colour pointer

; ----------------------------------------------------------------------
; Playfield
; ----------------------------------------------------------------------
BRICK_ROWS      = 6
BRICK_COLS      = 10
BRICK_W         = 4             ; characters per brick; 10*4 = 40
BRICK_TOP       = 3             ; first brick row on screen
PADDLE_ROW      = 22
PADDLE_W        = 5
TOP_ROW         = 1             ; ball bounces off this row
LEVEL_BYTES     = BRICK_ROWS * BRICK_COLS
NUM_LEVELS      = 3
START_LIVES     = 3

; SuperRAM.  Bank $02 is the first SuperRAM bank; $00 is the host image
; and $01 the SuperCPU's own ROM/SRAM, so neither is ours to use.
SR_BANK         = $02
SR_LEVELS       = $0000         ; master level table at $02:0000
SR_LIVE         = $1000         ; the level being played, at $02:1000

CH_BRICK        = $A0           ; reverse space
CH_BALL         = $51           ; filled circle
CH_PADDLE       = $A0
CH_SPACE        = $20

; ======================================================================
; Entry
; ======================================================================
start:
        jsr check_40col
        bcc go                  ; carry clear = we are in 40 columns
        rts

go:
        sei
        jsr save_state

        clc
        xce                     ; NATIVE MODE - everything below is 65816
        sep #$30
        .as
        .xs

        sta SCPU_FAST           ; the loop is raster-locked, so this is
                                ; headroom rather than a faster ball

        jsr upload_levels       ; bank $00 -> bank $02, via MVN

        lda #0
        sta level
        lda #START_LIVES
        sta lives
        lda #0
        sta score
        sta score+1

new_level:
        jsr fetch_level         ; master -> live, inside SuperRAM
        jsr draw_field
        jsr reset_ball

game_loop:
        jsr wait_raster
        jsr move_paddle
        jsr move_ball
        jsr check_stop
        lda quit_flag
        bne finished

        lda bricks_left
        bne gl_alive
        ; level cleared
        inc level
        lda level
        cmp #NUM_LEVELS
        bcc new_level
        lda #0
        sta level               ; wrap round and keep going
        bra new_level

gl_alive:
        lda lives
        bne game_loop

finished:
        sta SCPU_SLOW           ; leave the machine at 1 MHz

        sec
        xce                     ; back to emulation for the KERNAL
        .as
        .xs

        jsr restore_state
        cli
        rts

; ----------------------------------------------------------------------
; check_40col - refuse politely if the C128 is showing 80 columns.
;
; The playfield is drawn straight into the VIC's 40-column screen at
; $0400.  In 80-column mode that memory is not what is displayed, so the
; game would run invisibly.  Carry set means "do not run".
; ----------------------------------------------------------------------
check_40col:
        lda MODE80
        bpl c40_ok
        ldx #0
c40_msg:
        lda msg_need40,x
        beq c40_bad
        jsr CHROUT
        inx
        bra c40_msg
c40_bad:
        sec
        rts
c40_ok:
        clc
        rts

; ----------------------------------------------------------------------
; save_state / restore_state - leave the machine as it was found.
; ----------------------------------------------------------------------
save_state:
        lda D020
        sta sv_d020
        lda D021
        sta sv_d021
        lda CIA1_DDRA
        sta sv_ddra
        rts

restore_state:
        lda sv_d020
        sta D020
        lda sv_d021
        sta D021
        lda sv_ddra
        sta CIA1_DDRA
        lda #147                ; clear, so the editor has a sane screen
        jsr CHROUT
        rts

; ----------------------------------------------------------------------
; upload_levels - copy the level table from bank $00 into SuperRAM.
;
; MVN needs 16-bit A, X and Y: A is count-1, X the source address, Y the
; destination.  The operand order is source bank, destination bank.
;
; MVN leaves the DATA BANK REGISTER set to the destination bank, which
; would silently redirect every absolute access afterwards - so it is put
; back to $00 immediately.  That is the classic 65816 trap and it is why
; this is a subroutine rather than inline.
; ----------------------------------------------------------------------
upload_levels:
        rep #$30
        .al
        .xl
        lda #(LEVEL_BYTES * NUM_LEVELS) - 1
        ldx #levels
        ldy #SR_LEVELS
        mvn $00, SR_BANK
        sep #$30
        .as
        .xs
        lda #$00                ; restore DBR
        pha
        plb
        rts

; ----------------------------------------------------------------------
; fetch_level - copy the current level back out of SuperRAM.
;
; The round trip is the point: the level that gets played is the one that
; came back from bank $02, not the one in program memory.
; ----------------------------------------------------------------------
fetch_level:
        ; source = SR_LEVELS + level * LEVEL_BYTES
        lda level
        sta mul_a
        lda #LEVEL_BYTES
        sta mul_b
        jsr mul8                ; -> mul_r (16 bit)

        ; Master to live copy, SuperRAM to SuperRAM: source and
        ; destination banks are both $02, so this block move never
        ; touches host memory at all.
        rep #$30
        .al
        .xl
        lda #LEVEL_BYTES - 1
        ldx mul_r
        ldy #SR_LIVE
        mvn SR_BANK, SR_BANK
        sep #$30
        .as
        .xs
        lda #$00                ; MVN left DBR at $02
        pha
        plb

        ; Count what came back, reading SuperRAM long.  This doubles as
        ; the check that the round trip worked: a level that reads back
        ; as garbage gives a brick count far from the real one.
        ldx #0
        ldy #0
fl_count:
        lda SR_BANK << 16 | SR_LIVE,x
        beq fl_next
        iny
fl_next:
        inx
        cpx #LEVEL_BYTES
        bne fl_count
        sty bricks_left
        rts

; ----------------------------------------------------------------------
; mul8 - mul_a * mul_b -> mul_r, 8x8 into 16.  Shift and add; there is no
; hardware multiply on a 65816 either.
; ----------------------------------------------------------------------
mul8:
        lda #0
        sta mul_r
        sta mul_r+1
        sta mul_bh              ; the high half of the shifted multiplicand
        ldx #8
mul_loop:
        lsr mul_a
        bcc mul_skip
        clc
        lda mul_r
        adc mul_b
        sta mul_r
        lda mul_r+1
        adc mul_bh
        sta mul_r+1
mul_skip:
        asl mul_b
        rol mul_bh
        dex
        bne mul_loop
        rts

; ----------------------------------------------------------------------
; draw_field - clear the screen, draw every surviving brick, the paddle,
; the score line and the border colours.
; ----------------------------------------------------------------------
draw_field:
        lda #0
        sta D020
        sta D021                ; black on black

        ldx #0
        lda #CH_SPACE
df_clear:
        sta SCREEN,x
        sta SCREEN+$100,x
        sta SCREEN+$200,x
        sta SCREEN+$300,x
        inx
        bne df_clear

        ldx #0
        lda #1                  ; white
df_col:
        sta COLOUR,x
        sta COLOUR+$100,x
        sta COLOUR+$200,x
        sta COLOUR+$300,x
        inx
        bne df_col

        ; bricks
        lda #0
        sta brow
df_row:
        lda #0
        sta bcol
df_cell:
        jsr draw_brick
        inc bcol
        lda bcol
        cmp #BRICK_COLS
        bne df_cell
        inc brow
        lda brow
        cmp #BRICK_ROWS
        bne df_row

        jsr draw_paddle
        jsr draw_score
        rts

; ----------------------------------------------------------------------
; draw_brick - draw or erase the brick at (brow, bcol), reading its
; state from the live playfield in SuperRAM.
; ----------------------------------------------------------------------
draw_brick:
        ; index = brow * BRICK_COLS + bcol
        lda brow
        sta mul_a
        lda #BRICK_COLS
        sta mul_b
        jsr mul8
        clc
        lda mul_r
        adc bcol
        sta bidx

        ; Column FIRST: set_row_ptr adds rp_col, so computing the column
        ; after calling it would use the previous brick's value.
        lda bcol
        asl
        asl                     ; * BRICK_W
        sta rp_col

        lda brow
        clc
        adc #BRICK_TOP
        jsr set_row_ptr

        ldx bidx
        lda SR_BANK << 16 | SR_LIVE,x
        bne db_solid
        lda #CH_SPACE
        bra db_put
db_solid:
        lda #CH_BRICK
db_put:
        sta db_char

        ldy #BRICK_W
db_loop:
        lda db_char
        sta (sptr)
        lda brow                ; one colour per brick row
        clc
        adc #2                  ; 2..7: red, purple, green, blue, yellow, grey
        sta (cptr)
        inc sptr
        bne db_s1
        inc sptr+1
db_s1:
        inc cptr
        bne db_s2
        inc cptr+1
db_s2:
        dey
        bne db_loop
        rts

; ----------------------------------------------------------------------
; set_row_ptr - sptr/cptr point at screen row A, column X.
;
; A row-offset table rather than a multiply: this is called for every
; brick and every ball movement, and it is the kind of inner-loop cost
; worth paying attention to even at 20 MHz.
; ----------------------------------------------------------------------
set_row_ptr:
        tay
        clc
        lda row_lo,y
        adc rp_col
        sta sptr
        sta cptr
        lda row_hi,y
        adc #0
        sta sptr+1
        clc
        adc #(>COLOUR) - (>SCREEN)
        sta cptr+1
        rts

; ----------------------------------------------------------------------
; put_char - character A at row rp_row, column rp_col, colour rp_col_c.
; ----------------------------------------------------------------------
put_char:
        sta pc_char
        lda rp_row
        jsr set_row_ptr
        lda pc_char
        sta (sptr)
        lda rp_col_c
        sta (cptr)
        rts

; ----------------------------------------------------------------------
; draw_paddle / erase_paddle
; ----------------------------------------------------------------------
draw_paddle:
        lda #CH_PADDLE
        sta dp_char
        bra dp_go
erase_paddle:
        lda #CH_SPACE
        sta dp_char
dp_go:
        lda px
        sta rp_col
        lda #PADDLE_ROW
        jsr set_row_ptr
        ldy #PADDLE_W
dp_loop:
        lda dp_char
        sta (sptr)
        lda #7                  ; yellow
        sta (cptr)
        inc sptr
        bne dp_s1
        inc sptr+1
dp_s1:
        inc cptr
        bne dp_s2
        inc cptr+1
dp_s2:
        dey
        bne dp_loop
        rts

; ----------------------------------------------------------------------
; move_paddle - joystick port 2.
;
; PORT A must be switched to INPUT to read the stick, because the KERNAL
; normally drives it as the keyboard column scan.  check_stop puts it
; back to output for its own read, so the two cannot be merged.
; ----------------------------------------------------------------------
move_paddle:
        lda #$00
        sta CIA1_DDRA
        lda CIA1_PRA
        sta joy

        and #$04                ; left
        bne mp_right
        lda px
        beq mp_done
        jsr erase_paddle
        dec px
        dec px
        lda px
        bpl mp_draw
        lda #0
        sta px
        bra mp_draw

mp_right:
        lda joy
        and #$08                ; right
        bne mp_done
        lda px
        cmp #40 - PADDLE_W
        bcs mp_done
        jsr erase_paddle
        inc px
        inc px
        lda px
        cmp #40 - PADDLE_W
        bcc mp_draw
        lda #40 - PADDLE_W
        sta px
mp_draw:
        jsr draw_paddle
mp_done:
        rts

; ----------------------------------------------------------------------
; move_ball - the 16-bit part.
;
; Position and velocity are 8.8 fixed point, so a frame's movement is a
; single 16-bit add rather than a pair of 8-bit ones.  This is where
; native mode actually earns its place.
; ----------------------------------------------------------------------
move_ball:
        jsr erase_ball

        rep #$20
        .al
        clc
        lda bx
        adc vx
        sta bx
        clc
        lda by
        adc vy
        sta by
        sep #$20
        .as

        ; ---- walls ----
        ; Cell X is the high byte, so a ball that walks off the left edge
        ; wraps to $FF rather than going negative in any testable sense.
        ; One unsigned compare catches both edges; the sign bit then says
        ; which one it was.
        lda bx+1
        cmp #40
        bcc mb_y                ; 0..39 is on screen
        bpl mb_hit_right
        ; negative: left wall
        lda #0
        sta bx
        lda #0
        sta bx+1
        jsr negate_vx
        bra mb_y
mb_hit_right:
        lda #0
        sta bx
        lda #39
        sta bx+1
        jsr negate_vx

mb_y:
        lda by+1
        cmp #TOP_ROW
        bcs mb_notop
        lda #0
        sta by
        lda #TOP_ROW
        sta by+1
        jsr negate_vy
        bra mb_bricks
mb_notop:
        cmp #$80
        bcc mb_bricks
        lda #0                  ; underflowed past the top
        sta by
        lda #TOP_ROW
        sta by+1
        jsr negate_vy

mb_bricks:
        jsr hit_brick
        jsr hit_paddle
        jsr check_lost
        jsr draw_ball
        rts

negate_vx:
        rep #$20
        .al
        sec
        lda #0
        sbc vx
        sta vx
        sep #$20
        .as
        rts

negate_vy:
        rep #$20
        .al
        sec
        lda #0
        sbc vy
        sta vy
        sep #$20
        .as
        rts

; ----------------------------------------------------------------------
; hit_brick - if the ball's cell holds a brick, remove it.
;
; The brick is both read and cleared in SuperRAM with LONG ADDRESSING.
; There is no copy in bank $00 to fall back on, so if bank $02 ever fails
; to hold a write the brick simply will not die - a failure that is
; obvious on screen within one frame and needs no instrumentation.
; ----------------------------------------------------------------------
hit_brick:
        lda by+1
        sec
        sbc #BRICK_TOP
        bcc hb_done             ; above the brick field
        cmp #BRICK_ROWS
        bcs hb_done             ; below it
        sta brow

        lda bx+1
        lsr
        lsr                     ; / BRICK_W
        sta bcol

        lda brow
        sta mul_a
        lda #BRICK_COLS
        sta mul_b
        jsr mul8
        clc
        lda mul_r
        adc bcol
        sta bidx

        ldx bidx
        lda SR_BANK << 16 | SR_LIVE,x
        beq hb_done             ; already gone

        lda #0
        sta SR_BANK << 16 | SR_LIVE,x

        jsr draw_brick          ; redraw as blank
        jsr negate_vy

        dec bricks_left

        clc                     ; score += 10
        lda score
        adc #10
        sta score
        lda score+1
        adc #0
        sta score+1
        jsr draw_score
hb_done:
        rts

; ----------------------------------------------------------------------
; hit_paddle - bounce, with the angle depending on where it struck.
; ----------------------------------------------------------------------
hit_paddle:
        lda by+1
        cmp #PADDLE_ROW
        bne hp_done
        lda bx+1
        sec
        sbc px
        bcc hp_done             ; left of the paddle
        cmp #PADDLE_W
        bcs hp_done             ; right of it
        sta hp_off

        lda #0                  ; put the ball back on top of the paddle
        sta by
        lda #PADDLE_ROW - 1
        sta by+1
        jsr negate_vy

        ; Outer thirds angle the ball away, the middle straightens it up.
        lda hp_off
        cmp #1
        bcs hp_mid
        lda #$FF                ; hard left
        sta vx+1
        lda #$40
        sta vx
        bra hp_done
hp_mid:
        cmp #PADDLE_W - 1
        bcc hp_done
        lda #$00                ; hard right
        sta vx+1
        lda #$C0
        sta vx
hp_done:
        rts

; ----------------------------------------------------------------------
; check_lost - ball below the paddle row.
; ----------------------------------------------------------------------
check_lost:
        lda by+1
        cmp #PADDLE_ROW + 1
        bcc cl_done
        cmp #$80
        bcs cl_done             ; negative, not lost
        dec lives
        beq cl_done
        jsr reset_ball
cl_done:
        rts

; ----------------------------------------------------------------------
; reset_ball - centre, moving up.
; ----------------------------------------------------------------------
reset_ball:
        lda #0
        sta bx
        lda #20
        sta bx+1
        lda #0
        sta by
        lda #PADDLE_ROW - 4
        sta by+1
        lda #$80                ; +0.5 cells per frame
        sta vx
        lda #$00
        sta vx+1
        lda #$80                ; -0.5: $FF80
        sta vy
        lda #$FF
        sta vy+1
        lda #17
        sta px
        jsr draw_paddle
        jsr draw_ball
        rts

; ----------------------------------------------------------------------
; draw_ball / erase_ball
; ----------------------------------------------------------------------
draw_ball:
        lda bx+1
        sta rp_col
        lda by+1
        sta rp_row
        lda #1                  ; white
        sta rp_col_c
        lda #CH_BALL
        jmp put_char

erase_ball:
        lda bx+1
        cmp #40
        bcs eb_done
        lda by+1
        cmp #25
        bcs eb_done
        lda bx+1
        sta rp_col
        lda by+1
        sta rp_row
        lda #0
        sta rp_col_c
        lda #CH_SPACE
        jmp put_char
eb_done:
        rts

; ----------------------------------------------------------------------
; draw_score - four digits on the top row, plus lives.
; ----------------------------------------------------------------------
draw_score:
        lda score
        sta ds_val
        lda score+1
        sta ds_val+1

        ldx #0                  ; digit position
ds_digit:
        lda #0
        sta ds_cnt
ds_sub:
        sec
        lda ds_val
        sbc ds_pow_lo,x
        tay
        lda ds_val+1
        sbc ds_pow_hi,x
        bcc ds_emit
        sty ds_val
        sta ds_val+1
        inc ds_cnt
        bra ds_sub
ds_emit:
        lda ds_cnt
        clc
        adc #$30
        sta SCREEN + 1,x        ; screen codes: '0' is $30 here too
        inx
        cpx #4
        bne ds_digit

        lda lives
        clc
        adc #$30
        sta SCREEN + 38
        rts

; ----------------------------------------------------------------------
; wait_raster - one frame.  Waiting for a specific line rather than any
; change keeps the loop locked to 50/60 Hz no matter how fast the CPU is,
; which is the whole reason the game plays the same at 1 MHz and 20 MHz.
; ----------------------------------------------------------------------
wait_raster:
wr_low:
        lda RASTER
        cmp #250
        bne wr_low
wr_high:
        lda RASTER
        cmp #250
        beq wr_high
        rts

; ----------------------------------------------------------------------
; check_stop - RUN/STOP quits.
;
; Port A goes back to OUTPUT for the keyboard scan, which is why this
; cannot share a read with the joystick.
; ----------------------------------------------------------------------
check_stop:
        lda #$FF
        sta CIA1_DDRA
        lda #$7F
        sta CIA1_PRA
        lda CIA1_PRB
        and #$80
        bne cs_done
        lda #1
        sta quit_flag
cs_done:
        rts

; ======================================================================
; Data
; ======================================================================
sv_d020:        .byte 0
sv_d021:        .byte 0
sv_ddra:        .byte 0
quit_flag:      .byte 0
level:          .byte 0
lives:          .byte 0
score:          .word 0
bricks_left:    .byte 0
px:             .byte 17
joy:            .byte 0
brow:           .byte 0
bcol:           .byte 0
bidx:           .byte 0
db_char:        .byte 0
dp_char:        .byte 0
pc_char:        .byte 0
rp_row:         .byte 0
rp_col:         .byte 0
rp_col_c:       .byte 0
hp_off:         .byte 0
mul_a:          .byte 0
mul_b:          .byte 0
mul_bh:         .byte 0
mul_r:          .word 0
ds_val:         .word 0
ds_cnt:         .byte 0

bx:             .word 0         ; 8.8 fixed point
by:             .word 0
vx:             .word 0
vy:             .word 0

ds_pow_lo:      .byte <1000, <100, <10, <1
ds_pow_hi:      .byte >1000, >100, >10, >1

; Screen row offsets, $0400 + row*40.
row_lo:
        .byte <($0400 + 0*40),  <($0400 + 1*40),  <($0400 + 2*40)
        .byte <($0400 + 3*40),  <($0400 + 4*40),  <($0400 + 5*40)
        .byte <($0400 + 6*40),  <($0400 + 7*40),  <($0400 + 8*40)
        .byte <($0400 + 9*40),  <($0400 + 10*40), <($0400 + 11*40)
        .byte <($0400 + 12*40), <($0400 + 13*40), <($0400 + 14*40)
        .byte <($0400 + 15*40), <($0400 + 16*40), <($0400 + 17*40)
        .byte <($0400 + 18*40), <($0400 + 19*40), <($0400 + 20*40)
        .byte <($0400 + 21*40), <($0400 + 22*40), <($0400 + 23*40)
        .byte <($0400 + 24*40)
row_hi:
        .byte >($0400 + 0*40),  >($0400 + 1*40),  >($0400 + 2*40)
        .byte >($0400 + 3*40),  >($0400 + 4*40),  >($0400 + 5*40)
        .byte >($0400 + 6*40),  >($0400 + 7*40),  >($0400 + 8*40)
        .byte >($0400 + 9*40),  >($0400 + 10*40), >($0400 + 11*40)
        .byte >($0400 + 12*40), >($0400 + 13*40), >($0400 + 14*40)
        .byte >($0400 + 15*40), >($0400 + 16*40), >($0400 + 17*40)
        .byte >($0400 + 18*40), >($0400 + 19*40), >($0400 + 20*40)
        .byte >($0400 + 21*40), >($0400 + 22*40), >($0400 + 23*40)
        .byte >($0400 + 24*40)

; ----------------------------------------------------------------------
; Levels.  One byte per brick, non-zero means present.  These are the
; MASTER copies in bank $00; they are pushed into SuperRAM at startup and
; every level actually played is read back out of bank $02.
; ----------------------------------------------------------------------
levels:
        ; level 1 - solid wall
        .fill 60, 1

        ; level 2 - checkerboard
        .byte 1,0,1,0,1,0,1,0,1,0
        .byte 0,1,0,1,0,1,0,1,0,1
        .byte 1,0,1,0,1,0,1,0,1,0
        .byte 0,1,0,1,0,1,0,1,0,1
        .byte 1,0,1,0,1,0,1,0,1,0
        .byte 0,1,0,1,0,1,0,1,0,1

        ; level 3 - pyramid
        .byte 0,0,0,0,1,1,0,0,0,0
        .byte 0,0,0,1,1,1,1,0,0,0
        .byte 0,0,1,1,1,1,1,1,0,0
        .byte 0,1,1,1,1,1,1,1,1,0
        .byte 1,1,1,1,1,1,1,1,1,1
        .byte 1,1,1,1,1,1,1,1,1,1

msg_need40:
        .text "BREAKOUT128 NEEDS 40 COLUMNS."
        .byte 13
        .text "PRESS THE 40/80 KEY AND RERUN."
        .byte 13, 0
