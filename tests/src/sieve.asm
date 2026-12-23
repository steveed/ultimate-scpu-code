; ======================================================================
; sieve.asm - Sieve of Eratosthenes speed benchmark
; 64tass source.  Load address $2000, run with SYS 8192.
;
;   LOAD"SIEVE",8,1
;   SYS 8192
;
; RUNS IN BOTH MODES.  Pure computation plus CHROUT, no processor-port
; banking, no VIC or VDC work.  The flag array sits at $4000-$5FFD, which
; is free RAM in bank 0 on a C64 and on a C128 with no BASIC program
; loaded.
;
; WHY THIS ONE
;
; This is the BYTE magazine sieve - 8190 flags, ten passes, 1899 primes -
; which has been the standard 8-bit speed benchmark since 1983.  Choosing
; it means the numbers can be compared against decades of published
; results for stock machines and for real SuperCPUs, rather than only
; against our own earlier runs.
;
; It is also a good accelerator test for a reason that has nothing to do
; with arithmetic: the inner loop is almost entirely memory access over a
; range far larger than any cache, so it measures sustained memory
; throughput rather than register-to-register speed.
;
; The program asks for a speed first:
;
;   1  - 1 MHz   ($D07A, SuperCPU slow)
;   2  - 20 MHz  ($D07B, SuperCPU fast)
;
; SPACE abandons a run between passes.
;
; THE PRIME COUNT IS THE CONTROL.  It must be 1899 at either speed.  A
; correct count with a fast time is a real speed-up; a wrong count means
; memory is being dropped or reordered somewhere, and the time is
; meaningless.  Report both or neither.
; ======================================================================

        .cpu "65816"
        .as
        .xs

        * = $2000

SCPU_SLOW       = $D07A
SCPU_FAST       = $D07B

SIZE            = 8190          ; flags[0..SIZE], the classic size
PASSES          = 10            ; the classic iteration count
FLAGS           = $4000

; Zero page scratch.  $FB/$FC are taken by common.inc's string pointer,
; so the sieve uses $FD/$FE plus a couple of spare locations that neither
; BASIC nor the KERNAL rely on across a SYS.
fptr            = $FD           ; pointer into the flag array

start:
        lda #0
        sta abort_flag

        lda #147
        jsr CHROUT
        lda #0
        sta line_count

        lda #<msg_title
        ldy #>msg_title
        jsr prl
        lda #<msg_what
        ldy #>msg_what
        jsr prl
        jsr newline

        jsr ask_speed

        jsr read_jiffy
        lda jiffy_lo
        sta start_lo
        lda jiffy_hi
        sta start_hi

        jsr run_passes

        jsr read_jiffy
        sec
        lda jiffy_lo
        sbc start_lo
        sta elapsed_lo
        lda jiffy_hi
        sbc start_hi
        sta elapsed_hi

        sta SCPU_SLOW           ; leave the machine at 1 MHz

        jsr report
        jsr wait_key
        rts

; ----------------------------------------------------------------------
; ask_speed - 1 or 2.  The ADDRESS is the command; the value written is
; irrelevant.  On a machine with no SuperCPU these are unused I/O
; locations, so the write does nothing and the benchmark still runs - it
; simply measures whatever speed the host already was.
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
        jsr prl
        jsr newline
        lda #<msg_running
        ldy #>msg_running
        jsr prl
        rts

; ----------------------------------------------------------------------
; run_passes - ten sieves.  Only the last pass's count is kept; they are
; all identical, and the repetition exists to make the run long enough to
; time.
; ----------------------------------------------------------------------
run_passes:
        lda #PASSES
        sta pass
rp_loop:
        jsr one_sieve

        jsr poll_abort
        lda abort_flag
        bne rp_done

        lda #'.'                ; progress, one dot per pass
        jsr CHROUT

        dec pass
        bne rp_loop
rp_done:
        jsr newline
        rts

; ----------------------------------------------------------------------
; one_sieve - the benchmark proper.
;
;   for i in 0..SIZE:        flags[i] = 1
;   count = 0
;   for i in 0..SIZE:
;       if flags[i]:
;           prime = i+i+3
;           for k = i+prime; k <= SIZE; k += prime:  flags[k] = 0
;           count++
; ----------------------------------------------------------------------
one_sieve:
        ; ---- fill the array with 1 ----
        lda #<FLAGS
        sta fptr
        lda #>FLAGS
        sta fptr+1
        lda #<(SIZE+1)
        sta fill_cnt
        lda #>(SIZE+1)
        sta fill_cnt+1
        ldy #0
os_fill:
        lda #1
        sta (fptr),y
        inc fptr
        bne os_f1
        inc fptr+1
os_f1:
        lda fill_cnt
        bne os_f2
        dec fill_cnt+1
