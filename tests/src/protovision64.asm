; ======================================================================
; protovision64.asm - Metal Dust's Protovision / G*P intro, extracted
; 64tass source.  Loads at $080A.  C64 mode.
;
;   LOAD"PROTOVISION64",8,1
;   SYS 24576
;
; Not RUN: there is deliberately no BASIC line (see the note before the
; code), so the ",1" and the SYS are required.
;
; WHY THIS EXISTS
;
; With turbo on, Metal Dust reaches this intro and shows a black screen
; with music.  Live captures show the intro's code running normally - main
; loop, both raster IRQs, the SID player - so whatever is wrong is in what
; the VIC gets to see, not in what the CPU executes.  This file is that
; intro on its own: the same bytes, without the loader, the cracktro, the
; decruncher or the disk, so it can be run, modified and re-run in seconds.
;
; RESULT SO FAR (FPGA, turbo on): modes 1, 2 and 3 all give the game's
; exact failure - black screen, music playing - so the fault does not need
; the 20 MHz decrunch burst; it is in what the intro itself does at 1 MHz.
; Mode 3 shows a few stray white pixels, which means the display is live
; and fetching from RAM.  Modes 4 and 5 exist to say which memory is wrong.
;
; PROVENANCE
;
; Everything below $0F00 is the intro's code, disassembled from a RAM image
; captured on the FPGA while the game sat in its raster-sync loop at $0832
; (so the logo roll had not yet run: the data blocks are the pristine
; decrunch output).  The disassembly was produced by recursive descent from
; the entry point and both IRQ handlers, then REASSEMBLED AND DIFFED against
; the image: $080A-$0EFF, 1782 bytes, zero mismatches.  Regenerate or
; re-verify with tests/tools/extract_protovision.py.
;
;   image  temp/reference/2026-09-10-metaldust-intro/ram0-frozen-intro.bin
;   sha256 faafcd611e5279aa...
;
; The SID player and music, the VIC template page, the charsets and sprite
; data, and the ten text pages are pulled straight from that image with
; .binary; there is nothing to gain from transcribing them.  The image is
; under temp/ and is not part of the repository, so this program only
; builds when it is present, and the built .prg - which contains the
; game's data - is ignored by git.
;
; MEMORY MAP
;
;   $080A-$0EFF  intro code, byte-exact          (this file, below)
;   $1000-$1FFF  SID player + music              (.binary)
;   $2000-$27FF  zero, as in the image            (the player's $1F40,Y
;                and $1F56,Y freq tables index up into $2055)
;   $2800-$28FF  variables + VIC register template, sprite pointers
;   $3000-$3FFF  logo charsets (double-buffered $3000/$3800), sprites $3C00+
;   $4000-$5FFF  ten pages of text
;   $6000-$62FF  launcher and probes             (new, this file)
;
; WHAT THE INTRO DOES (labels are L + address)
;
;   L080A  STA $D07A: 1 MHz.  Mask CIA1, $01=$35 (I/O in, ROMs out), I clear
;   L081E  PAL/NTSC detect -> $2800 ($00 PAL, $FF NTSC)
;   L0832  cycle-exact raster-phase search: wait for line $FE, delay, verify
;   L084A  CIA1 Timer A = one raster line, screen clear, SID init ($1000),
;          $D018=$1C, page text drawn, raster IRQ at line $10 via the RAM
;          vector $FFFE = L0A79, logo roll (L09E0), then the main loop:
;   L08E8  wait for the frame counter, poll keys, page up/down (L0971/L0991)
;   L0A79  IRQ, line $10: VIC regs from the template at $2803, sprite
;          pointers from $2814, $D018 from $2802, CIA-timer de-jitter
;   L0AF0  IRQ, line $FA: $D011=$17, two sprites, SID play ($1003),
;          keyboard scan (L0B8C), frame counter
;
; THE LAUNCHER
;
; Recreates the state the game's decruncher leaves at its exit ($01=$37,
; $D030 back to 1 MHz, $2D/$2E and $FA/$FB, the RAM vectors, I clear) and
; jumps to $080A - the game never enters through its own SYS line.
; Before that it offers five ways in, chosen with a key:
;
;   1  as loaded.  The data arrived via the KERNAL at serial-bus pace, so
;      its host-RAM mirrors trickled out one byte at a time.
;   2  rewrite $1000-$5FFF in place first, at whatever speed the switch
;      gives (20 MHz with turbo on).  The bytes do not change, but every
;      one is re-mirrored as a burst - which is how the decruncher wrote
;      them in the first place.
;   3  as 2, with the host at 2 MHz around the rewrite (INC/DEC $D030),
;      which is the exact envelope the game's decruncher runs in on a C128.
;   4  as 1, but three seconds in a CIA2 NMI takes the VIC away from the
;      intro: display on, blue background, ROM charset.  If the intro's
;      page text is now readable, screen RAM reached the host and the
;      fault is the charset at $3000.  If the screen is blank blue, the
;      screen writes themselves never arrived.
;   5  as 4, but keeping the intro's charset at $3000 and laying out all
;      256 screen codes in white across the top rows.  Glyphs mean the
;      charset reached the host; black cells on blue mean it did not.
; MODES 4 AND 5 RESULT (FPGA, turbo on): 4 shows the intro's screen full of
; content, 5 shows a clean $3000 charset - so screen RAM, the charset and
; colour RAM ALL reached the host correctly.  The black screen is therefore
; NOT a memory-delivery fault.  The template at $2800 confirms every VIC
; register the intro programs is sane ($D018=$1C -> charset $3000 / screen
; $0400, DEN on, bank 0), so the fault is the LIVE delivery of the intro's
; rapid, IRQ-driven VIC register writes to the chip - not the values, not
; the memory.  Read the live $D011/$D018/$DD00 over JTAG at the black screen.
;
; The probe leaves the intro's memory untouched apart from the top rows in
; mode 5, so a capture can still be taken from it.
; ======================================================================

        .cpu "6502"

