; ======================================================================
; mandel128.asm - 80-column Mandelbrot benchmark, C128 mode
; 64tass source.  Load address $2000, run with SYS 8192.
;
;   LOAD"MANDEL128",8,1
;   SYS 8192
;
; C128 MODE, 80 COLUMNS.  The picture is 80x24 characters written through
; the KERNAL editor, so it goes out over the VDC exactly as ordinary
; program output does - which is the point.  On this design the 80-column
; path is served by an 8502-assisted hand-off rather than direct VDC
; writes, so a full-screen redraw is a far better exercise of it than any
; register-level test.
;
; The program asks for a speed first:
;
;   1  - 1 MHz   ($D07A, SuperCPU slow)
;   2  - 20 MHz  ($D07B, SuperCPU fast)
;
; and reports elapsed time in jiffies and seconds when the picture is
; complete.  SPACE abandons a run in progress - at 1 MHz this takes
; minutes, and nobody should have to power-cycle to escape it.  Running it both ways gives a real, measured speed-up rather
; than a claimed one, and the two pictures must be IDENTICAL - if they
; are not, something in the fast path is dropping or reordering writes.
;
; The picture fills rows 0-23 exactly and the result line goes on row 24,
; so nothing ever scrolls: the screen can be photographed as it stands.
;
; ARITHMETIC
;
; Signed 8.8 fixed point throughout.  $0100 is 1.0, so the escape radius
; of 4.0 is $0400.  Precision is 1/256, which is finer than an 80x24 grid
; can show.  There is no hardware multiply, so mul16 is the classic
; shift-and-add, and smul wraps it with sign handling and the >>8 that
; turns an 8.8 product back into 8.8.
; ======================================================================

        .cpu "65816"
        .as
        .xs

        * = $2000

; SuperCPU speed control.
SCPU_SLOW       = $D07A
SCPU_FAST       = $D07B

; C128 mode flag: $D7 is $80 in 80-column mode, $00 in 40.
MODE80          = $D7

MAXITER         = 16

; Grid.  x from -2.0 to +0.5 in 80 steps, y from -1.2 to +1.2 in 24.
X_MIN           = $FE00         ; -2.0
X_STEP          = $0008         ;  0.03125
Y_MIN           = $FECD         ; -1.2
Y_STEP          = $001A         ;  0.1015625

start:
        lda #0
        sta abort_flag

        jsr check_mode
        jsr ask_speed

        ; Clear, then home.  From here on exactly 1920 characters are
        ; printed, which fills rows 0-23 and leaves the cursor at the
        ; start of row 24 without ever scrolling.
        lda #147
        jsr CHROUT

        jsr read_jiffy
        lda jiffy_lo
        sta start_lo
        lda jiffy_hi
        sta start_hi

        jsr render

        jsr read_jiffy
        sec
        lda jiffy_lo
        sbc start_lo
        sta elapsed_lo
        lda jiffy_hi
        sbc start_hi
        sta elapsed_hi

        jsr report

        ; Back to 1 MHz so the machine is left as it was found.
        sta SCPU_SLOW

        jsr wait_key
        rts

; ----------------------------------------------------------------------
; check_mode - warn if this is not 80 columns.
;
; The picture is laid out for an 80-column line, so in 40 columns it
; wraps and scrolls and the timing is not comparable.  This does not
; refuse to run - a 40-column run is still a valid CPU benchmark - it
; just says so.
; ----------------------------------------------------------------------
check_mode:
        lda MODE80
        bmi cm_ok
        lda #<msg_not80
        ldy #>msg_not80
        jsr puts
        lda #13
        jsr CHROUT
cm_ok:
        rts

; ----------------------------------------------------------------------
; ask_speed - 1 or 2, then set the SuperCPU speed register.
;
; Writing $D07A selects 1 MHz and $D07B selects full speed; the value
; written is irrelevant, the address is the command.  On a machine with
; no SuperCPU these are ordinary unused I/O addresses and the write does
; nothing, so the program still runs - it just runs at whatever speed the
; host already was.
; ----------------------------------------------------------------------
ask_speed:
        lda #<msg_speed
        ldy #>msg_speed
        jsr puts
as_wait:
        jsr GETIN
        cmp #'1'
        beq as_slow
        cmp #'2'
        beq as_fast
        bra as_wait
as_slow:
        sta SCPU_SLOW
        lda #<msg_1mhz
        ldy #>msg_1mhz
        bra as_show
as_fast:
        sta SCPU_FAST
        lda #<msg_20mhz
        ldy #>msg_20mhz
as_show:
        jsr puts
        lda #13
        jsr CHROUT
        rts