os_f2:
        dec fill_cnt
        lda fill_cnt
        ora fill_cnt+1
        bne os_fill

        ; ---- sieve ----
        lda #0
        sta count
        sta count+1
        sta idx
        sta idx+1

os_outer:
        ; flags[idx] ?
        clc
        lda #<FLAGS
        adc idx
        sta fptr
        lda #>FLAGS
        adc idx+1
        sta fptr+1
        ldy #0
        lda (fptr),y
        beq os_next

        ; prime = idx + idx + 3
        clc
        lda idx
        adc idx
        sta prime
        lda idx+1
        adc idx+1
        sta prime+1
        clc
        lda prime
        adc #3
        sta prime
        lda prime+1
        adc #0
        sta prime+1

        ; k = idx + prime
        clc
        lda idx
        adc prime
        sta k
        lda idx+1
        adc prime+1
        sta k+1

os_inner:
        ; while k <= SIZE
        lda k+1
        cmp #>SIZE
        bcc os_clear
        bne os_counted
        lda k
        cmp #<(SIZE+1)
        bcs os_counted
os_clear:
        clc
        lda #<FLAGS
        adc k
        sta fptr
        lda #>FLAGS
        adc k+1
        sta fptr+1
        lda #0
        ldy #0
        sta (fptr),y

        clc                     ; k += prime
        lda k
        adc prime
        sta k
        lda k+1
        adc prime+1
        sta k+1
        bra os_inner

os_counted:
        inc count
        bne os_next
        inc count+1

os_next:
        inc idx
        bne os_o1
        inc idx+1
os_o1:
        ; The outer loop body is well past the 128-byte reach of a
        ; branch, so the continue path is a jump and the branches only
        ; decide which way to fall.
        lda idx+1
        cmp #>SIZE
        bcc os_again
        bne os_end
        lda idx
        cmp #<(SIZE+1)
        bcs os_end
os_again:
        jmp os_outer
os_end:
        rts

; ----------------------------------------------------------------------
; poll_abort - SPACE between passes.  Checked between passes rather than
; inside the loop so the measured work is untouched by the polling.
; ----------------------------------------------------------------------
poll_abort:
        jsr GETIN
        cmp #32
        bne pa_done
        lda #1
        sta abort_flag
pa_done:
        rts

; ----------------------------------------------------------------------
; report - primes, then time.  The count comes FIRST because it decides
; whether the time means anything.
; ----------------------------------------------------------------------
report:
        lda abort_flag
        beq rp_full
        lda #<msg_aborted
        ldy #>msg_aborted
        jsr prl
rp_full:
        lda #<msg_primes
        ldy #>msg_primes
        jsr puts
        lda count
        sta dec_val
        lda count+1
        sta dec_val+1
        jsr print_dec
        jsr newline

        ; 1899 = $076B
        lda count
        cmp #$6B
        bne rp_wrong
        lda count+1
        cmp #$07
        bne rp_wrong
        lda #<msg_countok
        ldy #>msg_countok
        jsr prl
        bra rp_time
rp_wrong:
        lda #<msg_countbad
        ldy #>msg_countbad
        jsr prl
        lda #<msg_countbad2
        ldy #>msg_countbad2
        jsr prl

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

        ; seconds to one decimal: jiffies/6 gives tenths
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
        jsr newline
        rts

; ----------------------------------------------------------------------

        .include "common.inc"

; ----------------------------------------------------------------------
; Data
; ----------------------------------------------------------------------
pass:           .byte 0
idx:            .word 0
prime:          .word 0
k:              .word 0
count:          .word 0
fill_cnt:       .word 0
start_lo:       .byte 0
start_hi:       .byte 0
elapsed_lo:     .byte 0
elapsed_hi:     .byte 0
abort_flag:     .byte 0

msg_title:
        .text "SCPU128 - SIEVE OF ERATOSTHENES"
        .byte 0
msg_what:
        .text "8190 FLAGS, 10 PASSES, BYTE BENCHMARK"
        .byte 0
msg_speed:
        .text "SPEED?  1=1MHZ  2=20MHZ : "
        .byte 0
msg_1mhz:
        .text "1 MHZ"
        .byte 0
msg_20mhz:
        .text "20 MHZ"
        .byte 0
msg_running:
        .text "RUNNING (SPACE ABORTS)"
        .byte 0
msg_aborted:
        .text "** ABORTED - TIME IS NOT A RESULT"
        .byte 0
msg_primes:
        .text "PRIMES: "
        .byte 0
msg_countok:
        .text "  COUNT CORRECT (1899)"
        .byte 0
msg_countbad:
        .text "  ** WRONG - EXPECTED 1899"
        .byte 0
msg_countbad2:
        .text "  MEMORY IS BEING LOST; TIME MEANS NOTHING"
        .byte 0
msg_time:
        .text "TIME:   "
        .byte 0
msg_jiffies:
        .text " JIFFIES = "
        .byte 0
msg_secs:
        .text " SEC"
        .byte 0