PORT01          = $01
VARTAB          = $2D
VARTAB1         = $2E
PTRLO           = $FA
PTRHI           = $FB
D011            = $D011
D012            = $D012
D015            = $D015
D016            = $D016
D017            = $D017
D018            = $D018
D019            = $D019
D01A            = $D01A
D01B            = $D01B
D01C            = $D01C
D01D            = $D01D
D020            = $D020
D021            = $D021
D030            = $D030
SCPU_NORMAL     = $D07A
SCPU_TURBO      = $D07B
CIA1_PA         = $DC00
CIA1_TALO       = $DC04
CIA1_TAHI       = $DC05
CIA1_ICR        = $DC0D
CIA1_CRA        = $DC0E
CIA2_PA         = $DD00
CIA2_TALO       = $DD04
CIA2_TAHI       = $DD05
CIA2_TBLO       = $DD06
CIA2_TBHI       = $DD07
CIA2_ICR        = $DD0D
CIA2_CRA        = $DD0E
CIA2_CRB        = $DD0F
CHROUT          = $FFD2
GETIN           = $FFE4

PROBE_TB        = 46            ; Timer A underflows of 65536 cycles: ~3 s

IMAGE           = "../../temp/reference/2026-09-10-metaldust-intro/ram0-frozen-intro.bin"

; ----------------------------------------------------------------------
; No BASIC stub, on purpose.  The file loads at $080A, leaving $0801 as
; the empty program BASIC found there.  Any LOAD from direct mode runs
; LINKPRG afterwards, which walks the program from $0801 rewriting line
; links; with the intro's code at $080A there is no room for a terminated
; line, and LINKPRG walks straight into the code: its first link pointer
; lands on $0814-$0815, the tail of STA $DC00 and the LDA #$35 opcode, and
; it goes on to make 84 such writes.  The game never meets this because its
; viewer is decrunched into RAM, not LOADed.  Run with SYS 24576.
; ----------------------------------------------------------------------

; ----------------------------------------------------------------------
; The intro.  Byte-exact to the image; see the header.
; ----------------------------------------------------------------------
        * = $080A
L080A:   sta   SCPU_NORMAL
         lda   #$7F
         sta   CIA1_ICR
         sta   CIA1_PA
         lda   #$35
         sta   PORT01
         ldx   #$00
         stx   D015
