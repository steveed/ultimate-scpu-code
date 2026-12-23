; ======================================================================
; boing128.asm - the bouncing checkered ball, C128 40-column mode
; 64tass source.  Load address $2000, run with SYS 8192.
;
;   LOAD"BOING128",8,1
;   SYS 8192
;
; C128 MODE, 40 COLUMNS.  RUN/STOP quits.
;
; HOW IT IS DONE
;
; The ball is not computed per frame.  At startup a TEXTURE TABLE is built
; in SuperRAM: one byte for every pixel of the ball's bounding box, holding
; that pixel's longitude band in the low nibble and its latitude band in
; the high nibble, or $FF if the pixel lies outside the sphere.  Drawing a
; frame is then a table read, an add of the current rotation angle, an XOR
; and a mask - about ten cycles a pixel instead of a square root and an
; arc tangent.
;
;     colour = ((longitude + angle) EOR latitude) AND 1
;
; That is the whole of the checkerboard.  Rotation is an ADD, which is why
; the ball can spin at fifty frames a second on a machine with no multiply.
;
; SUPERRAM HOLDS BOTH BIG THINGS:
;
;   $02:0000  a clean copy of the background bitmap, 8000 bytes
;   $02:4000  the texture table, 3200 bytes
;
; The background copy is what makes erasing cheap: rather than redrawing
; the grid under the ball, the previous bounding box is copied back from
; bank $02.  Both are far too big to keep in bank 0 alongside a bitmap, and
; both are read every single frame, so this is SuperRAM on the hot path
; rather than SuperRAM as a filing cabinet.
;
; WHY VIC BANK 1.  The program loads at $2000, which is where a bitmap
; would naturally go in bank 0.  Moving the VIC to bank 1 puts the bitmap
; at $6000 and the attributes at $4400, out of the way.  That address is
; BASIC ROM in the C128's default configuration, so the MMU is switched to
; $3E - RAM everywhere with I/O still mapped - for the duration and put
; back at exit.
;
; COLOURS.  Multicolour bitmap gives four: %00 is the background register,
; %01 and %10 come from the two nibbles of the attribute byte and %11 from
; colour RAM.  Here that is grey, red, white and purple - enough for the
; ball and the grid, and the reason there is no drop shadow.  A shadow
; would need a fifth colour.
;
; FAST MODE.  $D07B is written on entry and $D07A on exit.  The loop is
; locked to the raster, so speed buys the time to redraw rather than a
; faster ball; at 1 MHz the same code would not finish a frame in a frame.
; ======================================================================

        .cpu "65816"
        .as
        .xs

        * = $2000

; ----------------------------------------------------------------------
; Hardware
; ----------------------------------------------------------------------
CHROUT          = $FFD2
RASTER          = $D012
D011            = $D011
D016            = $D016
D018            = $D018
D020            = $D020
D021            = $D021
DD00            = $DD00
DD02            = $DD02
CIA1_PRA        = $DC00
CIA1_PRB        = $DC01
CIA1_DDRA       = $DC02
MMU_CR          = $FF00
MMU_RAM_IO      = $3E           ; RAM bank 0 everywhere, I/O still mapped
MMU_NORMAL      = $00           ; bank 15: ROM and I/O
MODE80          = $D7

SCPU_FAST       = $D07B
SCPU_SLOW       = $D07A

; ----------------------------------------------------------------------
; Screen layout.  VIC bank 1 is $4000-$7FFF.
; ----------------------------------------------------------------------
BMBASE          = $6000         ; bitmap, 8000 bytes
SCRBASE         = $4400         ; colour attributes, 1000 bytes
VICBANK         = 1

C_GREY          = $0C
C_RED           = $02
C_WHITE         = $01
C_PURPLE        = $04

; attribute byte: high nibble is %01, low nibble is %10
ATTR            = (C_RED << 4) | C_WHITE

; ----------------------------------------------------------------------
; Ball geometry.  Multicolour pixels are twice as wide as they are tall,
; so a round ball needs twice as many rows as columns.
; ----------------------------------------------------------------------
RX              = 20            ; horizontal radius, multicolour pixels
RY              = 40            ; vertical radius, rows
BW              = RX*2          ; 40 wide
BH              = RY*2          ; 80 tall
TBLSIZE         = BW*BH         ; 3200

SR_BANK         = $02
SR_BG           = $0000         ; background copy
SR_TAB          = $4000         ; texture table