; ----------------------------------------------------------------------
; render - the picture.  24 rows of 80 columns, no newlines: in 80-column
; mode the editor wraps at the right margin, so 1920 characters land
; exactly on rows 0-23.
; ----------------------------------------------------------------------
render:
        lda #<Y_MIN
        sta ci
        lda #>Y_MIN
        sta ci+1

        ldx #0
        stx row
row_loop:
        lda #<X_MIN
        sta cr
        lda #>X_MIN
        sta cr+1

        ldx #0
        stx col
col_loop:
        jsr iterate             ; leaves the count in A
        tax
        lda chars,x
        jsr CHROUT

        ; ABORT CHECK, every 8 columns.
        ;
        ; At 1 MHz this picture takes minutes: three software 16x16
        ; multiplies per iteration, up to 16 iterations, 1920 times.
        ; Nobody should have to sit through it to find that out, and
        ; power-cycling to escape loses whatever else is set up.
        ;
        ; Every 8 columns rather than every pixel: GETIN is a KERNAL call
        ; and polling it 1920 times would itself skew the benchmark,
        ; while ten checks a row still responds in a fraction of a second.
        lda col
        and #7
        bne no_poll
        jsr poll_abort
        lda abort_flag
        bne render_abort
no_poll:

        clc                     ; cr += X_STEP
        lda cr
        adc #<X_STEP
        sta cr
        lda cr+1
        adc #>X_STEP
        sta cr+1

        inc col
        lda col
        cmp #80
        bne col_loop

        clc                     ; ci += Y_STEP
        lda ci
        adc #<Y_STEP
        sta ci
        lda ci+1
        adc #>Y_STEP
        sta ci+1

        inc row
        lda row
        cmp #24
        bne row_loop
render_abort:
        rts

; ----------------------------------------------------------------------
; poll_abort - set abort_flag if SPACE is waiting.
;
; Any other key is swallowed, which is deliberate: a stray keypress should
; not abort a run that has been going for two minutes.
; ----------------------------------------------------------------------
poll_abort:
        jsr GETIN
        cmp #32                 ; SPACE
        bne pa_done
        lda #1
        sta abort_flag
pa_done:
        rts

; ----------------------------------------------------------------------
; iterate - one pixel.  Returns the escape count 0..MAXITER in A.
;
;   zr = zi = 0
;   repeat:
;       zr2 = zr*zr;  zi2 = zi*zi
;       if zr2 + zi2 > 4.0: escape
;       zi = 2*zr*zi + ci
;       zr = zr2 - zi2 + cr
; ----------------------------------------------------------------------
iterate:
        lda #0
        sta zr
        sta zr+1
        sta zi
        sta zi+1
        sta iter

it_loop:
        ; zr2 = zr*zr
        lda zr
        sta num1
        lda zr+1
        sta num1+1
        lda zr
        sta num2
        lda zr+1
        sta num2+1
        jsr smul
        lda res
        sta zr2
        lda res+1
        sta zr2+1

        ; zi2 = zi*zi
        lda zi
        sta num1
        lda zi+1
        sta num1+1
        lda zi
        sta num2
        lda zi+1
        sta num2+1
        jsr smul
        lda res
        sta zi2
        lda res+1
        sta zi2+1

        ; sum = zr2 + zi2, escape if > 4.0 ($0400) or negative (overflow)
        clc
        lda zr2
        adc zi2
        sta sum
        lda zr2+1
        adc zi2+1
        sta sum+1
        bmi it_done             ; wrapped into negative: definitely escaped

        lda sum+1
        cmp #$04
        bcs it_done

        ; zi = 2*zr*zi + ci
        lda zr
        sta num1
        lda zr+1
        sta num1+1
        lda zi
        sta num2
        lda zi+1
        sta num2+1
        jsr smul
        asl res                 ; *2
        rol res+1
        clc
        lda res
        adc ci
        sta zi
        lda res+1
        adc ci+1
        sta zi+1

        ; zr = zr2 - zi2 + cr
        sec
        lda zr2
        sbc zi2
        sta zr
        lda zr2+1
        sbc zi2+1
        sta zr+1
        clc
        lda zr
        adc cr
        sta zr
        lda zr+1
        adc cr+1
        sta zr+1

        inc iter
        lda iter
        cmp #MAXITER
        beq it_done             ; jmp, not bne: the loop body is well over
        jmp it_loop             ; the 128-byte reach of a branch
it_done:
        lda iter
        rts

; ----------------------------------------------------------------------
; smul - signed 8.8 multiply: res = (num1 * num2) >> 8
;
; Signs are taken off first and reapplied at the end, so the core is a
; plain unsigned 16x16.  The >>8 is free: the product's middle two bytes
; ARE the 8.8 result.
; ----------------------------------------------------------------------
smul:
        lda num1+1
        eor num2+1
        and #$80
        sta msign

        lda num1+1
        bpl sm_n2
        sec                     ; num1 = -num1
        lda #0
        sbc num1
        sta num1
        lda #0
        sbc num1+1
        sta num1+1