L081E:   lda   D012
L0821:   cmp   D012
         beq   L0821
         bmi   L081E
         cmp   #$37
         beq   L082D
         dex   
L082D:   stx   $2800
         lda   #$FE
L0832:   cmp   D012
         bne   L0832
         ldy   #$09
L0839:   dey   
         bne   L0839
         lda   $2800
         bne   L0841
L0841:   bne   L0843
L0843:   lda   #$FE
         cmp   D012
         bne   L0832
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
         sty   CIA1_TAHI
         lda   $2800
         and   #$02
         clc   
         adc   #$3E
         sta   CIA1_TALO
         lda   #$11
         sta   CIA1_CRA
L0867:   bit   D011
         bpl   L0867
         lda   #$1B
         sta   D011
         ldx   #$00
         stx   D017
         stx   D01B
         stx   D01C
         stx   D01D
         lda   #$00
         sta   D020
         lda   #$00
         sta   D021
L0889:   lda   #$20
         sta   $0400,x
         sta   $0500,x
         sta   $0600,x
         sta   $0700,x
         lda   #$0F
         sta   $D800,x
         sta   $D900,x
         sta   $DA00,x
         sta   $DB00,x
         inx   
         bne   L0889
         lda   #$00
         jsr   $1000
         lda   #$1C
         sta   D018
         lda   $4000
         jsr   L0A6A
         pha   
         lda   #$41
         ldx   #$3E
         jsr   L0CC4
         pla   
         tay   
         lda   #$42
         ldx   #$3E
         jsr   L0CC4
         lda   #$00
         jsr   L09AB
         lda   #$10
         sta   D012
         lda   #$79
         ldx   #$0A
         sta   $FFFE
         stx   $FFFF
         inc   D019
         lda   #$01
         sta   D01A
         jsr   L09E0
L08E8:   jsr   L0B7A
         lda   #$37
         jsr   L0BA0
         beq   L0928
         lda   #$0C
         jsr   L0BA0
         beq   L0928
         ldx   #$04
L08FB:   stx   $3F14
         lda   $3F00,x
         jsr   L0BA0
         beq   L0971
         ldx   $3F14
         dex   
         bpl   L08FB
         ldx   #$02
L090E:   stx   $3F14
         lda   $3F05,x
         jsr   L0BA0
         beq   L0991
         ldx   $3F14
         dex   
         bpl   L090E
         lda   #$0B
         jsr   L0BA0
         beq   L096E
         bne   L08E8
L0928:   ldx   #$01
L092A:   stx   $3F14
         lda   $3F08,x
         jsr   L0BA0
         beq   L0991
         ldx   $3F14
         dex   
         bpl   L092A
         lda   #$3C
         jsr   L0BA0
         beq   L096E
         lda   #$3B
         jsr   L0BA0
         beq   L096E
         lda   #$0B
         jsr   L0BA0
         beq   L096E
         bne   L08E8
         jsr   L0A28
         lda   $2801
         clc   
         adc   #$01
         cmp   $4000
         bne   L0962
         lda   #$00
L0962:   sta   $2801
         jsr   L09AB
         jsr   L09E0
         jmp   L08E8
L096E:   jmp   L08E8
L0971:   lda   $2801
         clc   
         adc   #$01
         cmp   $4000
         bne   L097F
         jmp   L08E8
L097F:   sta   $2801
         .byte $20
L0983:   .byte $28
         .byte $0A
         lda   $2801
         jsr   L09AB
         jsr   L09E0
         jmp   L08E8
L0991:   lda   $2801
         bne   L0999
         jmp   L08E8
L0999:   dec   $2801
         jsr   L0A49
         lda   $2801
         jsr   L09AB
         jsr   L0A04
         jmp   L08E8
L09AB:   pha   
         asl   a
         tax   
         lda   $4001,x
         sta   $47
         lda   $4002,x
         sta   $48
         lda   #$00
         ldx   #$04
         sta   $49
         stx   $4A
         dec   PORT01
         jsr   L0CF1
         inc   PORT01
         pla   
         clc   
         adc   #$01
         jsr   L0A6A
         pha   
         lda   #$01
         ldx   #$3E
         jsr   L0CC4
         pla   
         tay   
         lda   #$02
         ldx   #$3E
         jsr   L0CC4
         rts   