FLOOR           = 200-BH-4      ; lowest ball top row
XMAX            = 160-BW        ; rightmost ball left column

; ----------------------------------------------------------------------
; Direct page.  Long indirect addressing - LDA [ptr] - requires the pointer
; to live IN the direct page, and this needs three of them: the bitmap
; destination, the texture table and the background copy.  Zero page has
; only $FB-$FE free on a C128, which is four bytes for nine bytes of
; pointer, so the program takes a direct page of its own at $3F00.
;
; $3F00 is RAM in the $3E configuration this runs under, is clear of the
; program at $2000, and is below VIC bank 1 at $4000 so the video fetches
; never see it.  DP goes back to 0 before the KERNAL is called again.
; ----------------------------------------------------------------------
DPBASE          = $3F00

dst             = $00           ; long: bitmap pointer
tptr            = $03           ; long: into the texture table
bgptr           = $06           ; long: into the background copy
src             = $09           ; word: scratch

; ======================================================================
start:
        lda MODE80
        bpl b_ok
        ldx #0
b_warn: lda msg_need40,x
        beq b_quit
        jsr CHROUT
        inx
        bra b_warn
b_quit: rts

;	FINE MARKERS THROUGH THE STARTUP.  The border never changed on the
;	first instrumented run, which puts the fault in these few instructions
;	rather than anywhere later.  Each one now leaves its own colour, so the
;	border names the exact instruction that did not survive:
;	  1 entered   2 state saved   3 native mode   4 direct page set
;	  5 MMU switched   6 fast mode set
b_ok:
        lda #1
        sta D020
        sei
        jsr save_state

        lda #2
        sta D020

        clc
        xce                     ; native mode for the whole demo
        sep #$30
        .as
        .xs

        lda #3
        sta D020

        rep #$20
        .al
        lda #DPBASE
        tcd                     ; the long pointers live here
        sep #$20
        .as

        lda #4
        sta D020

        lda #MMU_RAM_IO         ; $4000+ must be RAM, not BASIC ROM
        sta MMU_CR

        lda #5
        sta D020

        sta SCPU_FAST

        lda #6
        sta D020

;	STAGE MARKERS.  Each stage leaves its number in the border, so if the
;	program dies the border says which stage it died in:
;	  1 video set up   2 background drawn   3 background copied to
;	SuperRAM   4 texture table built   5 running.  Cheap, and it turns
;	"it breaks" into "it breaks in the table builder".
        lda #7
        sta D020
        jsr setup_video

        lda #8
        sta D020
        jsr draw_background

        lda #9
        sta D020
        jsr save_background     ; bitmap -> SuperRAM

        lda #10
        sta D020
        jsr build_table         ; the one slow thing, done once

        lda #11
        sta D020

        lda #0
        sta angle
        lda #(160-BW)/2
        sta ballx
        sta oldx
        lda #10
        sta bally
        sta oldy
        lda #0
        sta vy
        lda #4
        sta vx
        lda #1
        sta vxdir

;	MOVE BEFORE ERASE.  move_ball copies the current position into
;	old before changing it, so erasing first wipes the position from TWO
;	frames ago and the ball leaves a trail behind it.
        lda #C_GREY
        sta D020

main_loop:
        jsr wait_raster
        jsr move_ball
        jsr erase_ball
        jsr draw_ball
        jsr check_stop
        lda quit
        beq main_loop

        lda #MMU_NORMAL
        sta MMU_CR
        sta SCPU_SLOW

        rep #$20
        .al
        lda #0
        tcd                     ; the KERNAL expects a zero direct page
        sep #$20
        .as

        sec
        xce
        .as
        .xs
        jsr restore_state
        cli
        rts

; ----------------------------------------------------------------------
save_state:
        lda D011
        sta sv_d011
        lda D016
        sta sv_d016
        lda D018
        sta sv_d018
        lda D020
        sta sv_d020
        lda D021
        sta sv_d021
        lda DD00
        sta sv_dd00
        lda DD02
        sta sv_dd02
        lda CIA1_DDRA
        sta sv_ddra
        rts

restore_state:
        lda sv_dd02
        sta DD02
        lda sv_dd00
        sta DD00
        lda sv_d011
        sta D011
        lda sv_d016
        sta D016
        lda sv_d018
        sta D018
        lda sv_d020
        sta D020
        lda sv_d021
        sta D021
        lda sv_ddra
        sta CIA1_DDRA
        lda #147
        jsr CHROUT
        rts