sm_n2:
        lda num2+1
        bpl sm_mul
        sec                     ; num2 = -num2
        lda #0
        sbc num2
        sta num2
        lda #0
        sbc num2+1
        sta num2+1

sm_mul:
        jsr mul16

        ; 32-bit product is prod+3:prod+2:num1+1:num1.
        ; >>8 keeps the middle 16 bits.
        lda num1+1
        sta res
        lda prod+2
        sta res+1

        lda msign
        beq sm_done
        sec                     ; res = -res
        lda #0
        sbc res
        sta res
        lda #0
        sbc res+1
        sta res+1
sm_done:
        rts

; ----------------------------------------------------------------------
; mul16 - unsigned 16x16 -> 32, shift and add.
;
; The multiplier in num1 is shifted out to the right while the result
; shifts in behind it, so on exit the low half of the product occupies
; num1 and the high half prod+2/prod+3.
; ----------------------------------------------------------------------
mul16:
        lda #0
        sta prod+2
        sta prod+3
        ldx #16
mul_loop:
        lsr num1+1
        ror num1
        bcc mul_skip
        clc
        lda prod+2
        adc num2
        sta prod+2
        lda prod+3
        adc num2+1
        sta prod+3
mul_skip:
        ror prod+3
        ror prod+2
        ror num1+1
        ror num1
        dex
        bne mul_loop
        rts

; ----------------------------------------------------------------------
; report - the result line, on row 24.  No newline is printed after it,
; so the screen holds exactly as drawn.
; ----------------------------------------------------------------------
report:
        lda abort_flag
        beq rp_time
        lda #13                 ; the cursor is mid-row; start a fresh line
        jsr CHROUT
        lda #<msg_aborted
        ldy #>msg_aborted
        jsr puts
        ; Fall through and still print the time.  It is not a benchmark
        ; result and is labelled as such, but knowing how long the part
        ; that did run took is often the reason someone aborted.
rp_time:
        lda #<msg_time
        ldy #>msg_time
        jsr puts

        lda elapsed_lo
        sta dec_val
        lda elapsed_hi
        sta dec_val+1
        jsr print_dec

        lda #<msg_jiffies
        ldy #>msg_jiffies
        jsr puts

        ; Seconds = jiffies / 60, to one decimal place: (j*10)/60 = j/6.
        lda elapsed_lo
        sta dec_val
        lda elapsed_hi
        sta dec_val+1
        lda #6
        jsr div_by
        lda quot
        sta dec_val
        lda quot+1
        sta dec_val+1
        jsr print_dec_tenths

        lda #<msg_secs
        ldy #>msg_secs
        jsr puts
        rts

; ----------------------------------------------------------------------
; puts, wait_key, print_dec, print_dec_tenths, div_by and read_jiffy all
; come from common.inc.  Its line counter simply goes unused here: this
; program draws a fixed-size picture rather than paged text, so nothing
; calls newline or prl.
; ----------------------------------------------------------------------

        .include "common.inc"

; ----------------------------------------------------------------------
; Data
; ----------------------------------------------------------------------
cr:             .word 0
ci:             .word 0
zr:             .word 0
zi:             .word 0
zr2:            .word 0
zi2:            .word 0
sum:            .word 0
num1:           .word 0
num2:           .word 0
prod:           .fill 4, 0
res:            .word 0
msign:          .byte 0
iter:           .byte 0
row:            .byte 0
col:            .byte 0
start_lo:       .byte 0
start_hi:       .byte 0
elapsed_lo:     .byte 0
elapsed_hi:     .byte 0
abort_flag:     .byte 0

; Escape-count to character.  Index 0..MAXITER, so MAXITER+1 entries;
; the last is the set interior.
chars:
        .text " ..::--==++**##%%@"

msg_speed:
        .text "SPEED?  1 = 1 MHZ   2 = 20 MHZ  (SPACE ABORTS) : "
        .byte 0
msg_1mhz:
        .text "1 MHZ"
        .byte 0
msg_20mhz:
        .text "20 MHZ"
        .byte 0
msg_not80:
        .text "NOTE: NOT IN 80 COLUMNS - PICTURE WILL WRAP"
        .byte 0
msg_aborted:
        .text "ABORTED - "
        .byte 0
msg_time:
        .text "TIME: "
        .byte 0
msg_jiffies:
        .text " JIFFIES = "
        .byte 0
msg_secs:
        .text " SEC"
        .byte 0