L09E0:   jsr   L0BB0
         lda   #$04
         sta   $3F12
L09E8:   jsr   L0B6F
         jsr   L0BC8
         lda   #$1E
         sta   $2802
         jsr   L0B6F
         jsr   L0BEC
         lda   #$1C
         sta   $2802
         dec   $3F12
         bne   L09E8
         rts   
L0A04:   jsr   L0BB0
         lda   #$04
         sta   $3F12
L0A0C:   jsr   L0B6F
         jsr   L0C10
         lda   #$1E
         sta   $2802
         jsr   L0B6F
         jsr   L0C34
         lda   #$1C
         sta   $2802
         dec   $3F12
         bne   L0A0C
         rts   
L0A28:   lda   #$04
         sta   $3F12
L0A2D:   jsr   L0B6F
         jsr   L0C58
         lda   #$1E
         sta   $2802
         jsr   L0B6F
         jsr   L0C73
         lda   #$1C
         sta   $2802
         dec   $3F12
         bne   L0A2D
         rts   
L0A49:   lda   #$04
         sta   $3F12
L0A4E:   jsr   L0B6F
         jsr   L0C8E
         lda   #$1E
         sta   $2802
         jsr   L0B6F
         jsr   L0CA9
         lda   #$1C
         sta   $2802
         dec   $3F12
         bne   L0A4E
         rts   
L0A6A:   ldy   #$3A
         sec   
L0A6D:   sbc   #$64
         bcs   L0A6D
L0A71:   dey   
         adc   #$0A
         bmi   L0A71
         adc   #$2F
         rts   
L0A79:   sta   $0AEE
         stx   $0AEC
         sty   $0AEA
         lda   PORT01
         pha   
         lda   #$35
         sta   PORT01
         lda   #$08
         sec   
         sbc   CIA1_TALO
         sta   $0A93
L0A92:   bpl   L0A92
         cmp   #$C9
         cmp   #$C9
         bit   $EA24
         lda   #$1F
         sta   D011
         ldx   #$10
L0AA2:   lda   $2803,x
         sta   $D000,x
         dex   
         bpl   L0AA2
         stx   D015
         stx   D01C
         ldx   #$07
L0AB3:   lda   $2814,x
         sta   $07F8,x
         lda   #$03
         sta   $D027,x
         dex   
         bpl   L0AB3
         lda   #$01
         sta   $D025
         lda   #$0E
         sta   $D026
         lda   $2802
         sta   D018
         inc   $3F15
         lda   #$F0
         ldx   #$0A
         sta   $FFFE
         stx   $FFFF
         lda   #$FA
         sta   D012
         inc   D019
         pla   
         sta   PORT01
         ldy   #$5E
         ldx   #$5E
         lda   #$5E
         rti   
L0AF0:   sta   $0B6D
         stx   $0B6B
         sty   $0B69
         lda   PORT01
         pha   
         lda   #$35
         sta   PORT01
         lda   #$08
         sec   
         sbc   CIA1_TALO
         sta   $0B0A
L0B09:   bpl   L0B09
         cmp   #$C9
         cmp   #$C9
         bit   $EA24
         lda   #$17
         sta   D011
         lda   #$02
         sta   $D001
         sta   $D003
         lda   #$28
         sta   $D000
         lda   #$40
         sta   $D002
         lda   #$03
         sta   $D010
         sta   D015
         lda   #$00
         sta   D01C
         lda   #$0B
         sta   $D027
         sta   $D028
         lda   $281C
         sta   $07F8
         lda   $281D
         sta   $07F9
         inc   $3F16
         jsr   $1003
         jsr   L0B8C
         lda   #$79
         ldx   #$0A
         sta   $FFFE
         stx   $FFFF
         lda   #$10
         sta   D012
         inc   D019
         pla   
         sta   PORT01
         ldy   #$5E
         ldx   #$5E
         lda   #$5E
         rti   
L0B6F:   pha   
         lda   $3F15