; ----------------------------------------------------------------------
; setup_video - multicolour bitmap in VIC bank 1.
; ----------------------------------------------------------------------
setup_video:
        lda DD02                ; the bank bits must be outputs to drive
        ora #$03
        sta DD02
        lda DD00
        and #$FC
        ora #(3-VICBANK)        ; the register is inverted
        sta DD00

        lda #$3B                ; bitmap mode on
        sta D011
        lda #$18                ; multicolour on
        sta D016
        lda #$18                ; screen $0400, bitmap $2000, within bank
        sta D018
        lda #C_GREY
        sta D021                ; the border is left alone: it carries the
                                ; stage marker while the demo starts up

        ; attributes: red over white for every cell
        rep #$20
        .al
        lda #SCRBASE
        sta src
        sep #$20
        .as
;	The page counter has to advance on the page wrap, not on every byte.
;	It was outside the wrap test, so this wrote four attribute bytes and
;	stopped - leaving 996 cells showing whatever was in RAM.
        ldx #0
        ldy #0
sv_attr:
        lda #ATTR
        sta (src),y
        iny
        bne sv_attr
        inc src+1
        inx
        cpx #4                  ; 4 pages covers 1000 bytes and a little
        bcc sv_attr

        ; colour RAM: purple for %11, the grid
        ldx #0
sv_col:
        lda #C_PURPLE
        sta $D800,x
        sta $D900,x
        sta $DA00,x
        sta $DB00,x
        inx
        bne sv_col
        rts

; ----------------------------------------------------------------------
; draw_background - clear the bitmap, then a perspective grid in purple.
;
; The grid is the back wall and the floor of the original: verticals and
; horizontals on the wall, and floor lines that converge toward a
; vanishing point.  It is drawn once and thereafter only ever copied back
; from SuperRAM.
; ----------------------------------------------------------------------
draw_background:
        rep #$30
        .al
        .xl
        lda #0
        ldx #0
db_clear:
        sta BMBASE,x
        inx
        inx
        cpx #8000
        bcc db_clear
        sep #$30
        .as
        .xs

        ; wall verticals every 12 multicolour pixels
        lda #4
        sta gx
db_vert:
        lda gx
        sta px
        lda #8
        sta py
db_v1:
        jsr plot11
        inc py
        lda py
        cmp #140
        bcc db_v1
        lda gx
        clc
        adc #12
        sta gx
        cmp #156
        bcc db_vert

        ; wall horizontals every 12 rows
        lda #8
        sta gy
db_horz:
        lda #4
        sta px
        lda gy
        sta py
db_h1:
        jsr plot11
        inc px
        lda px
        cmp #156
        bcc db_h1
        lda gy
        clc
        adc #12
        sta gy
        cmp #140
        bcc db_horz

        ; floor: horizontals, spacing widening toward the viewer
        lda #140
        sta gy
        lda #4
        sta gstep
db_floor:
        lda #4
        sta px
        lda gy
        sta py
db_f1:
        jsr plot11
        inc px
        lda px
        cmp #156
        bcc db_f1
        lda gy
        clc
        adc gstep
        sta gy
        inc gstep
        lda gy
        cmp #198
        bcc db_floor
        rts

; ----------------------------------------------------------------------
; plot11 - set the multicolour pixel at (px,py) to %11 (purple).
; ----------------------------------------------------------------------
plot11:
        jsr pixel_addr          ; dst := byte, X := pixel within byte
        lda pmask_set,x
        ora [dst]
        sta [dst]
        rts

; ----------------------------------------------------------------------
; pixel_addr - dst := bitmap byte holding multicolour pixel (px,py),
;              X   := which of the four pixels it is (0 leftmost).
;
;   byte = base + (py>>3)*320 + (px>>2)*8 + (py&7)
; ----------------------------------------------------------------------
pixel_addr:
        lda py
        and #7
        sta pa_tmp

        lda py
        lsr
        lsr
        lsr                     ; cell row
        rep #$20
        .al
        and #$00FF
        ; *320 = *256 + *64
        sta pa_w
        asl
        asl
        asl
        asl
        asl
        asl                     ; *64
        sta pa_w2
        lda pa_w
        xba                     ; *256
        and #$FF00
        clc
        adc pa_w2
        sta pa_w                ; cell row * 320
        sep #$20
        .as

        lda px
        lsr
        lsr                     ; cell column
        rep #$20
        .al
        and #$00FF
        asl
        asl
        asl                     ; *8
        clc
        adc pa_w
        adc #BMBASE
        sta dst
        sep #$20
        .as
        lda #0
        sta dst+2

        lda pa_tmp
        rep #$20
        .al
        and #$00FF
        clc
        adc dst
        sta dst
        sep #$20
        .as

        lda px
        and #3
        tax
        rts

; ----------------------------------------------------------------------
; save_background - the finished bitmap into SuperRAM.
;
; MVN moves it, source bank $00 and destination bank $02, and leaves the
; data bank register on the destination - so it is put back immediately.
; ----------------------------------------------------------------------
save_background:
        rep #$30
        .al
        .xl
        lda #8000-1
        ldx #BMBASE
        ldy #SR_BG
        mvn $00, SR_BANK
        sep #$30
        .as
        .xs
        lda #$00
        pha
        plb
        rts

; ----------------------------------------------------------------------
; build_table - the texture, computed once.
;
; For each pixel of the bounding box:
;
;   halfwidth(row) = isqrt(RX*RX - ((row-RY)*RX/RY)^2)
;
; Pixels beyond that are outside the sphere and get $FF.  Inside, the
; longitude band comes from the pixel's position across the row SCALED BY
; that row's halfwidth, which is what wraps the texture around the sphere
; instead of stretching it flat; the latitude band comes from the row.
;
; This is slow - a division per pixel - and runs once, so it does not
; matter.  Everything the animation does afterwards is a table read.
; ----------------------------------------------------------------------
build_table:
        rep #$20
        .al
        lda #SR_TAB
        sta tptr
        sep #$20
        .as
        lda #SR_BANK
        sta tptr+2

        lda #0
        sta row
bt_row:
        ; dy = (row - RY) scaled to the horizontal radius
        lda row
        sec
        sbc #RY
        bcs bt_pos
        eor #$FF
        inc a
bt_pos:
        sta dy                  ; |row - RY|, 0..RY

        ; t = dy*RX/RY = dy/2 for RX=20, RY=40
        lsr
        sta dyx                 ; scaled to horizontal units, 0..RX

        ; halfwidth = isqrt(RX*RX - dyx*dyx)
        lda dyx
        jsr sqr8                ; -> prod16
        rep #$20
        .al
        lda #RX*RX
        sec
        sbc prod16
        bcs bt_hw
        lda #0
bt_hw:
        sta radicand
        sep #$20
        .as
        jsr isqrt16             ; -> A
        sta halfw
        bne bt_cols
        lda #1                  ; never divide by zero at the poles
        sta halfw

bt_cols:
        ; latitude band from the row, four rows to a band
        lda row
        lsr
        lsr
        and #$0F
        sta vband

        lda #0
        sta col
bt_col:
        ; dx = col - RX
        lda col
        sec
        sbc #RX
        bcs bt_xpos
        eor #$FF
        inc a
        sta dx
        lda #1
        sta xneg
        bra bt_test
bt_xpos:
        sta dx
        lda #0
        sta xneg
bt_test:
        lda dx
        cmp halfw
        bcc bt_inside
        lda #$FF                ; outside the sphere
        sta [tptr]
        jmp bt_next             ; jmp: the inside path below is long

bt_inside:
        ; longitude = dx * 8 / halfwidth, 0..7, mirrored for the left half
        lda dx
        jsr mul8_by8            ; -> prod16 = dx*8
        lda halfw
        jsr div16_by8           ; prod16 / A -> A
        cmp #8
        bcc bt_uok
        lda #7
bt_uok:
        sta uband
        lda xneg
        beq bt_upos
        lda #15
        sec
        sbc uband               ; the far side of the sphere
        sta uband
bt_upos:
        lda vband
        asl
        asl
        asl
        asl
        ora uband
        sta [tptr]

bt_next:
        rep #$20
        .al
        inc tptr
        sep #$20
        .as
        inc col
        lda col
        cmp #BW
        bcc bt_col

        inc row
        lda row
        cmp #BH
        bcs bt_done             ; jmp back: the row body is far past a
        jmp bt_row              ; branch's reach
bt_done:
        rts

; ----------------------------------------------------------------------
; Small integer maths for the table build.
; ----------------------------------------------------------------------
sqr8:                           ; prod16 := A*A
        sta mul_a
        sta mul_b
        bra mul_common