L0B73:   cmp   $3F15
         beq   L0B73
         pla   
         rts   
L0B7A:   pha   
         lda   $3F16
L0B7E:   cmp   $3F16
         beq   L0B7E
         pla   
         rts   
         .byte $20, $7A, $0B, $CA, $D0, $FA, $60
L0B8C:   ldx   #$07
         lda   #$FE
L0B90:   sta   CIA1_PA
         pha   
         lda   $DC01
         sta   $3F17,x
         pla   
         sec   
         rol   a
         dex   
         bpl   L0B90
L0BA0:   pha   
         and   #$07
         tax   
         pla   
         lsr   a
         lsr   a
         lsr   a
         tay   
         lda   $3F17,y
         and   $3F0A,x
         rts   
L0BB0:   ldx   #$00
L0BB2:   lda   $3500,x
         sta   $3000,x
         lda   $3600,x
         sta   $3400,x
         lda   $3700,x
         sta   $3800,x
         inx   
         bne   L0BB2
         rts   
L0BC8:   ldx   #$00
L0BCA:   asl   $3000,x
         lda   $3100,x
         rol   a
         sta   $3900,x
         asl   $3400,x
         lda   $3200,x
         rol   a
         sta   $3A00,x
         asl   $3800,x
         lda   $3300,x
         rol   a
         sta   $3B00,x
         inx   
         bne   L0BCA
         rts   
L0BEC:   ldx   #$00
L0BEE:   asl   $3000,x
         lda   $3900,x
         rol   a
         sta   $3100,x
         asl   $3400,x
         lda   $3A00,x
         rol   a
         sta   $3200,x
         asl   $3800,x
         lda   $3B00,x
         rol   a
         sta   $3300,x
         inx   
         bne   L0BEE
         rts   
L0C10:   ldx   #$00
L0C12:   lsr   $3000,x
         lda   $3100,x
         ror   a
         sta   $3900,x
         lsr   $3400,x
         lda   $3200,x
         ror   a
         sta   $3A00,x
         lsr   $3800,x
         lda   $3300,x
         ror   a
         sta   $3B00,x
         inx   
         bne   L0C12
         rts   
L0C34:   ldx   #$00
L0C36:   lsr   $3000,x
         lda   $3900,x
         ror   a
         sta   $3100,x
         lsr   $3400,x
         lda   $3A00,x
         ror   a
         sta   $3200,x
         lsr   $3800,x
         lda   $3B00,x
         ror   a
         sta   $3300,x
         inx   
         bne   L0C36
         rts   
L0C58:   ldx   #$00
L0C5A:   lda   $3100,x
         asl   a
         sta   $3900,x
         lda   $3200,x
         asl   a
         sta   $3A00,x
         lda   $3300,x
         asl   a
         sta   $3B00,x
         inx   
         bne   L0C5A
         rts   
L0C73:   ldx   #$00
L0C75:   lda   $3900,x
         asl   a
         sta   $3100,x
         lda   $3A00,x
         asl   a
         sta   $3200,x
         lda   $3B00,x
         asl   a
         sta   $3300,x
         inx   
         bne   L0C75
         rts   
L0C8E:   ldx   #$00
L0C90:   lda   $3100,x
         lsr   a
         sta   $3900,x
         lda   $3200,x
         lsr   a
         sta   $3A00,x
         lda   $3300,x
         lsr   a
         sta   $3B00,x
         inx   
         bne   L0C90
         rts   
L0CA9:   ldx   #$00
L0CAB:   lda   $3900,x
         lsr   a
         sta   $3100,x
         lda   $3A00,x
         lsr   a
         sta   $3200,x
         lda   $3B00,x
         lsr   a
         sta   $3300,x
         inx   
         bne   L0CAB
         rts   
L0CC4:   sta   $0CE8
         stx   $0CE9
         sty   $0CE5
         lda   #$00
         asl   $0CE5
         rol   a
         asl   $0CE5
         rol   a
         asl   $0CE5
         rol   a
         ora   #$34
         sta   $0CE6
         ldx   #$07
         ldy   #$15
L0CE4:   lda   $5E1F,x
         sta   $5E1F,y
         dey   
         dey   
         dey   
         dex   
         bpl   L0CE4
         rts   