mul8_by8:                       ; prod16 := A*8
        sta mul_a
        lda #8
        sta mul_b
mul_common:
        rep #$20
        .al
        lda #0
        sta prod16
        sep #$20
        .as
        ldx #8
mc_lp:
        lsr mul_b
        bcc mc_skip
        lda mul_a
        rep #$20
        .al
        and #$00FF
        clc
        adc prod16
        sta prod16
        sep #$20
        .as
mc_skip:
        asl mul_a
        dex
        bne mc_lp
        rts

div16_by8:                      ; A := prod16 / A
        sta div_b
        lda #0
        sta div_r
        rep #$20
        .al
        lda prod16
        sta div_n
        sep #$20
        .as
        lda #0
        sta div_q
        ldx #16
dv_lp:
        asl div_n
        rol div_n+1
        rol div_r
        lda div_r
        cmp div_b
        bcc dv_no
        sbc div_b
        sta div_r
        sec
        bra dv_bit
dv_no:
        clc
dv_bit:
        rol div_q
        dex
        bne dv_lp
        lda div_q
        rts

isqrt16:                        ; A := isqrt(radicand), radicand <= 400
        lda #0
        sta isq
is_lp:
        inc isq
        lda isq
        jsr sqr8
        rep #$20
        .al
        lda prod16
        cmp radicand
        sep #$20
        .as
        bcc is_lp
        beq is_done
        dec isq                 ; overshot: the previous value was right
is_done:
        lda isq
        rts

; ----------------------------------------------------------------------
; erase_ball - copy the previous bounding box back from SuperRAM.
;
; Cheaper and far simpler than redrawing the grid under the ball, and it
; cannot leave a seam.
; ----------------------------------------------------------------------
erase_ball:
        lda oldy
        sta py
        lda #0
        sta rowcnt
eb_row:
        lda oldx
        sta px
        jsr row_addr            ; dst := first byte, src := SuperRAM offset

        ldy #0
        ldx #BW/4
eb_byte:
        lda [bgptr],y
        sta [dst],y
        rep #$20
        .al
        lda dst
        clc
        adc #8
        sta dst
        lda bgptr
        clc
        adc #8
        sta bgptr
        sep #$20
        .as
        dex
        bne eb_byte

        inc py
        inc rowcnt
        lda rowcnt
        cmp #BH
        bcc eb_row
        rts

; ----------------------------------------------------------------------
; row_addr - dst := bitmap byte for (px,py); bgptr := the same offset in
;            the SuperRAM background copy.
; ----------------------------------------------------------------------
row_addr:
        jsr pixel_addr          ; dst := byte address, X := ignored here
        rep #$20
        .al
        lda dst
        sec
        sbc #BMBASE
        clc
        adc #SR_BG
        sta bgptr
        sep #$20
        .as
        lda #SR_BANK
        sta bgptr+2
        rts

; ----------------------------------------------------------------------
; draw_ball - one table read, one add, one XOR per pixel.
;
; Four pixels are packed into a byte before it is written, so the bitmap
; is touched once per four pixels rather than read-modify-written four
; times.  That is why the ball's left edge is kept on a multiple of four:
; every byte it writes is wholly its own.
; ----------------------------------------------------------------------
draw_ball:
        rep #$20
        .al
        lda #SR_TAB
        sta tptr
        sep #$20
        .as
        lda #SR_BANK
        sta tptr+2

        lda bally
        sta py
        lda #0
        sta rowcnt
dr_row:
        lda ballx
        sta px
        jsr row_addr

        ldx #BW/4
dr_byte:
        lda #0
        sta bytebuf

        ldy #4
dr_pix:
        lda [tptr]
        cmp #$FF
        beq dr_transparent

        pha
        and #$0F                ; longitude
        clc
        adc angle
        sta pixtmp
        pla
        lsr
        lsr
        lsr
        lsr                     ; latitude
        eor pixtmp
        and #1
        beq dr_white
        lda #$01                ; %01 = red
        bra dr_shift
dr_white:
        lda #$02                ; %10 = white
        bra dr_shift

dr_transparent:
        lda #$00                ; leave the background showing