L0CF1:   ldy   #$00
         sty   $4B
L0CF5:   sty   $4C
         lda   #$84
         jsr   L0E94
         lsr   a
         php   
         tax   
         bne   L0D20
         sty   $4B
         jsr   L0E9D
         jsr   L0E9D
         sta   $4C
         bcs   L0D15
L0D0D:   jsr   L0EA1
L0D10:   jsr   L0EC3
         bcc   L0D8A
L0D15:   inx   
         bne   L0D0D
         inc   $4C
         bne   L0D0D
L0D1C:   plp   
         bcc   L0CF5
         rts   
L0D20:   lda   #$04
         cpy   #$90
         rol   a
         sta   $2900,y
         cpy   #$3E
         bcs   L0D39
         lda   #$15
         cpy   #$20
         bcs   L0D36
         cpy   #$18
         adc   #$F2
L0D36:   sta   $2A00,y
L0D39:   iny   
         bne   L0D20
         lda   #$20
         sta   $50
         dex   
         beq   L0D87
         jsr   L0DE6
         ldx   #$00
L0D48:   php   
         stx   $4D
         jsr   L0E64
         tax   
         bpl   L0D65
         jsr   L0E94
         adc   #$01
         cpx   #$C0
         bcc   L0D5C
         adc   #$07
L0D5C:   tay   
         lda   #$00
         cpx   #$84
         bcs   L0D65
         lda   $4E
L0D65:   iny   
         ldx   $4D
         plp   
L0D69:   bcc   L0D78
         sta   $2900,x
         inx   
         cpx   #$01
L0D71:   dey   
         bne   L0D69
         sta   $4E
         beq   L0D48
L0D78:   cpx   $50
         bcc   L0D7E
         ora   #$10
L0D7E:   sta   $2A00,x
         inx   
         cpx   $4F
         bcc   L0D71
         dey   
L0D87:   jsr   L0E15
L0D8A:   jsr   L0E64
         bcc   L0D10
         tax   
         beq   L0D1C
         sty   $4C
         cmp   #$09
         bcc   L0DAC
         tya   
         cpx   #$1D
         bcs   L0DAC
         dex   
         txa   
         lsr   a
         ror   $4C
         inc   $4C
         lsr   a
         rol   $4C
         jsr   L0E8A
         adc   #$00
L0DAC:   sta   $4F
         ldx   #$10
         jsr   L0E66
         sbc   $50
         tax   
         cmp   #$04
         bcc   L0DC0
         inc   $4C
         lsr   a
         jsr   L0E8A
L0DC0:   eor   #$FF
         sta   $4D
         lda   $4C
         cpx   #$0A
         bcc   L0DD1
         lda   $0EC4,x
         jsr   L0E94
         clc   
L0DD1:   eor   #$FF
         adc   $4A
         sta   $4E
         jsr   L0EBD
         jsr   L0EBD
L0DDD:   jsr   L0EBD
         dec   $4F
         bne   L0DDD
         beq   L0D8A
L0DE6:   tya   
L0DE7:   sta   $2900,y
         sta   $293E,y
         iny   
         bne   L0DE7
         ldx   #$03
L0DF2:   lda   $0EE7,x
         jsr   L0E94
         adc   $0EEA,x
         sta   $4D,x
         sta   $0EEC
         dex   
         bne   L0DF2
L0E03:   lda   #$84
         jsr   L0E94
         ldy   $0ED5,x
         sta   $2900,y
         ldy   #$00
         inx   
         cpx   $4E
         bcc   L0E03
L0E15:   tya   
L0E16:   sta   $2A3E,y
         iny   
         bne   L0E16
L0E1C:   ldx   $2900,y
         inc   $2A5E,x
         inc   $2A3E,x
         cpy   #$3E
         bcs   L0E32
         ldx   $2A00,y
         inc   $2A6E,x
         inc   $2A3E,x
L0E32:   iny   
         bne   L0E1C
         ldx   #$D0
L0E37:   sta   $29BE,x
         clc   
         adc   $298E,x
         inx   
         bne   L0E37
L0E41:   tya   
         ldx   $2900,y
         ldy   $2A8E,x
         inc   $2A8E,x
         sta   $2ABE,y
         tay   
         cpy   #$3E
         bcs   L0E60
         ldx   $2A00,y
         ldy   $2A9E,x
         inc   $2A9E,x
         sta   $2BBE,y
         tay   
L0E60:   iny   
         bne   L0E41
         rts   
L0E64:   ldx   #$00
L0E66:   tya   
L0E67:   jsr   L0EAA
         rol   a
         inx   
         sec   
         sbc   $2A3E,x
         bcs   L0E67
         adc   $2A6E,x
         bcs   L0E80
         adc   $2A8E,x
         tax   
         lda   $2ABE,x
         clc   
         rts   
L0E80:   clc   
         adc   $2A9D,x
         tax   
         lda   $2BBE,x
         sec   
         rts   
L0E8A:   rol   $4C
         tax   
         cmp   #$09
         bcs   L0EA1
         lda   $0ECC,x
L0E94:   jsr   L0EA3
L0E97:   lsr   $4C
         ror   a
         bcc   L0E97
         rts   
L0E9D:   jsr   L0EA1
         tax   
L0EA1:   lda   #$80
L0EA3:   jsr   L0EAA
         ror   a
         bcc   L0EA3
         rts   
L0EAA:   lsr   $4B
         bne   L0EBC
         pha   
         lda   ($47),y
         inc   $47
         bne   L0EB7
         inc   $48
L0EB7:   sec   
         ror   a
         sta   $4B
         pla   
L0EBC:   rts   
L0EBD:   ldy   $49
         lda   ($4D),y
         ldy   #$00
L0EC3:   sta   ($49),y
         inc   $49
         bne   L0ECD
         inc   $4A
         inc   $4E
L0ECD:   rts   
         .byte $81, $82, $84, $88, $90, $A0, $C0, $82
         .byte $84, $C0, $00, $08, $07, $09, $06, $0A
         .byte $05, $0B, $04, $0C, $03, $0D, $02, $0E
         .byte $01, $0F, $88, $90, $90, $03, $00, $00
         .byte $00, $00, $00, $00, $00, $00, $00, $00
         .byte $00, $00, $00, $00, $00, $00, $00, $00
         .byte $00, $00


; ----------------------------------------------------------------------
; Data, straight from the image
; ----------------------------------------------------------------------
        * = $1000
        .binary IMAGE, $1000, $1000     ; SID player + music

; ----------------------------------------------------------------------
; Launcher, at $6000 - above all the intro's data.  It must NOT sit in
; $2000-$27FF: that range reads as zero in the image, and the SID player's
; frequency tables (LDA $1F40,Y / LDA $1F56,Y) index straight through
; $1FFF into $2000-$2055.  Code bytes there feed the player garbage and
; crash it.  Nothing references $6000+.
; ----------------------------------------------------------------------
        * = $6000

launch:
        lda #147
        jsr CHROUT
        ldx #0
lp_msg:
        lda msg_menu,x
        beq lp_key
        jsr CHROUT
        inx
        bne lp_msg
lp_key:
        jsr GETIN
        cmp #'1'
        beq mode_1
        cmp #'2'
        beq mode_2
        cmp #'3'
        beq mode_3
        cmp #'4'
        beq mode_4
        cmp #'5'
        beq mode_5
        jmp lp_key

mode_4:
        lda #$15                ; ROM charset, screen $0400: is the TEXT there?
        sta probe_d018
        lda #0
        sta probe_dump
        jmp probe
mode_5:
        lda #$1C                ; the intro's charset: are the GLYPHS there?
        sta probe_d018
        lda #1
        sta probe_dump
probe:
        sei
        jsr probe_arm           ; CIA2 deadman and the NMI vector
        jmp enter

mode_3:
        sei
        jsr vec_captured
        inc D030                ; host to 2 MHz, as the decruncher does
        jsr rewrite
        lda #$37
        sta PORT01
        dec D030                ; and back, in the decruncher's order
        jmp enter_vectors
mode_2:
        sei
        jsr vec_captured
        jsr rewrite
        jmp enter
mode_1:
        sei
        jsr vec_captured