dr_shift:
        sta pixtmp
        asl bytebuf
        asl bytebuf
        lda bytebuf
        ora pixtmp
        sta bytebuf

        rep #$20
        .al
        inc tptr
        sep #$20
        .as
        dey
        bne dr_pix

        ; A zero byte still has to be written: it is the background
        ; showing through, and the erase has already put the grid there.
        lda bytebuf
        sta [dst]

        rep #$20
        .al
        lda dst
        clc
        adc #8
        sta dst
        sep #$20
        .as
        dex
        bne dr_byte

        inc py
        inc rowcnt
        lda rowcnt
        cmp #BH
        bcc dr_row

        inc angle
        rts

; ----------------------------------------------------------------------
; move_ball - horizontal travel with edge bounces, vertical fall with a
; floor bounce that loses a little each time.
;
; X moves in steps of four multicolour pixels so that every byte written
; belongs entirely to the ball; see draw_ball.
; ----------------------------------------------------------------------
move_ball:
        lda ballx
        sta oldx
        lda bally
        sta oldy

        lda vxdir
        beq mb_left
        lda ballx
        clc
        adc vx
        cmp #XMAX
        bcc mb_xok
        lda #XMAX
        sta ballx
        lda #0
        sta vxdir
        bra mb_y
mb_left:
        lda ballx
        sec
        sbc vx
        bcs mb_xok2
        lda #0
        sta ballx
        lda #1
        sta vxdir
        bra mb_y
mb_xok2:
        sta ballx
        bra mb_y
mb_xok:
        sta ballx

mb_y:
        ; vy is signed; gravity is a constant add each frame
        lda vy
        clc
        adc #1
        sta vy

        clc
        lda bally
        adc vy
        bpl mb_yok
        lda #0                  ; hit the ceiling
        sta bally
        lda #0
        sec
        sbc vy
        sta vy
        rts
mb_yok:
        cmp #FLOOR
        bcc mb_ystore
        lda #FLOOR
        sta bally
        ; bounce: reverse and lose an eighth, so it settles rather than
        ; climbing back to the same height for ever
        lda vy
        lsr
        sta vytmp
        lsr
        lsr
        sta vy
        lda vytmp
        sec
        sbc vy
        sta vytmp
        lda #0
        sec
        sbc vytmp
        sta vy
        cmp #$FE                ; too slow to see: give it a fresh push
        bcc mb_done
        lda #$F4
        sta vy
mb_done:
        rts
mb_ystore:
        sta bally
        rts

; ----------------------------------------------------------------------
wait_raster:
wr_lo:
        lda RASTER
        cmp #250
        bne wr_lo
wr_hi:
        lda RASTER
        cmp #250
        beq wr_hi
        rts

check_stop:
        lda #$FF
        sta CIA1_DDRA
        lda #$7F
        sta CIA1_PRA
        lda CIA1_PRB
        and #$80
        bne cs_no
        lda #1
        sta quit
cs_no:
        rts

; ======================================================================
; Data
; ======================================================================
sv_d011:        .byte 0
sv_d016:        .byte 0
sv_d018:        .byte 0
sv_d020:        .byte 0
sv_d021:        .byte 0
sv_dd00:        .byte 0
sv_dd02:        .byte 0
sv_ddra:        .byte 0
quit:           .byte 0

ballx:          .byte 0
bally:          .byte 0
oldx:           .byte 0
oldy:           .byte 0
vx:             .byte 0
vy:             .byte 0
vytmp:          .byte 0
vxdir:          .byte 0
angle:          .byte 0

px:             .byte 0
py:             .byte 0
gx:             .byte 0
gy:             .byte 0
gstep:          .byte 0
row:            .byte 0
col:            .byte 0
rowcnt:         .byte 0
dx:             .byte 0
dy:             .byte 0
dyx:            .byte 0
xneg:           .byte 0
halfw:          .byte 0
uband:          .byte 0
vband:          .byte 0
isq:            .byte 0
bytebuf:        .byte 0
pixtmp:         .byte 0
pa_tmp:         .byte 0
pa_w:           .word 0
pa_w2:          .word 0
radicand:       .word 0
prod16:         .word 0
mul_a:          .byte 0
mul_b:          .byte 0
div_n:          .word 0
div_q:          .byte 0
div_r:          .byte 0
div_b:          .byte 0

; %11 masks for each of the four pixels in a byte, leftmost first
pmask_set:      .byte $C0, $30, $0C, $03

msg_need40:
        .text "BOING128 NEEDS 40 COLUMNS."
        .byte 13
        .text "PRESS THE 40/80 KEY AND RERUN."
        .byte 13, 0