enter:
        lda #$37
        sta PORT01
enter_vectors:
        ; IRQ vector under the KERNAL as captured ($0983); the intro
        ; installs its own at L08D7.
        lda #$83
        sta $FFFE
        lda #$09
        sta $FFFF
        ; the decruncher's exit copies its end pointer to BASIC's
        lda #$2B
        sta VARTAB
        sta PTRLO
        lda #$51
        sta VARTAB1
        sta PTRHI
        cli
        jmp L080A

; NMI vector under the KERNAL as captured ($FF05).
vec_captured:
        lda #$05
        sta $FFFA
        lda #$FF
        sta $FFFB
        rts

; Re-mirror $1000-$5FFF: read and write every byte back in place, ascending.
; The shadow copy does not change; the host copy is rewritten as a burst.
rewrite:
        lda #$00
        sta $FC
        lda #$10
        sta $FD
        ldy #0
rw_loop:
        lda ($FC),y
        sta ($FC),y
        iny
        bne rw_loop
        inc $FD
        lda $FD
        cmp #$60
        bne rw_loop
        rts

; Timer A free-runs from $FFFF; Timer B counts its underflows once and
; raises NMI when it runs out.  The intro never touches CIA2.
probe_arm:
        lda #$7F
        sta CIA2_ICR
        lda CIA2_ICR
        lda #$FF
        sta CIA2_TALO
        sta CIA2_TAHI
        lda #PROBE_TB
        sta CIA2_TBLO
        lda #0
        sta CIA2_TBHI
        lda #$82
        sta CIA2_ICR
        lda CIA2_CRB
        and #$80
        ora #$59                ; one-shot, force load, count A underflows, start
        sta CIA2_CRB
        lda CIA2_CRA
        and #$80
        ora #$11                ; continuous, force load, start
        sta CIA2_CRA
        lda #<probe_nmi
        sta $FFFA
        lda #>probe_nmi
        sta $FFFB
        rts

; Three seconds in: take the VIC away from the intro and show what the
; host RAM holds.  Never returns.
probe_nmi:
        lda CIA2_ICR            ; acknowledge
        lda #$35
        sta PORT01              ; I/O in, whatever the intro was doing
        lda #0
        sta D01A                ; the intro's raster IRQs off
        lda #$FF
        sta D019
        lda #$7F
        sta CIA1_ICR
        lda CIA2_PA
        ora #$03
        sta CIA2_PA             ; VIC bank 0
        lda #$1B
        sta D011                ; display on, 25 rows
        lda #$08
        sta D016                ; hires, 40 columns
        lda #0
        sta D015                ; sprites off
        lda #14
        sta D020
        lda #6
        sta D021                ; blue: an empty cell is now visible
        lda probe_d018
        sta D018
        lda probe_dump
        beq probe_hold          ; mode 4: nothing more, the intro's screen shows
        ldx #0                  ; mode 5: every screen code once, white
pd_loop:
        txa
        sta $0400,x
        lda #1
        sta $D800,x
        inx
        bne pd_loop
probe_hold:
        jmp probe_hold

probe_d018:     .byte 0
probe_dump:     .byte 0

msg_menu:
        .text "PROTOVISION INTRO - METAL DUST", 13, 13
        .text "1  AS LOADED", 13
        .text "2  REWRITE $1000-$5FFF FIRST", 13
        .text "3  REWRITE WITH HOST AT 2MHZ", 13
        .text "4  PROBE AT 3S: ROM CHARSET  (TEXT?)", 13
        .text "5  PROBE AT 3S: OWN CHARSET (GLYPHS?)", 13, 13
        .text "TURBO ON: 2 AND 3 BURST AT 20MHZ", 13
        .text "PROBES: BLUE = VIC ALIVE", 13, 0

; ----------------------------------------------------------------------
; More data, straight from the image
; ----------------------------------------------------------------------
        * = $2800
        .binary IMAGE, $2800, $0100     ; variables, VIC template, sprite pointers
        * = $3000
        .binary IMAGE, $3000, $1000     ; logo charsets + sprites
        * = $4000
        .binary IMAGE, $4000, $2000     ; ten text pages
