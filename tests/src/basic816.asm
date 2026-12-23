; ======================================================================
; basic816.asm - a small BASIC interpreter that lives in SuperRAM
; 64tass source.  Load address $2000, run with SYS 8192.
;
;   LOAD"BASIC816",8,1
;   SYS 8192
;
; RUNS IN BOTH MODES.  Only CHROUT and CHRIN are used, and every byte of
; the interpreter sits below $4000 - which is not an accident.  In C128
; mode the default bank has RAM only at $0000-$3FFF; $4000 upwards is
; BASIC and KERNAL ROM.  Code or data placed above that would read as ROM
; on a C128 and as RAM on a C64, and would work on exactly one of them.
;
; WHY THIS EXISTS
;
; An interpreter is a harsher test of memory than any benchmark.  It is
; nothing but pointer chasing: every character of every line is fetched
; through a long pointer, the same bytes are re-read on every pass of a
; loop, and the access pattern is irregular in a way a block copy never
; is.  If SuperRAM drops, reorders or aliases anything, a program stops
; behaving like itself - and unlike a corrupted picture, a corrupted
; interpreter usually says so by failing in a repeatable place.
;
; SUPERRAM HOLDS EVERYTHING THE PROGRAM IS:
;
;   $02:0000  program text, stored as source (its own bank)
;   $03:0000  variables - two-character typed names (their own bank)
;
; The interpreter code runs from bank $00; nothing of the user's program
; is ever copied down to it.  Lines are read with LDA [dp],Y long
; indirect, and inserting or deleting a line moves the text with MVN and
; MVP - block moves whose source and destination banks are both $02, so
; they never touch host memory.
;
; IT INTERPRETS SOURCE, NOT TOKENS.  There is no tokeniser and no
; detokeniser, which removes a large amount of code and makes LIST
; trivial.  It also makes the interpreter slower and therefore a better
; memory test, since every keyword is re-matched from SuperRAM on every
; single execution.
;
; THE LANGUAGE
;
;   Direct mode:  LIST  RUN  NEW  plus any statement, executed at once
;   Program:      a line number followed by statements
;
;   PRINT <expr|"text">[,|;...]   IF <expr> THEN <line|stmt>
;   LET <var>=<expr>              GOTO <line|SUBname>
;   <var>=<expr>                  GOSUB <line|SUBname>  /  RETURN
;   INPUT <var>                   FOR <var>=<e> TO <e> [STEP <e>] / NEXT
;   GET <var>                     SUB <name>         (a named-subroutine label)
;   DIM <name>(<size>[,..])       END   STOP   REM   NEW   CLR
;   DATA <const>[,<const>...]     READ <var>[,<var>...]   RESTORE [<line>]
;   RENUMBER [<newstart>[,<increment>[,<oldstart>]]]   (updates references)
;   POKE <bank>,<addr>,<val>      SYS <bank>,<addr>[,a[,x[,y]]]
;   MOVE <sbank>,<sadr>,<dbank>,<dadr>,<count>   SLOW   FAST
;   LOAD "<name>"[,<dev>]         SAVE "<name>"[,<dev>]
;   BLOAD "<name>"[,U<u>][,B<bank>][,P<adr>]
;   BSAVE "<name>"[,U<u>][,B<bank>],P<start> TO P<end>
;   OPEN <lf>[,<dev>[,<sa>[,<name>]]]     CLOSE <lf>
;   PRINT# <lf>[,<items>]   INPUT# <lf>,<var>...   GET# <lf>,<var>
;
;   Graphics (VIC-II bitmap, hires 320x200 or multicolour 160x200):
;   GRAPHIC <mode>[,<clear>]      mode 0=text, 1=hires, 3=multicolour
;   COLOR <source>,<colour>       source 0=bg 1=fg 2=mc1 3=mc2 4=border
;   DRAW <src>,<x>,<y>[TO <x>,<y>]...            a dot, or a line/polyline
;   BOX <src>,<x1>,<y1>,<x2>,<y2>[,<fill>]
;   CIRCLE <src>,<xc>,<yc>,<radius>[,<fill>]
;   The draw <src> is a colour source: 0 erases, 1 = fg, 2/3 multicolour.
;
;   Sprites (VIC-II hardware sprites, numbered 1-8; use in a GRAPHIC mode):
;   SPRITE <n>[,<on>[,<colour>[,<pri>[,<xexp>[,<yexp>[,<mode>]]]]]]
;   MOVSPR <n>,<x>,<y>            SPRCOLOR <mc1>,<mc2>
;   Each sprite's 63-byte shape is POKEd to $4000+<n-1>*64 in bank 0.
;
;   CHARDEF <screencode>,<r0>,<r1>,..,<r7>   redefine a text character's 8x8
;                                            cell (first CHARDEF copies the ROM
;                                            charset to RAM and switches to it).
;   CHAR <src>,<column>,<row>,<string>[,<rvs>]   stamp text into the bitmap at
;                                                a character cell (0-39, 0-24).
;
;   Reserved variables: ST (I/O status), TI (jiffy clock), TI$ ("HHMMSS",
;                       assignable to set the clock).
;
;   Numeric functions:  PEEK(bank,addr)  ABS  SGN  INT  SQR  SIN  COS  TAN
;                       ATN  LOG  EXP  RND  LEN  ASC  VAL  INSTR(a$,b$[,n])
;                       DEC(hex$)  JOY(port)
;   String functions:   CHR$  STR$  LEFT$  RIGHT$  MID$  HEX$
;
;   Values are Commodore 5-byte binary floats; % variables truncate to 16-bit
;   integers.  Variable and array names are up to two significant characters
;   (a letter, then a letter or digit) with an optional type suffix: % integer,
;   $ string, none floating point.  A, A% and A$ are three different variables.
;   SUB names, by contrast, are significant in full (up to 16 characters).
;   Constants may be decimal, a .fraction, or $hex.
;
;   Simple variables, arrays and the string heap all share one SuperRAM bank,
;   C128-style: variables grow up from the bottom, arrays and strings share a
;   heap growing down from the top, and they meet as ?OUT OF MEMORY.
;
;   PEEK and POKE ALWAYS NAME THEIR BANK, as a separate first argument:
;
;       POKE 3,$2000,23       write 23 to bank 3, address $2000
;       A=PEEK(2,$2000)       read bank 2, address $2000
;
;   There is exactly one form of each, deliberately.  The bank is then a
;   computed value like any other, so POKE B,A,X can walk banks in a loop -
;   and there is no way to write a poke whose bank depends on how the
;   address expression happened to be parsed.
;
;   SYS calls machine code anywhere in the 65816's address space, with the
;   three registers optional and defaulting to zero:
;
;       SYS 4,8192,1,0,0      call $04:2000 with A=1, X=0, Y=0
;       SYS 0,$C000           call $00:C000 with A, X and Y zero
;
;   THE TARGET MUST END IN RTL.  Naming a bank makes the call a long one,
;   and an RTS would pop two bytes of a three byte return address.
;
;   Operators, loosest first:  = <> < > <= >=   then  + -   then  * /
;   Parentheses nest.  Comparisons yield 1 or 0.
;
; LINE EDITING IS THE KERNAL'S.  Input goes through CHRIN, so the machine's
; own screen editor is in charge: cursor keys, INST/DEL, and cursoring up
; to a LISTed line, changing it and pressing RETURN to replace it.  None of
; that is implemented here and none of it needs to be.
;
; RUN/STOP is not trapped: a runaway loop needs a reset.  That is a
; deliberate omission, not an oversight - the STOP key check costs a
; KERNAL call in the inner loop and would blunt the very thing being
; measured.
; ======================================================================

        .cpu "65816"
        .as
        .xs

        * = $2000

; ----------------------------------------------------------------------
; KERNAL
; ----------------------------------------------------------------------
CHROUT          = $FFD2
CHRIN           = $FFCF
GETIN           = $FFE4
SETLFS          = $FFBA
SETNAM          = $FFBD
KOPEN           = $FFC0
KCLOSE          = $FFC3
CHKIN           = $FFC6
CHKOUT          = $FFC9
CLRCHN          = $FFCC
READST          = $FFB7
SETBNK          = $FF68        ; C128 only; unused ROM on a C64

; ----------------------------------------------------------------------
; SuperRAM layout.  $00 is the host image and $01 the SuperCPU's own
; ROM/SRAM, so neither is ours; $02 is reserved for the interpreter itself
; (Stage 2), and the data banks start at $03.
; ----------------------------------------------------------------------
INTERP_BANK     = $02           ; the interpreter's own code/data bank
FNAME0          = $033C         ; bank-0 scratch (tape buffer) for LOAD/SAVE names
SR_BANK         = $03           ; program text: its own bank
PROG_BASE       = $0000         ; program text, within its bank
PROG_TOP        = $FF00         ; refuse to grow past this
VAR_BANK        = $04           ; simple variables, arrays AND the string heap
VARENT          = 7             ; simple-variable entry: 2 name + 5 value bytes
; C128-style single-bank layout, all in VAR_BANK:
;   [ simple variables ][ free ][ arrays + strings, interleaved ]
;    0 ........... vartop      strtop ................. STR_TOP
; Simple variables grow UP from $0000 (vartop).  Arrays and the string heap
; share one heap that grows DOWN from STR_TOP (strtop).  Arrays are a linked
; list (arrhead), so array entries and string bytes interleave freely and no
; block ever moves.  Collision of vartop with strtop = OUT OF MEMORY.
ARRAY_BANK      = VAR_BANK       ; arrays live in the variable bank now

; ----------------------------------------------------------------------
; Direct page.  The interpreter's long pointers must be IN the direct
; page to be usable as [dp],Y, and the direct page must be in RAM that is
; visible in both modes - hence below $4000.  DP is set to DPBASE on
; entry and dropped to 0 only around KERNAL calls, which assume it.
; ----------------------------------------------------------------------
DPBASE          = $3F80

txtptr          = $00           ; long: current position in program text
linptr          = $03           ; long: start of the line being executed
tmpptr          = $06           ; long: scratch
srcptr          = $09           ; long: scratch for moves
acc             = $0C           ; word: 16-bit integer scratch (acc_to_int result)
facret          = $0E           ; word: return-address save for push_fac/pop_fac
tmpw            = $10           ; word: scratch
curline         = $12           ; word: line number being executed
linelen         = $14           ; byte
varidx          = $15           ; byte
tokbuf          = $16           ; byte: last keyword match length
errcode         = $17           ; byte
running         = $18           ; byte: non-zero while a program runs
forsp           = $19           ; byte: FOR stack depth
gossp           = $1A           ; byte: GOSUB stack depth
signf           = $1B           ; byte
divtmp          = $1C           ; word
divcnt          = $1E           ; byte
varptr          = $20           ; long: -> current variable's value bytes (bank $03)
varoff          = $23           ; word: value-bytes offset within the variable bank
curname         = $25           ; word: parsed variable name, type in the high bits
curtype         = $27           ; byte: 0=float, 1=integer, 2=string
vartop          = $28           ; word: next free offset in the variable table
; Floating point: value = (-1)^sgn * (mantissa/2^32) * 2^(exp-$80), with the
; mantissa normalised so bit 31 is 1.  exp = 0 means the value is exactly 0.
facexp          = $2A           ; FAC exponent (biased by $80; 0 = zero)
facm            = $2B           ; FAC 32-bit mantissa (little-endian, bit 31 = 1)
facsgn          = $2F           ; FAC sign (bit 7 set = negative)
argexp          = $30           ; ARG exponent
argm            = $31           ; ARG 32-bit mantissa
argsgn          = $35           ; ARG sign
mscr            = $36           ; 10 bytes: mantissa multiply/divide scratch
fsign           = $40           ; byte: scratch sign
fintw           = $41           ; word: integer <-> float scratch
fdigix          = $43           ; byte: fraction digit index during parsing
; String evaluation.  A string value is a descriptor: a length byte and a
; 24-bit pointer to the bytes, which may sit in the program text (bank $02,
; for a literal) or the string heap (bank VAR_BANK).
strtop          = $44           ; word: string-heap alloc pointer in VAR_BANK,
                                ;       grows DOWN from STR_TOP
saclen          = $46           ; byte: string accumulator length
sacptr          = $47           ; long: string accumulator pointer (addr+bank)
sarglen         = $4A           ; byte: second string operand length
sargptr         = $4B           ; long: second string operand pointer
sptmp           = $4E           ; word: string scratch
soutf           = $50           ; byte: 0 = kout to screen, 1 = capture to sbuf
sbufi           = $51           ; byte: capture index into sbuf (used by STR$)
arrhead         = $52           ; word: offset of first array entry (0 = none),
                                ;       head of the array linked list in VAR_BANK
lvsave          = $54           ; long: saved lvalue pointer across RHS eval
lvtype          = $57           ; byte: saved lvalue type across RHS eval
bxbank          = $58           ; byte: BLOAD/BSAVE target SuperRAM bank
bxaddr          = $59           ; word: BLOAD/BSAVE start address
bxend           = $5B           ; word: BSAVE end address (exclusive)
bxflag          = $5D           ; byte: bit0 = P start given, bit1 = TO end given
linscan         = $5E           ; long: line walker for find_sub (named GOSUB)
subnl           = $61           ; byte: length of the SUB name being resolved
ins1ptr         = $62           ; long: INSTR haystack pointer
ins2ptr         = $65           ; long: INSTR needle pointer
ins1len         = $68           ; byte: INSTR haystack length
ins2len         = $69           ; byte: INSTR needle length
instst          = $6A           ; byte: INSTR 1-based start position
cptr            = $6B           ; long: constant / float-temp move pointer (math)
dlptr           = $6E           ; long: current line record for the DATA reader
; RENUMBER pointers (transient; only live during the RENUMBER command).
rnout           = $71           ; long: output cursor into the scratch bank
kwsave          = $74           ; long: keyword start while copying a line
rnin            = $77           ; long: input line record being copied
mlptr           = $7A           ; long: scan pointer for mapping a target line
rnlenpos        = $7D           ; long: where a rebuilt line's length byte goes
FEXP_ONE        = $81           ; exponent of 1.0 (mantissa $80000000)
STR_TOP         = $FFFF         ; top of the string heap within VAR_BANK

MAXLINE         = 80
FORDEPTH        = 8
GOSDEPTH        = 16

; ======================================================================
; Bootstrap - runs in host bank $00 where SYS 8192 lands.  It lifts the
; whole interpreter into SuperRAM bank INTERP_BANK and continues execution
; there, so the interpreter never runs in the cramped host bank.  The
; direct page and stack stay in bank $00 (the 65816 keeps them there);
; KERNAL calls reach the ROM through the trampolines whose bank-$00 copies
; do the actual JSR.
; ======================================================================
        * = $2000
bootstrap:
        sei
        clc
        xce                     ; native mode for the whole session
        lda #$36                ; drop the BASIC ROM: $A000-$BFFF becomes RAM,
        sta $01                 ; which we never use its ROM for.  KERNAL (bit1)
                                ; and I/O (bit2) stay mapped for the trampolines
                                ; and the VIC.  DP is still 0 here, so this is
                                ; the $00:0001 processor port.
        rep #$30
        .al
        .xl
        ldx #$2000              ; copy $00:$2000..image_end into INTERP_BANK
        ldy #$2000
        lda #image_end-$2000-1
        mvn $00, INTERP_BANK    ; 64tass order: mvn srcbank, destbank
        sep #$30
        .as
        .xs
        lda #INTERP_BANK        ; data bank: tables and buffers live in bank $02
        pha
        plb
        rep #$20
        .al
        lda #DPBASE             ; direct page (stays in bank $00)
        tcd
        sep #$20
        .as
        lda #INTERP_BANK        ; long-jump to INTERP_BANK:start via RTL
        pha
        rep #$20
        .al
        lda #start-1
        pha
        sep #$20
        .as
        rtl

; ----------------------------------------------------------------------
; Entry proper - now executing from bank INTERP_BANK, DBR = INTERP_BANK.
; ----------------------------------------------------------------------
start:
        sep #$30
        .as
        .xs

        lda #0
        sta soutf               ; output goes to the screen until STR$ says otherwise
        sta gmcm                ; graphics: start in single-colour (hires) intent
        sta gbg                 ; background/erase colour = black
        lda #1
        sta gfg                 ; foreground colour = white
        lda #2
        sta gmc1                ; multicolour 1 default
        lda #3
        sta gmc2                ; multicolour 2 default
        stz ggfx                ; start in text mode
        stz chd_active          ; ROM character set until CHARDEF sets up RAM
        lda #$15
        sta txt_d018            ; text-mode $D018: ROM charset at $1000
        lda #4                  ; PLAY defaults: octave 4, quarter notes,
        sta moct
        stz maccid
        rep #$20
        .al
        lda #0
        sta mvoff
        lda #4
        sta mnlen
        sep #$20
        .as
        lda #4
        sta mtempo              ; jiffies per sixteenth
        lda #$10
        sta mwave               ; triangle waveform

        jsr prog_new

        ; Startup screen colours.  The VIC is in host bank $00 but DBR is
        ; INTERP_BANK, so these are long stores.
        lda #0
        sta @l $00d021          ; background: black
        lda #5
        sta @l $00d020          ; border: green

        ldx #0
banner_lp:
        lda banner,x
        beq banner_done
        jsr kout
        inx
        bra banner_lp
banner_done:

; ----------------------------------------------------------------------
; Direct-mode loop: read a line, store it if numbered, run it if not.
; ----------------------------------------------------------------------
ready_loop:
        lda #0
        sta running
        sta stopped
        sta forsp
        sta gossp

        ldx #0
rl_prompt:
        lda msg_ready,x
        beq rl_input
        jsr kout
        inx
        bra rl_prompt

rl_input:
        jsr read_line
        lda linbuf
        beq rl_input            ; empty line: no READY, just prompt again

        ldy #0
        jsr skip_spaces_buf
        lda linbuf,y
        jsr is_digit
        bcc rl_command

        jsr store_line
        bra rl_input            ; stored a program line: no READY

rl_command:
        jsr set_txt_to_buf
        jsr exec_statements
        bra ready_loop          ; immediate command / run done: reset and READY

; ======================================================================
; Console
; ======================================================================
;
; Every KERNAL entry assumes DP = 0, and the interpreter runs with
; DP = DPBASE.  These two wrappers are the only places that changes, so
; nothing else in the file has to think about it.
;
; STACK WIDTH MATTERS HERE.  This routine originally pushed A while the
; accumulator was 16 bits and popped it back after dropping to 8, so every
; single character printed leaked one byte onto the stack and misaligned
; everything above it - the RTS then returned to a garbage address.  One
; banner character was enough to fill the screen with rubbish.
;
; Every stack operation below is in 8-bit mode.  The rep/sep blocks contain
; nothing but LDA and TCD, so widths and pushes can never disagree again.
kout:
        pha
        lda soutf
        beq ko_screen
        pla                     ; capture mode (STR$): append to sbuf
        phx
        ldx sbufi
        sta sbuf,x
        inx
        stx sbufi
        plx
        rts
ko_screen:
        pla                     ; A = the character
        phb                     ; the KERNAL needs DBR=0 and DP=0
        phx
        phy
        pha                     ; save the character
        lda #0
        pha
        plb                     ; DBR = 0
        rep #$20
        .al
        lda #0
        tcd                     ; DP = 0
        sep #$20
        .as
        lda 1,s                 ; the character, back into A
        jsl tr_chrout           ; -> bank $00: jsr CHROUT / rtl
        rep #$20
        .al
        lda #DPBASE
        tcd
        sep #$20
        .as
        pla                     ; keep A = the character for the caller
        ply
        plx
        plb                     ; restore DBR = INTERP_BANK
        rts

; kchrin - CHRIN with the direct page dropped, as the KERNAL requires.
;
; With the keyboard as the default input this runs the SCREEN EDITOR: the
; cursor appears, the arrow keys move it, INST/DEL works, and pressing
; RETURN hands back the line as it appears ON THE SCREEN.  That is what
; makes cursoring up to a LISTed line, changing a character and pressing
; RETURN replace that line - the way BASIC is actually edited on these
; machines.
;
kchrin:
        phb
        phx
        phy
        lda #0
        pha
        plb                     ; DBR = 0
        rep #$20
        .al
        lda #0
        tcd                     ; DP = 0
        sep #$20
        .as
        jsl tr_chrin            ; -> bank $00: jsr CHRIN / rtl
        pha
        rep #$20
        .al
        lda #DPBASE
        tcd
        sep #$20
        .as
        pla
        ply
        plx
        plb
        rts

; kgetin - GETIN with the direct page dropped: returns the next key in A, or
; 0 if none is waiting (a non-blocking read, the way GET works).
kgetin:
        phb
        phx
        phy
        lda #0
        pha
        plb                     ; DBR = 0
        rep #$20
        .al
        lda #0
        tcd                     ; DP = 0
        sep #$20
        .as
        jsl tr_getin            ; -> bank $00: jsr GETIN / rtl
        pha
        rep #$20
        .al
        lda #DPBASE
        tcd
        sep #$20
        .as
        pla
        ply
        plx
        plb
        rts

; ----------------------------------------------------------------------
; KERNAL trampolines.  These are JSL'd from the interpreter (bank
; INTERP_BANK); their bank-$00 copies do the JSR into the ROM (which only
; exists in bank $00) and RTL back.  DBR and DP are already set to 0 by the
; caller.  Kept together so they stay in the first copied page.
; ----------------------------------------------------------------------
tr_chrout:
        jsr CHROUT
        rtl
tr_chrin:
        jsr CHRIN
        rtl
tr_getin:
        jsr GETIN
        rtl
tr_setlfs:
        jsr SETLFS
        rtl
tr_setnam:
        jsr SETNAM
        rtl
tr_open:
        jsr KOPEN
        rtl
tr_close:
        jsr KCLOSE
        rtl
tr_chkin:
        jsr CHKIN
        rtl
tr_chkout:
        jsr CHKOUT
        rtl
tr_clrchn:
        jsr CLRCHN
        rtl
tr_readst:
        jsr READST
        rtl
tr_setbnk:
        jsr SETBNK
        rtl

; ----------------------------------------------------------------------
; Disk KERNAL wrappers.  Each drops DP to 0 for the call, because every
; KERNAL entry assumes it, and restores DPBASE afterwards, so nothing else
; in the interpreter has to think about the direct page.
;
; No bank switching: the interpreter never changes the machine's banking,
; so the KERNAL is still mapped where it was on entry, in either mode.
; ----------------------------------------------------------------------
kdp0:
        lda #0                  ; the KERNAL wants DBR=0 as well as DP=0
        pha
        plb
        rep #$20
        .al
        lda #0
        tcd
        sep #$20
        .as
        rts

kdpback:
        lda #INTERP_BANK
        pha
        plb
        rep #$20
        .al
        lda #DPBASE
        tcd
        sep #$20
        .as
        rts

kreadst:
        jsr kdp0
        jsl tr_readst
        pha
        jsr kdpback
        pla
        rts

kclrchn:
        jsr kdp0
        jsl tr_clrchn
        jmp kdpback

kfclose:
        jsr kdp0
        lda #2
        jsl tr_close
        jmp kdpback

; kfopen - open logical file 2 on device fdev, secondary address in .A.
; Carry set on failure.
kfopen:
        sta fsec
        ; the name is in the interpreter's bank, but the KERNAL reads it from
        ; bank 0, so copy it down into the tape buffer first.
        rep #$20
        .al
        lda #FNAME0
        sta tmpptr
        sep #$20
        .as
        lda #0
        sta tmpptr+2
        ldy #0
kfo_cp:
        cpy fnlen
        beq kfo_cpd
        lda fnbuf,y             ; DBR = INTERP_BANK -> the interpreter's copy
        sta [tmpptr],y          ; -> bank 0
        iny
        bra kfo_cp
kfo_cpd:
        ; grab the SETNAM/SETLFS parameters onto the stack while DBR still
        ; sees the interpreter's bank; kdp0 drops DBR to 0 for the KERNAL.
        lda fsec
        pha
        lda fdev
        pha
        lda fnlen
        pha
        jsr kdp0
        lda #0                  ; C128 SETBNK: name and data both bank 0.
        ldx #0                  ; On a C64 this is unused ROM, so the call
        jsl tr_setbnk              ; is harmless rather than conditional.
        pla                     ; fnlen
        ldx #<FNAME0
        ldy #>FNAME0
        jsl tr_setnam
        plx                     ; fdev
        ply                     ; fsec
        lda #2
        jsl tr_setlfs
        jsl tr_open
        php
        jsr kdpback
        plp
        rts

kchkin:
        jsr kdp0
        ldx #2
        jsl tr_chkin
        php
        jsr kdpback
        plp
        rts

kchkout:
        jsr kdp0
        ldx #2
        jsl tr_chkout
        php
        jsr kdpback
        plp
        rts

kfin:
        jsr kdp0
        jsl tr_chrin
        pha
        jsr kdpback
        pla
        rts

kfout:
        pha
        jsr kdp0
        pla
        jsl tr_chrout
        jmp kdpback

; ----------------------------------------------------------------------
; Generalised file wrappers for OPEN/CLOSE/PRINT#/INPUT#/GET#, which use an
; arbitrary logical file number in flfn (the LOAD/SAVE ones are fixed to 2).
; ----------------------------------------------------------------------
kopen_g:                                ; OPEN flfn, fdev, fsec, fnbuf/fnlen
        rep #$20
        .al
        lda #FNAME0
        sta tmpptr
        sep #$20
        .as
        lda #0
        sta tmpptr+2
        ldy #0
kog_cp:
        cpy fnlen                       ; copy the name into bank 0 for the KERNAL
        beq kog_cpd
        lda fnbuf,y
        sta [tmpptr],y
        iny
        bra kog_cp
kog_cpd:
        lda fsec                        ; stash the params while DBR still sees us
        pha
        lda fdev
        pha
        lda flfn
        pha
        lda fnlen
        pha
        jsr kdp0
        lda #0
        ldx #0
        jsl tr_setbnk
        pla                             ; fnlen
        ldx #<FNAME0
        ldy #>FNAME0
        jsl tr_setnam
        pla                             ; flfn -> A
        plx                             ; fdev -> X
        ply                             ; fsec -> Y
        jsl tr_setlfs
        jsl tr_open
        php
        jsr kdpback
        plp
        rts
kclose_g:
        ldx flfn                        ; read flfn while DBR still = INTERP_BANK
        jsr kdp0                        ; (kdp0 sets DBR=0 but preserves X)
        txa
        jsl tr_close
        jmp kdpback
kchkin_g:
        ldx flfn
        jsr kdp0
        jsl tr_chkin
        php
        jsr kdpback
        plp
        rts
kchkout_g:
        ldx flfn
        jsr kdp0
        jsl tr_chkout
        php
        jsr kdpback
        plp
        rts

; name_from_sacc - copy the string accumulator into fnbuf/fnlen (cap FNMAX).
name_from_sacc:
        lda saclen
        cmp #FNMAX+1
        bcc nfs_ok
        lda #FNMAX
nfs_ok:
        sta fnlen
        ldy #0
nfs_cp:
        cpy fnlen
        beq nfs_done
        lda [sacptr],y
        sta fnbuf,y
        iny
        bra nfs_cp
nfs_done:
        rts

crlf:
        lda #13
        jmp kout

; ----------------------------------------------------------------------
; read_line - a line of input into linbuf, zero terminated.
;
; This used to poll GETIN and hand-roll the echo and the backspace, which
; gave a teletype: no cursor keys, no insert, and no way to edit a LISTed
; line.  CHRIN instead runs the KERNAL screen editor and returns the line
; as it finally appears on screen, so all of that comes for free and this
; routine shrinks to a copy loop.  It also echoes for us, which is why
; nothing here prints.
;
; Overlong lines keep being read to the carriage return rather than
; stopping early, or the remainder would be left in the input stream and
; arrive as the next line.
; ----------------------------------------------------------------------
read_line:
        ldx #0
rd_lp:
        jsr kchrin
        cmp #13
        beq rd_done
        cpx #MAXLINE
        bcs rd_lp               ; past 80 characters: discard, but keep draining
        sta linbuf,x
        inx
        bra rd_lp
rd_done:
        lda #0
        sta linbuf,x
;	The editor leaves the cursor at the end of the line just entered, so
;	without this the next thing printed lands on the same line - which is
;	why READY. was appearing directly after the input.
        jmp crlf

; ======================================================================
; Program storage.  All of it lives in bank $02.
;
; A line is  [len:1][lineno:2][source...][0]  and len covers the whole
; record.  A len of 0 ends the program.  Lines are held in ascending
; order, so inserting means finding the place and opening a gap.
; ======================================================================

prog_new:
        rep #$30
        .al
        .xl
        lda #PROG_BASE
        sta tmpptr
        sep #$30
        .as
        .xs
        lda #SR_BANK
        sta tmpptr+2
        lda #0
        sta [tmpptr]            ; a zero length is the end of program
        jsr clr_vars
        rts

; ----------------------------------------------------------------------
; prog_end - tmpptr := address of the terminating zero.
; ----------------------------------------------------------------------
prog_end:
        rep #$20
        .al
        lda #PROG_BASE
        sta tmpptr
        sep #$20
        .as
        lda #SR_BANK
        sta tmpptr+2
pe_loop:
        lda [tmpptr]
        beq pe_done
        jsr adv_tmp_by_a
        bra pe_loop
pe_done:
        rts

adv_tmp_by_a:
        rep #$20
        .al
        and #$00FF
        clc
        adc tmpptr
        sta tmpptr
        sep #$20
        .as
        rts

; ----------------------------------------------------------------------
; find_line - look for the line number in tmpw.
;   tmpptr := the record at or after it
;   carry set = exact match
; ----------------------------------------------------------------------
find_line:
        rep #$20
        .al
        lda #PROG_BASE
        sta tmpptr
        sep #$20
        .as
        lda #SR_BANK
        sta tmpptr+2
fl_loop:
        lda [tmpptr]
        beq fl_notfound
        ldy #1
        rep #$20
        .al
        lda [tmpptr],y
        cmp tmpw
        beq fl_exact
        bcs fl_past
        sep #$20
        .as
        lda [tmpptr]
        jsr adv_tmp_by_a
        bra fl_loop
fl_exact:
        sep #$20
        .as
        sec
        rts
fl_past:
        sep #$20
        .as
        clc
        rts
fl_notfound:
        clc
        rts

; ----------------------------------------------------------------------
; store_line - insert, replace or delete the line now in linbuf.
;
; Y is the index of the first digit.  A line number with nothing after it
; deletes; anything else replaces.
; ----------------------------------------------------------------------
store_line:
        jsr parse_lineno_buf    ; -> tmpw, Y past the number
        sty linelen             ; remember where the text starts

;	Keep our own copy of the number.  find_line reads it from tmpw, but
;	open_gap below computes its move count into tmpw as well, so by the
;	time the record is written tmpw is the byte count - which for an insert
;	at the end of the program is 0.  That is why every line came out
;	numbered 0.
        rep #$20
        .al
        lda tmpw
        sta slnum
        sep #$20
        .as

        jsr find_line
        bcc sl_noexist

        jsr delete_line         ; replacing: remove the old one first

sl_noexist:
        ldy linelen
        jsr skip_spaces_buf
        lda linbuf,y
        bne sl_insert
        rts                     ; nothing after the number: deletion only

sl_insert:
        sty linelen             ; first real character

        ; measure the source, including its terminator
        ldx linelen
        ldy #0
sl_meas:
        lda linbuf,x
        beq sl_meas_done
        inx
        iny
        bra sl_meas
sl_meas_done:
        iny                     ; the zero
        tya
        clc
        adc #3                  ; len byte + line number
        sta tokbuf              ; record length

        ; is there room?
        jsr prog_end
        rep #$20
        .al
        lda tmpptr
        clc
        adc #$0100
        cmp #PROG_TOP
        sep #$20
        .as
        bcc sl_room
        lda #ERR_MEM
        jmp error
sl_room:

        ; open a gap of tokbuf bytes at the insertion point
        jsr find_line           ; tmpptr := where it goes
        jsr open_gap

        ; write the record
        lda tokbuf
        sta [tmpptr]
        ldy #1
        rep #$20
        .al
        lda slnum               ; NOT tmpw; see store_line
        sta [tmpptr],y
        sep #$20
        .as
        ldy #3
        ldx linelen
sl_copy:
        lda linbuf,x
        sta [tmpptr],y
        beq sl_copy_done
        inx
        iny
        bra sl_copy
sl_copy_done:
        rts

; ----------------------------------------------------------------------
; open_gap - make tokbuf bytes of room at tmpptr, moving the tail up.
;
; MVP moves DOWNWARD, which is what widening needs: copying from the old
; end to the new end so the regions may overlap.  Both banks are $02, so
; this never touches host memory.
; ----------------------------------------------------------------------
open_gap:
        lda tmpptr
        sta srcptr
        lda tmpptr+1
        sta srcptr+1            ; remember the insertion point

        jsr prog_end            ; tmpptr := terminator
        rep #$30
        .al
        .xl
        lda tmpptr              ; bytes to move = end - insertion + 1
        sec
        sbc srcptr
        sta tmpw

        ldx tmpptr              ; source: the last live byte
        ldy tmpptr
        sep #$20
        .as
        lda tokbuf
        rep #$20
        .al
        and #$00FF
        sta divtmp
        tya
        clc
        adc divtmp
        tay                     ; destination: that byte, shifted up

        lda tmpw                ; MVP count is bytes-1
        mvp SR_BANK, SR_BANK

        sep #$30
        .as
        .xs
        lda #INTERP_BANK        ; MVP left DBR at SR_BANK; restore the interpreter's
        pha
        plb

        lda srcptr
        sta tmpptr
        lda srcptr+1
        sta tmpptr+1
        lda #SR_BANK
        sta tmpptr+2
        rts

; ----------------------------------------------------------------------
; delete_line - remove the record at tmpptr, closing the gap with MVN.
; ----------------------------------------------------------------------
delete_line:
        lda tmpptr
        sta srcptr
        lda tmpptr+1
        sta srcptr+1
        lda [tmpptr]
        sta tokbuf              ; length of the doomed record

        jsr prog_end            ; tmpptr := terminator
        rep #$30
        .al
        .xl
        lda tmpptr
        sec
        sbc srcptr
        sec
        sbc #0
        sta tmpw                ; bytes from the record to the end

        sep #$20
        .as
        lda tokbuf
        rep #$20
        .al
        and #$00FF
        sta divtmp

        lda srcptr
        clc
        adc divtmp
        tax                     ; source: just past the record
        ldy srcptr              ; destination: the record itself

        lda tmpw
        sec
        sbc divtmp              ; count
        mvn SR_BANK, SR_BANK

        sep #$30
        .as
        .xs
        lda #INTERP_BANK        ; MVN left DBR at SR_BANK; restore the interpreter's
        pha
        plb

        lda srcptr
        sta tmpptr
        lda srcptr+1
        sta tmpptr+1
        lda #SR_BANK
        sta tmpptr+2
        rts

; ======================================================================
; LIST
; ======================================================================
do_list:
        rep #$20
        .al
        lda #PROG_BASE
        sta tmpptr
        sep #$20
        .as
        lda #SR_BANK
        sta tmpptr+2
li_loop:
        lda [tmpptr]
        beq li_done
        sta tokbuf

        ldy #1
        rep #$20
        .al
        lda [tmpptr],y
        sta fintw
        sep #$20
        .as
        jsr int_to_acc          ; line number is a plain integer
        jsr print_dec
        lda #32
        jsr kout

        ldy #3
li_text:
        lda [tmpptr],y
        beq li_eol
        jsr kout
        iny
        bra li_text
li_eol:
        jsr crlf
        lda tokbuf
        jsr adv_tmp_by_a
        bra li_loop
li_done:
        rts

; ======================================================================
; RUN
; ======================================================================
do_run:
        lda #1
        sta running
        lda #0
        sta stopped
        sta forsp
        sta gossp
        jsr clr_vars

        rep #$20
        .al
        lda #PROG_BASE
        sta linptr
        sep #$20
        .as
        lda #SR_BANK
        sta linptr+2

run_line:
        lda [linptr]
        bne rl_go
        lda #1                  ; ran off the end: a normal stop
        sta stopped
        lda #0
        sta running
        rts
rl_go:
        ldy #1
        rep #$20
        .al
        lda [linptr],y
        sta curline
        lda linptr
        clc
        adc #3
        sta txtptr
        sep #$20
        .as
        lda linptr+2
        sta txtptr+2

        jsr exec_statements
        lda stopped
        bne run_stop

        ; A jump has already put linptr where it belongs; advancing again
        ; would land one line past the target.
        lda jumped
        bne run_line

        lda [linptr]
        jsr adv_lin_by_a
        bra run_line
run_stop:
        rts

adv_lin_by_a:
        rep #$20
        .al
        and #$00FF
        clc
        adc linptr
        sta linptr
        sep #$20
        .as
        rts

; ======================================================================
; Statement execution
; ======================================================================
exec_statements:
        jsr skip_spaces
        lda [txtptr]
        beq es_done
        cmp #':'
        bne es_stmt
        jsr next_ch
        bra exec_statements
;	ORDER MATTERS.  This tested `running` first and looped while it was
;	set, which meant a GOTO carried on executing the REST of the line it
;	jumped out of before the jump took effect.  `jumped` has to win.
;
;	`stopped` is separate from `running` so that a direct-mode line with
;	several statements keeps going: in direct mode `running` is always 0,
;	so testing it here would end the line after one statement.
es_stmt:
        jsr exec_one
        lda jumped
        bne es_done
        lda stopped
        bne es_done
        bra exec_statements
es_done:
        rts

; ----------------------------------------------------------------------
; exec_one - dispatch a single statement.
; ----------------------------------------------------------------------
exec_one:
        lda #0
        sta jumped

        ldx #0
eo_search:
        lda kwtab_len,x
        beq eo_assign           ; no keyword matched: it must be LET
        jsr match_keyword
        bcs eo_found
        inx
        bra eo_search

eo_found:
        txa
        asl
        tax
        jmp (kwvec,x)

eo_assign:
        jmp st_let

; ----------------------------------------------------------------------
; match_keyword - does the text at txtptr start with keyword X?
; ----------------------------------------------------------------------
match_keyword:
        phx
        lda kwtab_lo,x
        sta srcptr
        lda kwtab_hi,x
        sta srcptr+1
        lda kwtab_len,x
        sta tokbuf

        ldy #0
mk_loop:
        lda [txtptr],y
        jsr upcase
        sta tmpw
        lda (srcptr),y          ; Y walks the text and the keyword together
        cmp tmpw
        bne mk_no
        iny
        cpy tokbuf
        bcc mk_loop

        ; matched: step the text pointer past it
        tya
        jsr adv_txt_by_a
        plx
        sec
        rts
mk_no:
        plx
        clc
        rts

adv_txt_by_a:
        rep #$20
        .al
        and #$00FF
        clc
        adc txtptr
        sta txtptr
        sep #$20
        .as
        rts

; ======================================================================
; Statements
; ======================================================================

st_print:
        lda [txtptr]
        cmp #'#'
        bne st_print_scr
        jsr next_ch
        jmp st_printf           ; PRINT# <lf>[,items] - print to a file
st_print_scr:
        jsr skip_spaces
        lda [txtptr]
        beq sp_nl
        cmp #':'
        beq sp_nl

sp_item:
        jsr skip_spaces
        jsr sniff_str
        bcc sp_number
        jsr eval_str
        jsr str_print
        bra sp_after
sp_number:
        jsr eval
        jsr print_dec

sp_after:
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        beq sp_sep
        cmp #';'
        beq sp_semi
        bra sp_nl
sp_sep:
        jsr next_ch
        lda #32
        jsr kout
        bra sp_item
sp_semi:
        jsr next_ch
        jsr skip_spaces
        lda [txtptr]
        beq sp_ret              ; trailing ; suppresses the newline
        cmp #':'
        beq sp_ret
        bra sp_item
sp_nl:
        jsr crlf
sp_ret:
        rts

; ----------------------------------------------------------------------
st_let:
        jsr skip_spaces
        jsr get_lvalue          ; select the target (simple variable or array element)
        lda curtype             ; reserved names: ST/TI read-only, TI$ sets the clock
        cmp #2
        beq sl_cktis
        lda curname
        cmp #'S'
        bne sl_ckti
        lda curname+1
        cmp #'T'
        beq sl_readonly
        bra sl_normal
sl_ckti:
        cmp #'T'
        bne sl_normal
        lda curname+1
        cmp #'I'
        beq sl_readonly
        bra sl_normal
sl_cktis:
        lda curname
        cmp #'T'
        bne sl_normal
        lda curname+1
        cmp #'I'|$80
        bne sl_normal
        jsr skip_spaces         ; TI$ = <string> : set the clock
        lda [txtptr]
        cmp #'='
        bne sl_readonly
        jsr next_ch
        jsr eval_str
        jmp settim_from_sacc
sl_readonly:
        lda #ERR_SYN
        jmp error
sl_normal:
        jsr skip_spaces
        lda [txtptr]
        cmp #'='
        beq sl_ok
        lda #ERR_SYN
        jmp error
sl_ok:
        lda curtype             ; remember the target across the right-hand side
        sta lvtype
        rep #$20
        .al
        lda varptr
        sta lvsave
        sep #$20
        .as
        lda varptr+2
        sta lvsave+2
        jsr next_ch
        lda lvtype
        cmp #2
        beq sl_str
        jsr eval
        jsr sl_restore
        jsr var_store
        rts
sl_str:
        jsr eval_str
        jsr sl_restore
        jsr str_assign
        rts
sl_restore:
        lda lvtype
        sta curtype             ; the array path of var_store needs the type
        rep #$20
        .al
        lda lvsave
        sta varptr
        sep #$20
        .as
        lda lvsave+2
        sta varptr+2
        rts

; ----------------------------------------------------------------------
st_goto:
        jsr skip_spaces
        lda [txtptr]
        jsr is_alpha
        bcs sg_named            ; a letter -> a named SUB, not a line number
        jsr eval
        jsr acc_to_int
        rep #$20
        .al
        lda acc
        sta tmpw
        sep #$20
        .as
        jsr find_line
        bcs sg_ok
        lda #ERR_LINE
        jmp error
sg_named:
        jsr find_sub
        bcs sg_ok               ; tmpptr := the SUB's line record
        lda #ERR_LINE           ; no such SUB -> ?UNDEF'D STATEMENT
        jmp error
sg_ok:
        lda tmpptr
        sta linptr
        lda tmpptr+1
        sta linptr+1
        lda #1
        sta jumped
        rts

; ----------------------------------------------------------------------
; SUB <name> - a named-subroutine label.  Executing it is a no-op: it just
; consumes its own name so the rest of the line runs normally, exactly like
; falling through a line number.  GOSUB/GOTO <name> jump here via find_sub.
; ----------------------------------------------------------------------
st_sub:
        jsr skip_spaces
        lda [txtptr]
        jsr is_alpha
        bcc ssub_bad            ; a name must start with a letter
        jsr next_ch
ssub_lp:
        lda [txtptr]
        jsr is_alnum
        bcc ssub_done
        jsr next_ch
        bra ssub_lp
ssub_done:
        rts
ssub_bad:
        lda #ERR_SYN
        jmp error

; ----------------------------------------------------------------------
; find_sub - resolve a named subroutine.  The caller's identifier is at
; txtptr.  Copies it (upcased) into subnm/subnl, then scans each program
; line's first statement for "SUB <that name>".  Carry set = found, with
; tmpptr at the matching line record; carry clear = not found.  Freely
; clobbers txtptr - the caller either jumps (txtptr is reloaded) or errors.
; ----------------------------------------------------------------------
find_sub:
        ldy #0
fs_cpy:
        lda [txtptr],y
        jsr is_alnum
        bcc fs_cpd
        cpy #SUBNMAX
        bcs fs_cpd
        jsr upcase
        sta subnm,y
        iny
        bra fs_cpy
fs_cpd:
        sty subnl

        rep #$20
        .al
        lda #PROG_BASE
        sta linscan
        sep #$20
        .as
        lda #SR_BANK
        sta linscan+2
fs_line:
        lda [linscan]
        beq fs_none             ; end of program
        rep #$20
        .al
        lda linscan
        clc
        adc #3                  ; skip the [len][lineno] header
        sta txtptr
        sep #$20
        .as
        lda linscan+2
        sta txtptr+2

        jsr skip_spaces
        ldx #KIDX_SUB
        jsr match_keyword
        bcc fs_next             ; first statement is not SUB
        lda [txtptr]
        jsr is_alnum
        bcs fs_next             ; "SUBxxx" - not a SUB statement
        jsr skip_spaces
        jsr subname_eq
        bcs fs_found
fs_next:
        lda [linscan]
        rep #$20
        .al
        and #$00FF
        clc
        adc linscan
        sta linscan
        sep #$20
        .as
        bra fs_line
fs_found:
        rep #$20
        .al
        lda linscan
        sta tmpptr
        sep #$20
        .as
        lda linscan+2
        sta tmpptr+2
        sec
        rts
fs_none:
        clc
        rts

; subname_eq - carry set if the identifier at txtptr equals subnm/subnl
; exactly (same length: the character after it must not be alphanumeric).
subname_eq:
        ldy #0
sne_lp:
        cpy subnl
        bcs sne_end
        lda [txtptr],y
        jsr is_alnum
        bcc sne_no              ; SUB's name is shorter
        jsr upcase
        cmp subnm,y
        bne sne_no
        iny
        bra sne_lp
sne_end:
        lda [txtptr],y
        jsr is_alnum
        bcs sne_no              ; SUB's name is longer (FOO vs FOOBAR)
        sec
        rts
sne_no:
        clc
        rts

; ----------------------------------------------------------------------
st_gosub:
        lda gossp
        cmp #GOSDEPTH
        bcc sgs_ok
        lda #ERR_DEEP
        jmp error
sgs_ok:
        ; push the CURRENT line pointer; RETURN resumes on the line after
        lda gossp
        asl
        asl
        tax
        lda linptr
        sta gosstk,x
        lda linptr+1
        sta gosstk+1,x
        inc gossp
        jmp st_goto

st_return:
        lda gossp
        bne sr_ok
        lda #ERR_RET
        jmp error
sr_ok:
        dec gossp
        lda gossp
        asl
        asl
        tax
        lda gosstk,x
        sta linptr
        lda gosstk+1,x
        sta linptr+1
        ; resume on the line FOLLOWING the GOSUB
        lda [linptr]
        jsr adv_lin_by_a
        lda #1
        sta jumped
        rts

; ----------------------------------------------------------------------
st_if:
        jsr eval
        lda facexp              ; nonzero exponent -> true
        bne si_true

        ; false: skip the rest of the line
si_false:
        lda [txtptr]
        beq si_done
        jsr next_ch
        bra si_false
si_done:
        rts

si_true:
        jsr skip_spaces
        ldx #KIDX_THEN
        jsr match_keyword
        bcs si_then
        lda #ERR_SYN
        jmp error
si_then:
        jsr skip_spaces
        lda [txtptr]
        jsr is_digit
        bcs si_line
        rts                     ; THEN <statement>: just carry on
si_line:
        jmp st_goto

; ----------------------------------------------------------------------
st_for:
        lda forsp
        cmp #FORDEPTH
        bcc sf_ok
        lda #ERR_DEEP
        jmp error
sf_ok:
        lda forsp
        jsr for_slot            ; X = frame slot for the new frame
        phx
        jsr skip_spaces
        jsr get_var             ; loop variable -> varoff
        plx
        phx
        rep #$20
        .al
        lda varoff
        sta forstk_var,x
        sep #$20
        .as
        jsr skip_spaces
        lda [txtptr]
        cmp #'='
        beq sf_eq
        lda #ERR_SYN
        jmp error
sf_eq:
        jsr next_ch
        jsr eval                ; initial value -> FAC
        plx
        phx
        rep #$20
        .al
        lda forstk_var,x
        sta varoff
        sep #$20
        .as
        jsr set_varptr
        jsr var_store
        jsr skip_spaces
        ldx #KIDX_TO
        jsr match_keyword
        bcs sf_to
        lda #ERR_SYN
        jmp error
sf_to:
        jsr eval                ; limit -> FAC
        plx
        phx
        jsr store_fac_lim
        jsr skip_spaces
        ldx #KIDX_STEP
        jsr match_keyword
        bcs sf_step
        jsr fac_set_one         ; default step 1.0
        bra sf_stp
sf_step:
        jsr eval                ; step -> FAC
sf_stp:
        plx
        jsr store_fac_stp
        lda forsp
        jsr for_slot
        rep #$20
        .al
        lda txtptr
        sta forstk_txt,x
        sep #$20
        .as
        lda txtptr+2
        sta forstk_bnk,x
        rep #$20
        .al
        lda linptr
        sta forstk_lin,x
        sep #$20
        .as
        inc forsp
        rts

for_slot:
        asl
        asl
        asl
        asl
        asl                     ; 32 bytes per frame
        tax
        rts

store_fac_lim:
        lda facexp
        sta forstk_lim,x
        lda facm
        sta forstk_lim+1,x
        lda facm+1
        sta forstk_lim+2,x
        lda facm+2
        sta forstk_lim+3,x
        lda facm+3
        sta forstk_lim+4,x
        lda facsgn
        sta forstk_lim+5,x
        rts
store_fac_stp:
        lda facexp
        sta forstk_stp,x
        lda facm
        sta forstk_stp+1,x
        lda facm+1
        sta forstk_stp+2,x
        lda facm+2
        sta forstk_stp+3,x
        lda facm+3
        sta forstk_stp+4,x
        lda facsgn
        sta forstk_stp+5,x
        rts
load_lim_arg:
        lda forstk_lim,x
        sta argexp
        lda forstk_lim+1,x
        sta argm
        lda forstk_lim+2,x
        sta argm+1
        lda forstk_lim+3,x
        sta argm+2
        lda forstk_lim+4,x
        sta argm+3
        lda forstk_lim+5,x
        sta argsgn
        rts
load_stp_arg:
        lda forstk_stp,x
        sta argexp
        lda forstk_stp+1,x
        sta argm
        lda forstk_stp+2,x
        sta argm+1
        lda forstk_stp+3,x
        sta argm+2
        lda forstk_stp+4,x
        sta argm+3
        lda forstk_stp+5,x
        sta argsgn
        rts
fac_set_one:
        lda #FEXP_ONE
        sta facexp
        lda #0
        sta facsgn
        rep #$20
        .al
        lda #0
        sta facm
        lda #$8000
        sta facm+2
        sep #$20
        .as
        rts

st_next:
        lda forsp
        bne sn_ok
        lda #ERR_NEXT
        jmp error
sn_ok:
        jsr skip_spaces
sn_name:
        lda [txtptr]
        jsr is_alnum
        bcc sn_suffix
        jsr next_ch
        bra sn_name
sn_suffix:
        lda [txtptr]
        cmp #'%'
        beq sn_eatsuf
        cmp #'$'
        bne sn_load
sn_eatsuf:
        jsr next_ch
sn_load:
        lda forsp
        dec a
        jsr for_slot            ; X = top frame
        rep #$20
        .al
        lda forstk_var,x
        sta varoff
        sep #$20
        .as
        jsr set_varptr
        jsr var_load            ; FAC = loop variable
        lda forsp
        dec a
        jsr for_slot
        jsr load_stp_arg        ; ARG = step
        jsr fadd
        jsr var_store
        lda forsp
        dec a
        jsr for_slot
        lda forstk_stp+5,x      ; step sign
        and #$80
        sta signf
        jsr load_lim_arg        ; ARG = limit
        jsr fcmp
        sta divcnt
        lda signf
        bne sn_neg
        lda divcnt              ; positive step: continue while value <= limit
        beq sn_again
        bmi sn_again
        bra sn_finish
sn_neg:
        lda divcnt              ; negative step: continue while value >= limit
        beq sn_again
        bmi sn_finish
        bra sn_again
sn_again:
        lda forsp
        dec a
        jsr for_slot
        rep #$20
        .al
        lda forstk_txt,x
        sta txtptr
        lda forstk_lin,x
        sta linptr
        sep #$20
        .as
        lda forstk_bnk,x
        sta txtptr+2
        rts
sn_finish:
        dec forsp
        rts

; ----------------------------------------------------------------------
; check_direct - some statements are meaningless typed at the prompt; they
; are only legal inside a running program.
check_direct:
        lda running
        bne cd_ok
        lda #ERR_DIRECT
        jmp error
cd_ok:
        rts

st_input:
        lda [txtptr]
        cmp #'#'
        bne st_input_kbd
        jsr next_ch
        jmp st_inputf           ; INPUT# <lf>,<var>... - read from a file
st_input_kbd:
        jsr check_direct
        lda #'?'
        jsr kout
        lda #32
        jsr kout
        jsr save_txt
        jsr read_line
        ldy #0
        jsr skip_spaces_buf
        jsr parse_num_buf       ; -> acc
        jsr rest_txt
        jsr skip_spaces
        jsr get_var
        jsr var_store
        rts

; ----------------------------------------------------------------------
st_poke:
;	POKE <bank>,<addr>,<value> - three arguments, always.
;
;	There was briefly a two argument form that took the bank from a 24-bit
;	constant.  It was removed because the bank was not part of the value:
;	it was a side effect of parsing a literal, so POKE $20100+0,65 parsed
;	the literal (bank $02), then evaluated the right hand side, which reset
;	the bank to 0, and the write landed in bank $00.  Silently, and
;	depending on which operand was written first.  On a machine where the
;	whole point is testing SuperRAM, a poke that quietly goes to the wrong
;	bank is indistinguishable from the fault being looked for.
;
        jsr eval                ; <bank>
        jsr acc_to_int
        lda acc
        sta pokebnk

        jsr pk_comma
        jsr eval                ; <addr>
        jsr acc_to_int
        rep #$20
        .al
        lda acc
        sta tmpptr
        sep #$20
        .as
        lda pokebnk
        sta tmpptr+2

        jsr pk_comma
        jsr eval                ; <value>
        jsr acc_to_int
        lda acc
        sta [tmpptr]
        rts

;	pk_comma - require a comma, or it is a syntax error.
pk_comma:
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        beq pk_c_ok
        lda #ERR_SYN
        jmp error
pk_c_ok:
        jmp next_ch

; ----------------------------------------------------------------------
;
;st_sys: CALL MACHINE CODE
;
;	SYS <bank>,<addr>[,<a>[,<x>[,<y>]]]
;
;	    SYS 4,8192,1,0,0     call $04:2000 with A=1, X=0, Y=0
;	    SYS 0,$C000          call $00:C000 with A, X and Y all zero
;
;	Any of the three register values may be omitted and defaults to zero.
;
;	THE TARGET MUST END IN RTL, NOT RTS.  Naming a bank means the call has
;	to be a long one, and a long call pushes a three byte return address.
;	An RTS would pop only two of them and return into the TARGET's bank at
;	whatever address the low two bytes happen to form - which on a good day
;	crashes and on a bad day runs something.  This is the one place where
;	the 24-bit reach of SYS costs the caller a different convention, and it
;	is not something the interpreter can check for.
;
;	The call is made through a JSL whose operand is patched in place just
;	before it executes.  The alternative - synthesising a long return on
;	the stack and using RTL - is the same number of instructions and much
;	harder to read.
;
;	DP is dropped to 0 and restored afterwards, because called code has
;	every reason to expect a zero direct page and no reason to know about
;	the interpreter's.
;
st_sys:
        jsr eval                ; <bank>
        jsr acc_to_int
        lda acc
        sta sysbnk

        jsr pk_comma
        jsr eval                ; <addr>
        jsr acc_to_int
        rep #$20
        .al
        lda acc
        sta sysadr
        sep #$20
        .as

        lda #0                  ; the three optional registers default to 0
        sta sysa
        sta sysx
        sta sysy

        jsr sys_optarg
        bcc sys_go
        lda acc
        sta sysa
        jsr sys_optarg
        bcc sys_go
        lda acc
        sta sysx
        jsr sys_optarg
        bcc sys_go
        lda acc
        sta sysy

sys_go:
        lda sysadr
        sta sys_call+1
        lda sysadr+1
        sta sys_call+2
        lda sysbnk
        sta sys_call+3

        rep #$20
        .al
        lda #0
        tcd                     ; called code expects a zero direct page
        sep #$20
        .as

        lda sysa
        ldx sysx
        ldy sysy
sys_call:
        jsl $000000             ; operand patched immediately above

        rep #$20
        .al
        lda #DPBASE
        tcd
        sep #$20
        .as
        rts

;	sys_optarg - if a comma follows, consume it and evaluate the next
;	argument, returning carry set.  Carry clear means the list ended.
sys_optarg:
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        beq soa_yes
        clc
        rts
soa_yes:
        jsr next_ch
        jsr eval
        jsr acc_to_int
        sec
        rts

; ----------------------------------------------------------------------
;
;LOAD AND SAVE
;
;	LOAD "<name>"[,<device>]
;	SAVE "<name>"[,<device>]      device defaults to 8
;
;	KERNAL LOAD and SAVE cannot be used here: both take a 16-bit address
;	and work within a single bank, and the program text is in bank $02.
;	So these go through OPEN/CHRIN/CHROUT a byte at a time, exactly as the
;	monitor's import and export do, and for the same reason.
;
;	The stored form is the in-memory form - a run of
;	[len][lineno][source][0] records ending in a zero length byte - with a
;	two byte PRG header in front so the file is well formed on disk.  That
;	also means a program saved here is NOT loadable by the machine's own
;	BASIC: this is BASIC816's format, not Commodore's.
;
;	A failed load empties the program area rather than leaving it holding
;	whatever arrived before the failure.  A half-read program that still
;	LISTs is worse than no program at all.
;
st_load:
        jsr get_fname
        jsr prog_new

        lda #0
        jsr kfopen
        bcs sl_io
        jsr kchkin
        bcs sl_io

        jsr kfin                ; discard the two byte PRG header
        jsr kfin
        jsr kreadst
        bne sl_io

        rep #$20
        .al
        lda #PROG_BASE
        sta tmpptr
        sep #$20
        .as
        lda #SR_BANK
        sta tmpptr+2

sl_loop:
        jsr kfin
        sta tokbuf
        jsr kreadst
        bne sl_last
        lda tokbuf
        sta [tmpptr]
        jsr inc_tmpptr
        bra sl_loop

;	The byte arriving with the end of file status is still data.
sl_last:
        pha
        lda tokbuf
        sta [tmpptr]
        jsr inc_tmpptr
        pla
        and #$40                ; a clean end of file?
        beq sl_io

        jsr kclrchn
        jsr kfclose
        rts

sl_io:
        jsr kclrchn
        jsr kfclose
        jsr prog_new
        lda #ERR_IO
        jmp error

st_save:
        jsr get_fname

        lda #1                  ; secondary 1: write a PRG
        jsr kfopen
        bcs sv_io
        jsr kchkout
        bcs sv_io

        lda #0                  ; PRG header.  The address is meaningless
        jsr kfout               ; for this format, but the file should
        lda #0                  ; still look like a PRG to the drive.
        jsr kfout

        rep #$20
        .al
        lda #PROG_BASE
        sta tmpptr
        sep #$20
        .as
        lda #SR_BANK
        sta tmpptr+2

sv_loop:
        lda [tmpptr]
        sta tokbuf
        jsr kfout
        jsr kreadst
        bne sv_io
        lda tokbuf
        beq sv_done             ; the zero length byte ends the program
        jsr inc_tmpptr
        bra sv_loop

sv_done:
        jsr kclrchn
        jsr kfclose
        rts

sv_io:
        jsr kclrchn
        jsr kfclose
        lda #ERR_IO
        jmp error

inc_tmpptr:
        rep #$20
        .al
        inc tmpptr
        sep #$20
        .as
        rts

;	get_fname - "<name>"[,<device>] into fnbuf/fnlen/fdev.
;
get_fname:
        lda #8                  ; the usual drive
        sta fdev
        jsr get_fname_only
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        bne gf_done
        jsr next_ch
        jsr eval
        jsr acc_to_int
        lda acc
        sta fdev
gf_done:
        rts

;	get_fname_only - just the quoted "<name>" into fnbuf/fnlen; leaves
;	txtptr past the closing quote.  Shared by LOAD/SAVE and BLOAD/BSAVE.
get_fname_only:
        jsr skip_spaces
        lda [txtptr]
        cmp #'"'
        beq gfo_open
        lda #ERR_SYN
        jmp error
gfo_open:
        jsr next_ch
        ldx #0
gfo_lp:
        lda [txtptr]
        beq gfo_bad             ; line ended before the closing quote
        cmp #'"'
        beq gfo_end
        cpx #FNMAX
        bcs gfo_bad
        sta fnbuf,x
        inx
        jsr next_ch
        bra gfo_lp
gfo_bad:
        lda #ERR_SYN
        jmp error
gfo_end:
        cpx #0
        beq gfo_bad
        stx fnlen
        jmp next_ch

; ----------------------------------------------------------------------
; BLOAD / BSAVE - binary block transfer to or from any SuperRAM bank.
; C128 syntax, with B naming the SuperRAM bank instead of only 0/1:
;
;   BLOAD "name" [,U<unit>] [,B<bank>] [,P<addr>]
;   BSAVE "name" [,U<unit>] [,B<bank>] ,P<start> TO P<end>
;
; BLOAD honours the file's two-byte load address unless P overrides it.
; BSAVE writes that same two-byte header, then bytes [start, end) - end is
; exclusive, exactly like the C128.  There is no guard on the bank: aiming
; at $02 (interpreter), $03 (program) or $04 (variables) is allowed, which
; is both the danger and the point.
; ----------------------------------------------------------------------

; bx_params - parse the shared filename and clause list into fnbuf/fnlen,
; fdev, bxbank, bxaddr, bxend and bxflag.
bx_params:
        lda #8
        sta fdev
        lda #0
        sta bxbank
        sta bxflag
        jsr get_fname_only
bxp_loop:
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        bne bxp_to              ; no comma: maybe a trailing TO clause
        jsr next_ch
        jsr skip_spaces
        lda [txtptr]
        jsr upcase
        cmp #'U'
        beq bxp_u
        cmp #'B'
        beq bxp_b
        cmp #'P'
        beq bxp_p
        cmp #'D'
        beq bxp_d
        jsr bxp_dev             ; a bare number after the comma is the device
        jmp bxp_loop
bxp_u:
        jsr next_ch
        jsr bxp_dev
        jmp bxp_loop
bxp_d:
        jsr next_ch             ; drive: accepted for C128 familiarity, ignored
        jsr bxp_val
        jmp bxp_loop
bxp_b:
        jsr next_ch
        jsr bxp_val
        lda acc
        sta bxbank
        jmp bxp_loop
bxp_p:
        jsr next_ch
        jsr bxp_val
        rep #$20
        .al
        lda acc
        sta bxaddr
        sep #$20
        .as
        lda bxflag
        ora #1
        sta bxflag
        jmp bxp_loop
bxp_to:
        ldx #KIDX_TO
        jsr match_keyword
        bcc bxp_done
        jsr skip_spaces
        lda [txtptr]
        jsr upcase
        cmp #'P'
        bne bxp_toval
        jsr next_ch             ; optional leading P on the end address
bxp_toval:
        jsr bxp_val
        rep #$20
        .al
        lda acc
        sta bxend
        sep #$20
        .as
        lda bxflag
        ora #2
        sta bxflag
        jmp bxp_loop
bxp_done:
        rts

; bxp_val - evaluate a numeric clause value into acc.
bxp_val:
        jsr skip_spaces
        jsr eval
        jsr acc_to_int
        rts

; bxp_dev - evaluate a clause value and use it as the device number.
bxp_dev:
        jsr bxp_val
        lda acc
        sta fdev
        rts

st_bload:
        jsr bx_params

        lda #0                  ; secondary 0: honour the file's load address
        jsr kfopen
        bcs bl_io
        jsr kchkin
        bcs bl_io

        jsr kfin                ; the two-byte PRG load address
        sta tmpw
        jsr kfin
        sta tmpw+1
        jsr kreadst
        bne bl_io

        lda bxflag
        and #1
        beq bl_hdr              ; no P: load at the file's own address
        rep #$20
        .al
        lda bxaddr
        bra bl_setptr
bl_hdr:
        rep #$20
        .al
        lda tmpw
bl_setptr:
        sta tmpptr
        sep #$20
        .as
        lda bxbank
        sta tmpptr+2

bl_loop:
        jsr kfin
        sta tokbuf
        jsr kreadst
        bne bl_last
        lda tokbuf
        sta [tmpptr]
        jsr inc_tmpptr
        bra bl_loop
bl_last:
        pha                     ; the byte arriving with EOF is still data
        lda tokbuf
        sta [tmpptr]
        jsr inc_tmpptr
        pla
        and #$40                ; a clean end of file?
        beq bl_io
        jsr kclrchn
        jsr kfclose
        rts
bl_io:
        jsr kclrchn
        jsr kfclose
        lda #ERR_IO
        jmp error

st_bsave:
        jsr bx_params
        lda bxflag
        and #1
        beq bs_syn              ; BSAVE needs both a start (P) ...
        lda bxflag
        and #2
        beq bs_syn              ; ... and an end (TO)

        lda #1                  ; secondary 1: write a PRG
        jsr kfopen
        bcs bs_io
        jsr kchkout
        bcs bs_io

        lda bxaddr              ; two-byte header = the start address
        jsr kfout
        lda bxaddr+1
        jsr kfout

        rep #$20
        .al
        lda bxaddr
        sta tmpptr
        sep #$20
        .as
        lda bxbank
        sta tmpptr+2
bs_loop:
        rep #$20
        .al
        lda tmpptr
        cmp bxend
        sep #$20
        .as
        bcs bs_done             ; addr >= end: [start, end) is exclusive
        lda [tmpptr]
        jsr kfout
        jsr kreadst
        bne bs_io
        jsr inc_tmpptr
        bra bs_loop
bs_done:
        jsr kclrchn
        jsr kfclose
        rts
bs_io:
        jsr kclrchn
        jsr kfclose
        lda #ERR_IO
        jmp error
bs_syn:
        lda #ERR_SYN
        jmp error

; ----------------------------------------------------------------------
st_end:
        lda #0
        sta running
        lda #1
        sta stopped
        rts

st_rem:
        lda [txtptr]
        beq sre_done
        jsr next_ch
        bra st_rem
sre_done:
        rts

st_list:
        jmp do_list

st_run:
        jmp do_run

st_new:
        jmp prog_new

; CLR - clear variables, arrays and strings and reset the FOR/GOSUB stacks,
; but keep the program.
st_clr:
        jsr clr_vars
        lda #0
        sta forsp
        sta gossp
        rts

; GET <var> - read one key without waiting.  A string variable receives the
; key (or "" when none is pressed); a numeric variable receives its digit
; value (0 when none is pressed or the key is not a digit).  Program-only.
st_get:
        jsr skip_spaces
        lda [txtptr]
        cmp #'#'
        beq sget_file           ; GET# <lf>,<var> - read from a file
        jsr check_direct
        jsr get_lvalue          ; select the target
        jsr kgetin              ; A = key, 0 if none waiting
        jmp get_assign
sget_file:
        jsr next_ch
        jmp st_getf

; get_assign - assign the byte in A to the current variable, GET-style: a
; string target gets a one-character string ("" for byte 0), a numeric target
; gets the digit value (0 for a non-digit byte).
get_assign:
        pha
        lda curtype
        cmp #2
        beq ga_str
        pla
        sec
        sbc #'0'
        cmp #10
        bcc ga_num
        lda #0
ga_num:
        rep #$20
        .al
        and #$00FF
        sta fintw
        sep #$20
        .as
        jsr int_to_acc
        jmp var_store
ga_str:
        pla
        beq ga_empty
        sta fbuf
        lda #1
        sta saclen
        rep #$20
        .al
        lda #fbuf
        sta sacptr
        sep #$20
        .as
        lda #INTERP_BANK        ; fbuf is BSS in the interpreter's bank, not 0
        sta sacptr+2
        jmp str_assign
ga_empty:
        lda #0
        sta saclen
        jmp str_assign

; ======================================================================
; File / device I/O: OPEN, CLOSE, PRINT#, INPUT#, GET#.  These wrap the
; KERNAL through the generalised kopen_g/kchkin_g/kchkout_g/kclose_g helpers
; and reuse the ordinary PRINT and DATA-parsing code for the actual bytes.
; ======================================================================

; OPEN <lf>[,<device>[,<secondary>[,<name>]]]
st_open:
        jsr eval
        jsr acc_to_int
        lda acc
        sta flfn
        lda #1                          ; defaults: device 1, secondary 0, no name
        sta fdev
        lda #0
        sta fsec
        sta fnlen
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        bne open_go
        jsr next_ch
        jsr eval
        jsr acc_to_int
        lda acc
        sta fdev
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        bne open_go
        jsr next_ch
        jsr eval
        jsr acc_to_int
        lda acc
        sta fsec
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        bne open_go
        jsr next_ch
        jsr eval_str                    ; the name is a string expression
        jsr name_from_sacc
open_go:
        jmp kopen_g

; CLOSE <lf>
st_close:
        jsr eval
        jsr acc_to_int
        lda acc
        sta flfn
        jmp kclose_g

; PRINT# <lf>[,<items>]
st_printf:
        jsr eval
        jsr acc_to_int
        lda acc
        sta flfn
        jsr kchkout_g
        bcc pf_ok
        lda #ERR_IO
        jmp error
pf_ok:
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        bne pf_go
        jsr next_ch
pf_go:
        jsr st_print_scr                ; print the items to the file
        jmp kclrchn

; INPUT# <lf>,<var>[,<var>...]
st_inputf:
        jsr eval
        jsr acc_to_int
        lda acc
        sta flfn
        jsr kchkin_g
        bcc if_ok
        lda #ERR_IO
        jmp error
if_ok:
        jsr g_comma
inf_loop:
        jsr get_lvalue
        lda curtype
        sta lvtype
        rep #$20
        .al
        lda varptr
        sta lvsave
        sep #$20
        .as
        lda varptr+2
        sta lvsave+2
        jsr inf_readassign
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        bne inf_done
        jsr next_ch
        bra inf_loop
inf_done:
        jmp kclrchn

; GET# <lf>,<var>
st_getf:
        jsr eval
        jsr acc_to_int
        lda acc
        sta flfn
        jsr g_comma
        jsr get_lvalue
        jsr kchkin_g
        bcc gf_ok
        lda #ERR_IO
        jmp error
gf_ok:
        jsr kfin
        pha
        jsr kclrchn
        pla
        jmp get_assign

; read_field - read from the current input file into linbuf up to a comma,
; carriage return, or end of file; zero-terminated.
read_field:
        ldx #0
rf_lp:
        jsr kfin
        cmp #13
        beq rf_end
        cmp #','
        beq rf_end
        cpx #MAXLINE
        bcs rf_status
        sta linbuf,x
        inx
rf_status:
        jsr kreadst
        bne rf_end                      ; EOF or error
        bra rf_lp
rf_end:
        lda #0
        sta linbuf,x
        rts

; inf_readassign - read one field into linbuf, then assign it to the lvalue
; (numeric parse or string) exactly as READ/DATA does.
inf_readassign:
        jsr read_field
        rep #$20
        .al
        lda txtptr
        sta rdsave
        lda #linbuf
        sta txtptr
        sep #$20
        .as
        lda txtptr+2
        sta rdsave+2
        lda #INTERP_BANK
        sta txtptr+2
        lda lvtype
        cmp #2
        beq ira_str
        jsr read_data_num
        bra ira_fin
ira_str:
        jsr read_data_str
ira_fin:
        rep #$20
        .al
        lda rdsave
        sta txtptr
        sep #$20
        .as
        lda rdsave+2
        sta txtptr+2
        jsr sl_restore
        lda lvtype
        cmp #2
        beq ira_sa
        jmp var_store
ira_sa:
        jmp str_assign

; SLOW / FAST - select the SuperCPU clock speed.  Writing $D07A forces the
; accelerator to 1 MHz; $D07B releases it back to full 20 MHz turbo.  The
; cartridge speed LED is driven by hardware from the same signal, so it
; goes dark in SLOW and lights in FAST with no extra work here.  Neither
; register is gated by the hardware-enable latch, so no unlock is needed.
st_slow:
        sep #$20                ; 8-bit store: a 16-bit one would also hit
        .as                     ; $D07B and cancel the request.  Long store
        sta @l $00d07a          ; because DBR is INTERP_BANK, not $00
        rts
st_fast:
        sep #$20
        .as
        sta @l $00d07b
        rts

; ======================================================================
; Expression evaluation
;
; Three levels, loosest first: comparison, then + -, then * / and the
; primaries.  The accumulator is 16-bit signed and lives in acc.  There is
; no bank component: PEEK and POKE take their bank as an explicit
; argument, so a bank is an ordinary value and never a property of an
; expression.
; ======================================================================
eval:
        jsr sniff_str
        bcc ev_num
        jmp eval_strcmp                 ; a string in a numeric context: compare
ev_num:
        jsr eval_add
ev_cmp:
        jsr skip_spaces
        lda [txtptr]
        cmp #'='
        beq ev_eq
        cmp #'<'
        beq ev_lt
        cmp #'>'
        beq ev_gt
        rts

ev_eq:
        jsr next_ch
        jsr ev_push_rhs
        jsr fcmp
        beq ev_t1
        jmp ev_false
ev_t1:  jmp ev_true

ev_lt:
        jsr next_ch
        lda [txtptr]
        cmp #'='
        beq ev_le
        cmp #'>'
        beq ev_ne
        jsr ev_push_rhs
        jsr fcmp
        bmi ev_true
        bra ev_false
ev_le:
        jsr next_ch
        jsr ev_push_rhs
        jsr fcmp
        bmi ev_true
        beq ev_true
        bra ev_false
ev_ne:
        jsr next_ch
        jsr ev_push_rhs
        jsr fcmp
        bne ev_true
        bra ev_false

ev_gt:
        jsr next_ch
        lda [txtptr]
        cmp #'='
        beq ev_ge
        jsr ev_push_rhs
        jsr fcmp
        beq ev_false
        bmi ev_false
        bra ev_true
ev_ge:
        jsr next_ch
        jsr ev_push_rhs
        jsr fcmp
        bmi ev_false
        bra ev_true

ev_push_rhs:
        jsr push_fac
        jsr eval_add
        jsr fac_to_arg
        jsr pop_fac
        rts

ev_true:
        lda #FEXP_ONE
        sta facexp              ; FAC = 1.0
        lda #0
        sta facsgn
        rep #$20
        .al
        lda #0
        sta facm
        lda #$8000
        sta facm+2
        sep #$20
        .as
        jmp ev_cmp
ev_false:
        jsr fac_zero
        jmp ev_cmp

; ----------------------------------------------------------------------
eval_add:
        jsr eval_mul
ea_loop:
        jsr skip_spaces
        lda [txtptr]
        cmp #'+'
        beq ea_add
        cmp #'-'
        beq ea_sub
        rts
ea_add:
        jsr next_ch
        jsr ea_rhs
        jsr fadd
        bra ea_loop
ea_sub:
        jsr next_ch
        jsr ea_rhs
        jsr fsub
        bra ea_loop

ea_rhs:
        jsr push_fac
        jsr eval_mul
        jsr fac_to_arg
        jsr pop_fac
        rts

; ----------------------------------------------------------------------
eval_mul:
        jsr eval_prim
em_loop:
        jsr skip_spaces
        lda [txtptr]
        cmp #'*'
        beq em_mul
        cmp #'/'
        beq em_div
        rts
em_mul:
        jsr next_ch
        jsr em_rhs
        jsr fmul
        bra em_loop
em_div:
        jsr next_ch
        jsr em_rhs
        jsr fdiv
        bra em_loop

em_rhs:
        jsr push_fac
        jsr eval_prim
        jsr fac_to_arg
        jsr pop_fac
        rts

; ----------------------------------------------------------------------
eval_prim:
        jsr skip_spaces
        lda [txtptr]

        cmp #'('
        bne ep_nop
        jmp ep_paren
ep_nop:
        cmp #'-'
        beq ep_n1
        cmp #'$'
        beq ep_h1
        cmp #'.'                ; a leading '.' starts a fraction (.5 == 0.5)
        beq ep_d1

        jsr is_digit
        bcs ep_d1
        bra ep_nodigit
ep_n1:  jmp ep_neg
ep_h1:  jmp ep_hex
ep_d1:  jmp ep_dec
ep_nodigit:

        ldx #KIDX_PEEK
        jsr match_keyword
        bcc ep_npk
        jmp ep_peek
ep_npk:
        ldx #KIDX_LEN
        jsr match_keyword
        bcs ep_len
        ldx #KIDX_ASC
        jsr match_keyword
        bcs ep_asc
        ldx #KIDX_VAL
        jsr match_keyword
        bcs ep_val
        ldx #KIDX_INSTR
        jsr match_keyword
        bcs ep_instr
        ldx #KIDX_DEC
        jsr match_keyword
        bcs ep_dec_fn
        ldx #KIDX_ABS
        jsr match_keyword
        bcs ep_abs
        ldx #KIDX_SGN
        jsr match_keyword
        bcs ep_sgn
        ldx #KIDX_INT
        jsr match_keyword
        bcs ep_int
        ldx #KIDX_SQR
        jsr match_keyword
        bcs ep_sqr
        ldx #KIDX_SIN
        jsr match_keyword
        bcs ep_sin
        ldx #KIDX_COS
        jsr match_keyword
        bcs ep_cos
        ldx #KIDX_TAN
        jsr match_keyword
        bcs ep_tan
        ldx #KIDX_ATN
        jsr match_keyword
        bcs ep_atn
        ldx #KIDX_LOG
        jsr match_keyword
        bcs ep_log
        ldx #KIDX_EXP
        jsr match_keyword
        bcs ep_exp
        ldx #KIDX_RND
        jsr match_keyword
        bcs ep_rnd
        ldx #KIDX_JOY
        jsr match_keyword
        bcs ep_joy

        jsr is_alpha
        bcs ep_var

        lda #ERR_SYN
        jmp error
ep_len:     jmp fn_len
ep_asc:     jmp fn_asc
ep_val:     jmp fn_val
ep_instr:   jmp fn_instr
ep_dec_fn:  jmp fn_dec
ep_abs:     jmp fn_abs
ep_sgn:     jmp fn_sgn
ep_int:     jmp fn_int
ep_sqr:     jmp fn_sqr
ep_sin:     jmp fn_sin
ep_cos:     jmp fn_cos
ep_tan:     jmp fn_tan
ep_atn:     jmp fn_atn
ep_log:     jmp fn_log
ep_exp:     jmp fn_exp
ep_rnd:     jmp fn_rnd
ep_joy:     jmp fn_joy

ep_paren:
        jsr next_ch
        jsr eval
        jsr skip_spaces
        lda [txtptr]
        cmp #')'
        beq ep_pclose
        lda #ERR_SYN
        jmp error
ep_pclose:
        jsr next_ch
        rts

ep_neg:
        jsr next_ch
        jsr eval_prim
        jsr facc_neg
        rts

ep_var:
        jsr get_lvalue
        lda curtype
        bne ev_load             ; ST and TI are floating-point reserved names
        lda curname
        cmp #'S'
        bne ev_ckti
        lda curname+1
        cmp #'T'
        bne ev_load
        jmp fn_st
ev_ckti:
        cmp #'T'
        bne ev_load
        lda curname+1
        cmp #'I'
        bne ev_load
        jmp fn_ti
ev_load:
        jmp var_load

ep_peek:
;	PEEK(<bank>,<addr>) - two arguments, always.  See st_poke for why the
;	one argument form is gone.
;
        jsr skip_spaces
        lda [txtptr]
        cmp #'('
        beq ep_pk_open
        lda #ERR_SYN
        jmp error
ep_pk_open:
        jsr next_ch
        jsr eval                ; <bank>
        jsr acc_to_int
        lda acc
        sta pokebnk

        jsr pk_comma
        jsr eval                ; <addr>
        jsr acc_to_int
        rep #$20
        .al
        lda acc
        sta tmpptr
        sep #$20
        .as
        lda pokebnk
        sta tmpptr+2

        jsr skip_spaces
        lda [txtptr]
        cmp #')'
        beq ep_pk_close
        lda #ERR_SYN
        jmp error
ep_pk_close:
        jsr next_ch
        lda [tmpptr]
        rep #$20
        .al
        and #$00FF
        sta fintw
        sep #$20
        .as
        jsr int_to_acc          ; the peeked byte, as a number
        rts

; ep_dec - parse a decimal number (optional fraction and E exponent) at
; txtptr into the FAC.
ep_dec:
        jsr fac_zero
ed_int:
        lda [txtptr]
        jsr is_digit
        bcc ed_dot
        pha
        jsr fac_x10
        pla
        jsr fac_add_digit
        jsr next_ch
        bra ed_int
ed_dot:
        lda #0
        sta divcnt              ; net power of ten to apply at the end
        lda [txtptr]
        cmp #'.'
        bne ed_e
        jsr next_ch
ed_fd:
        lda [txtptr]
        jsr is_digit
        bcc ed_e
        pha
        jsr fac_x10
        pla
        jsr fac_add_digit
        dec divcnt              ; each fraction digit is one power of ten down
        jsr next_ch
        bra ed_fd
ed_e:
        lda [txtptr]
        jsr upcase
        cmp #'E'
        bne ed_scale
        jsr next_ch
        jsr parse_exp           ; signed exponent -> A
        clc
        adc divcnt
        sta divcnt
ed_scale:
        lda divcnt
        beq ed_ret
        bmi ed_scdiv
ed_scmul:
        jsr fac_x10
        dec divcnt
        bne ed_scmul
        rts
ed_scdiv:
        jsr fac_div10
        inc divcnt
        bne ed_scdiv
        rts
ed_ret:
        rts

; parse_exp - parse an optionally-signed decimal exponent, returning the
; signed value in A (8-bit).
parse_exp:
        lda #0
        sta signf
        sta fintw
        lda [txtptr]
        cmp #'-'
        bne pe_pos
        lda #1
        sta signf
        jsr next_ch
        bra pe_lp
pe_pos:
        cmp #'+'
        bne pe_lp
        jsr next_ch
pe_lp:
        lda [txtptr]
        jsr is_digit
        bcc pex_done
        sec
        sbc #'0'
        pha
        lda fintw
        asl a
        sta tmpw
        asl a
        asl a
        clc
        adc tmpw
        sta fintw               ; *10 (low byte)
        pla
        clc
        adc fintw
        sta fintw
        jsr next_ch
        bra pe_lp
pex_done:
        lda signf
        beq pe_ret
        lda fintw
        eor #$FF
        inc a
        rts
pe_ret:
        lda fintw
        rts

; uint16_to_acc - FAC := fintw treated as an unsigned 16-bit value.
uint16_to_acc:
        lda #0
        sta facsgn
        rep #$20
        .al
        lda fintw
        bne u16_nz
        sep #$20
        .as
        jmp fac_zero
u16_nz:
        lda #0
        sta facm
        lda fintw
        sta facm+2
        sep #$20
        .as
        lda #$90
        sta facexp
        jmp normalize

; ep_hex - parse a $hex integer at txtptr into the FAC (unsigned 16-bit).
ep_hex:
        jsr next_ch
        rep #$20
        .al
        lda #0
        sta fintw
        sep #$20
        .as
eh_loop:
        lda [txtptr]
        jsr hex_digit
        bcc eh_done
        sta tmpw
        rep #$20
        .al
        asl fintw
        asl fintw
        asl fintw
        asl fintw
        lda tmpw
        and #$000F
        ora fintw
        sta fintw
        sep #$20
        .as
        jsr next_ch
        bra eh_loop
eh_done:
        jsr uint16_to_acc
        rts

; ======================================================================
; Binary floating point
;
; value = (-1)^sgn * (mantissa/2^32) * 2^(exp-$80), mantissa normalised so
; bit 31 is set.  exp = 0 is the value zero.  FAC is the accumulator, ARG
; the operand; every numeric operation goes through these routines.  Range
; is roughly +/-1.7e38 with about nine significant digits.
; ======================================================================

; fac_zero - FAC := 0
fac_zero:
        lda #0
        sta facexp
        sta facsgn
        rep #$20
        .al
        sta facm
        sta facm+2
        sep #$20
        .as
        rts

; facc_neg - flip the sign of a nonzero FAC
facc_neg:
        lda facexp
        beq fn_ret
        lda facsgn
        eor #$80
        sta facsgn
fn_ret:
        rts

; fac_to_arg / arg_to_fac - copy the whole 6-byte register
fac_to_arg:
        lda facexp
        sta argexp
        lda facsgn
        sta argsgn
        rep #$20
        .al
        lda facm
        sta argm
        lda facm+2
        sta argm+2
        sep #$20
        .as
        rts
arg_to_fac:
        lda argexp
        sta facexp
        lda argsgn
        sta facsgn
        rep #$20
        .al
        lda argm
        sta facm
        lda argm+2
        sta facm+2
        sep #$20
        .as
        rts

; push_fac / pop_fac - save and restore the 6-byte FAC on the stack.
push_fac:
        rep #$20
        .al
        pla                     ; lift our return address off the stack first
        sta facret
        lda facexp
        pha
        lda facm+1
        pha
        lda facm+3
        pha
        lda facret
        pha                     ; put the return address back on top
        sep #$20
        .as
        rts
pop_fac:
        rep #$20
        .al
        pla                     ; lift our return address off the stack first
        sta facret
        pla
        sta facm+3
        pla
        sta facm+1
        pla
        sta facexp
        lda facret
        pha                     ; put the return address back on top
        sep #$20
        .as
        rts

; arg_set_10 - ARG := 10.0
arg_set_10:
        lda #$84
        sta argexp
        lda #0
        sta argsgn
        rep #$20
        .al
        lda #0
        sta argm
        lda #$A000
        sta argm+2
        sep #$20
        .as
        rts

; fac_x10 / fac_div10 - multiply / divide FAC by ten.
fac_x10:
        jsr arg_set_10
        jmp fmul
fac_div10:
        jsr arg_set_10
        jmp fdiv

; fac_add_digit / fac_sub_digit - FAC +=/-= (A = decimal digit 0..9)
fac_add_digit:
        and #$0F
        sta fintw
        lda #0
        sta fintw+1
        jsr push_fac
        jsr int_to_acc          ; FAC = digit
        jsr fac_to_arg          ; ARG = digit
        jsr pop_fac
        jmp fadd
fac_sub_digit:
        and #$0F
        sta fintw
        lda #0
        sta fintw+1
        jsr push_fac
        jsr int_to_acc
        jsr fac_to_arg
        jsr pop_fac
        jmp fsub

; shr_facm_x / shr_argm_x - shift the mantissa right X bits
shr_facm_x:
        cpx #0
        beq sfx_ret
sfx_lp:
        rep #$20
        .al
        lsr facm+2
        ror facm
        sep #$20
        .as
        dex
        bne sfx_lp
sfx_ret:
        rts
shr_argm_x:
        cpx #0
        beq sax_ret
sax_lp:
        rep #$20
        .al
        lsr argm+2
        ror argm
        sep #$20
        .as
        dex
        bne sax_lp
sax_ret:
        rts

; normalize - shift FAC left until bit 31 is set, adjusting the exponent.
; A zero mantissa (or exponent underflow) makes the value zero.
normalize:
        rep #$20
        .al
        lda facm
        ora facm+2
        sep #$20
        .as
        bne nm_lp
        jmp fac_zero
nm_lp:
        lda facm+3
        bmi nm_ret
        rep #$20
        .al
        asl facm
        rol facm+2
        sep #$20
        .as
        dec facexp
        bne nm_lp
        jmp fac_zero
nm_ret:
        rts

; fadd - FAC := FAC + ARG
fadd:
        lda argexp
        bne fa_argnz
        rts
fa_argnz:
        lda facexp
        bne fa_both
        jmp arg_to_fac
fa_both:
        lda facexp
        sec
        sbc argexp
        beq fa_align
        bcs fa_shra                     ; facexp > argexp: shift ARG right
        lda argexp                      ; argexp > facexp: shift FAC right
        sec
        sbc facexp
        cmp #32
        bcc fa_shrf
        jmp arg_to_fac                  ; FAC negligible
fa_shrf:
        tax
        jsr shr_facm_x
        lda argexp
        sta facexp
        bra fa_align
fa_shra:
        cmp #32
        bcc fa_shra2
        rts                             ; ARG negligible
fa_shra2:
        tax
        jsr shr_argm_x
fa_align:
        lda facsgn
        eor argsgn
        bmi fa_diff
        rep #$20                        ; same sign: add mantissas
        .al
        lda facm
        clc
        adc argm
        sta facm
        lda facm+2
        adc argm+2
        sta facm+2
        sep #$20
        .as
        bcc fa_ret
        rep #$20                        ; overflow: shift right, exp++
        .al
        ror facm+2
        ror facm
        sep #$20
        .as
        inc facexp
fa_ret:
        rts
fa_diff:
        rep #$20                        ; different signs: subtract the smaller
        .al
        lda facm+2
        cmp argm+2
        bne fa_dcmp
        lda facm
        cmp argm
fa_dcmp:
        sep #$20
        .as
        bcs fa_fge
        rep #$20                        ; argm > facm: result = argm - facm
        .al
        lda argm
        sec
        sbc facm
        sta facm
        lda argm+2
        sbc facm+2
        sta facm+2
        sep #$20
        .as
        lda argsgn
        sta facsgn
        jmp normalize
fa_fge:
        rep #$20                        ; facm >= argm: result = facm - argm
        .al
        lda facm
        sec
        sbc argm
        sta facm
        lda facm+2
        sbc argm+2
        sta facm+2
        sep #$20
        .as
        jmp normalize

; fsub - FAC := FAC - ARG
fsub:
        lda argexp
        beq fs_ret                      ; subtracting zero
        lda argsgn
        eor #$80
        sta argsgn
        jsr fadd
fs_ret:
        rts

; fcmp - compare FAC against ARG.  A = 0 (equal), $FF (FAC<ARG), 1 (FAC>ARG),
; N and Z set to match (BEQ equal, BMI less, else greater).
fcmp:
        lda facexp
        bne fc_fnz
        lda argexp
        bne fc_fz_anz
        lda #0
        rts
fc_fz_anz:
        lda argsgn
        bmi fc_gt
        bra fc_lt
fc_fnz:
        lda argexp
        bne fc_bnz
        lda facsgn
        bmi fc_lt
        bra fc_gt
fc_bnz:
        lda facsgn
        eor argsgn
        bpl fc_same
        lda facsgn
        bmi fc_lt
        bra fc_gt
fc_same:
        lda facexp
        cmp argexp
        bne fc_dec
        rep #$20
        .al
        lda facm+2
        cmp argm+2
        bne fc_decm
        lda facm
        cmp argm
fc_decm:
        sep #$20
        .as
        beq fc_eq
fc_dec:
        bcs fc_ge
        lda facsgn
        bmi fc_gt
        bra fc_lt
fc_ge:
        lda facsgn
        bmi fc_lt
        bra fc_gt
fc_eq:
        lda #0
        rts
fc_lt:
        lda #$FF
        rts
fc_gt:
        lda #1
        rts

; fmul - FAC := FAC * ARG
fmul:
        lda facexp
        bne fm_fnz
        rts                             ; FAC zero -> zero
fm_fnz:
        lda argexp
        bne fm_go
        jmp fac_zero                    ; ARG zero -> zero
fm_go:
        lda facsgn
        eor argsgn
        sta facsgn
        lda facexp
        clc
        adc argexp
        sec
        sbc #$80
        sta facexp
        rep #$20                        ; MUL=argm, ACC=0 (mscr 64-bit), M=facm
        .al
        lda argm
        sta mscr
        lda argm+2
        sta mscr+2
        lda #0
        sta mscr+4
        sta mscr+6
        sep #$20
        .as
        ldx #32
fm_lp:
        lda mscr
        and #1
        beq fm_noadd
        rep #$20
        .al
        lda mscr+4
        clc
        adc facm
        sta mscr+4
        lda mscr+6
        adc facm+2
        sta mscr+6
        sep #$20
        .as
        bra fm_shr
fm_noadd:
        clc
fm_shr:
        rep #$20
        .al
        ror mscr+6
        ror mscr+4
        ror mscr+2
        ror mscr
        sep #$20
        .as
        dex
        bne fm_lp
        rep #$20                        ; result mantissa = top 32 bits
        .al
        lda mscr+4
        sta facm
        lda mscr+6
        sta facm+2
        sep #$20
        .as
        jmp normalize

; fdiv - FAC := FAC / ARG
fdiv:
        lda argexp
        bne fd_aok
        lda #ERR_DIV
        jmp error
fd_aok:
        lda facexp
        bne fd_go
        rts                             ; 0 / x -> 0
fd_go:
        lda facsgn
        eor argsgn
        sta facsgn
        lda facexp
        sec
        sbc argexp
        clc
        adc #$80
        sta facexp
        rep #$20                        ; R = facm, q = 0 (in mscr)
        .al
        lda facm
        sta mscr
        lda facm+2
        sta mscr+2
        lda #0
        sta mscr+4
        sta mscr+6
        sep #$20
        .as
        lda #0
        sta fsign                       ; leading (integer) quotient bit
        rep #$20                        ; leading bit: R >= argm ?
        .al
        lda mscr+2
        cmp argm+2
        bne fd_ld
        lda mscr
        cmp argm
fd_ld:
        sep #$20
        .as
        bcc fd_frac
        rep #$20
        .al
        lda mscr
        sec
        sbc argm
        sta mscr
        lda mscr+2
        sbc argm+2
        sta mscr+2
        sep #$20
        .as
        lda #1
        sta fsign
fd_frac:
        ldx #32
fd_lp:
        rep #$20
        .al
        asl mscr+4                      ; q <<= 1
        rol mscr+6
        asl mscr                        ; R <<= 1
        rol mscr+2
        sep #$20
        .as
        bcs fd_sub                      ; R overflowed 32 bits -> R >= argm
        rep #$20
        .al
        lda mscr+2
        cmp argm+2
        bne fd_c
        lda mscr
        cmp argm
fd_c:
        sep #$20
        .as
        bcc fd_next
fd_sub:
        rep #$20
        .al
        lda mscr
        sec
        sbc argm
        sta mscr
        lda mscr+2
        sbc argm+2
        sta mscr+2
        inc mscr+4                      ; q bit 0 = 1
        sep #$20
        .as
fd_next:
        dex
        bne fd_lp
        ; round to nearest: one more step gives the bit past the 32nd, and if
        ; it is set (2*remainder >= divisor) the quotient rounds up.
        rep #$20
        .al
        asl mscr
        rol mscr+2
        sep #$20
        .as
        bcs fd_rup
        rep #$20
        .al
        lda mscr+2
        cmp argm+2
        bne fd_rchk
        lda mscr
        cmp argm
fd_rchk:
        sep #$20
        .as
        bcc fd_round_done
fd_rup:
        rep #$20
        .al
        inc mscr+4
        bne fd_round_done2
        inc mscr+6
        bne fd_round_done2
        lda #$8000                      ; quotient carried out of 32 bits
        sta mscr+6
        sep #$20
        .as
        inc facexp
        jmp fd_round_done
fd_round_done2:
        sep #$20
        .as
fd_round_done:
        lda fsign
        beq fd_nolead
        rep #$20                        ; leadbit=1: mantissa = (q>>1)|bit31, exp++
        .al
        lsr mscr+6
        ror mscr+4
        lda mscr+4
        sta facm
        lda mscr+6
        ora #$8000
        sta facm+2
        sep #$20
        .as
        inc facexp
        jmp normalize
fd_nolead:
        rep #$20
        .al
        lda mscr+4
        sta facm
        lda mscr+6
        sta facm+2
        sep #$20
        .as
        jmp normalize

; int_to_acc - FAC := fintw (16-bit signed integer)
int_to_acc:
        lda #0
        sta facsgn
        rep #$20
        .al
        lda fintw
        bne it_nz
        sep #$20
        .as
        jmp fac_zero
it_nz:
        .al
        bpl it_pos
        eor #$FFFF
        inc a
        sta fintw
        sep #$20
        .as
        lda #$80
        sta facsgn
        rep #$20
        .al
it_pos:
        lda #0
        sta facm
        lda fintw
        sta facm+2
        sep #$20
        .as
        lda #$90
        sta facexp
        jmp normalize

; acc_to_int - acc := integer part of FAC (toward zero), 16-bit, in acc.
acc_to_int:
        lda facexp
        bne ai_nz
ai_zero:
        rep #$20
        .al
        lda #0
        sta acc
        sep #$20
        .as
        rts
ai_nz:
        cmp #$81
        bcc ai_zero                     ; |value| < 1
        lda #$A0
        sec
        sbc facexp                      ; shift = $A0 - exp
        cmp #33
        bcs ai_zero                     ; too big to hold; treat as 0
        tax
        rep #$20
        .al
        lda facm
        sta mscr
        lda facm+2
        sta mscr+2
        sep #$20
        .as
ai_shr:
        cpx #0
        beq ai_done
        rep #$20
        .al
        lsr mscr+2
        ror mscr
        sep #$20
        .as
        dex
        bra ai_shr
ai_done:
        rep #$20
        .al
        lda mscr
        sta acc
        sep #$20
        .as
        lda facsgn
        bpl ai_ret
        rep #$20
        .al
        lda #0
        sec
        sbc acc
        sta acc
        sep #$20
        .as
ai_ret:
        rts

; facc_trunc - truncate FAC toward zero to a whole number (for %-variables).
facc_trunc:
        lda facexp
        beq ft_ret                      ; already zero
        cmp #$81
        bcs ft_big
        jmp fac_zero                    ; |value| < 1 -> 0
ft_big:
        cmp #$A1
        bcs ft_ret                      ; >= 2^32: no fractional bits present
        lda #$A0
        sec
        sbc facexp                      ; number of low bits to clear
        tax
        rep #$20
        .al
        lda facm
        sta mscr
        lda facm+2
        sta mscr+2
        sep #$20
        .as
ft_shr:
        cpx #0
        beq ft_shrd
        rep #$20
        .al
        lsr mscr+2
        ror mscr
        sep #$20
        .as
        dex
        bra ft_shr
ft_shrd:
        lda #$A0
        sec
        sbc facexp
        tax
ft_shl:
        cpx #0
        beq ft_done
        rep #$20
        .al
        asl mscr
        rol mscr+2
        sep #$20
        .as
        dex
        bra ft_shl
ft_done:
        rep #$20
        .al
        lda mscr
        sta facm
        lda mscr+2
        sta facm+2
        sep #$20
        .as
ft_ret:
        rts

; ======================================================================
; Math functions.  Built on the 5-byte float engine above, whose format is
; the Commodore one exactly, so these give Commodore results.  Transcendental
; functions range-reduce, then sum a Taylor/atanh series term by term (each
; term made from the last by one multiply and one divide by a small integer),
; which needs no coefficient tables.  Accuracy is ~1e-9 (validated against
; libm in scratchpad/mathgen.py).  Constants are 5-byte packed floats, MSB
; first, sign in the top mantissa bit, implied leading 1.
; ======================================================================

; ---- constant loaders and 6-byte working-float temp moves.  All take the
; ---- source/destination address in X (low) and Y (high), bank INTERP_BANK.
fld_arg:                        ; ARG := packed 5-byte constant at X:Y
        stx cptr
        sty cptr+1
        lda #INTERP_BANK
        sta cptr+2
        ldy #0
        lda [cptr],y
        sta argexp
        ldy #1
        lda [cptr],y
        pha
        and #$80
        sta argsgn
        pla
        ora #$80                ; restore the implied leading 1
        sta argm+3
        ldy #2
        lda [cptr],y
        sta argm+2
        ldy #3
        lda [cptr],y
        sta argm+1
        ldy #4
        lda [cptr],y
        sta argm
        rts
fld_fac:                        ; FAC := packed 5-byte constant at X:Y
        stx cptr
        sty cptr+1
        lda #INTERP_BANK
        sta cptr+2
        ldy #0
        lda [cptr],y
        sta facexp
        ldy #1
        lda [cptr],y
        pha
        and #$80
        sta facsgn
        pla
        ora #$80
        sta facm+3
        ldy #2
        lda [cptr],y
        sta facm+2
        ldy #3
        lda [cptr],y
        sta facm+1
        ldy #4
        lda [cptr],y
        sta facm
        rts
fst6:                           ; store FAC (6-byte working form) to X:Y
        stx cptr
        sty cptr+1
        lda #INTERP_BANK
        sta cptr+2
        ldy #0
        lda facexp
        sta [cptr],y
        ldy #5
        lda facsgn
        sta [cptr],y
        rep #$20
        .al
        ldy #1
        lda facm
        sta [cptr],y
        ldy #3
        lda facm+2
        sta [cptr],y
        sep #$20
        .as
        rts
fld6:                           ; FAC := 6-byte working float at X:Y
        stx cptr
        sty cptr+1
        lda #INTERP_BANK
        sta cptr+2
        ldy #0
        lda [cptr],y
        sta facexp
        ldy #5
        lda [cptr],y
        sta facsgn
        rep #$20
        .al
        ldy #1
        lda [cptr],y
        sta facm
        ldy #3
        lda [cptr],y
        sta facm+2
        sep #$20
        .as
        rts
farg6:                          ; ARG := 6-byte working float at X:Y
        stx cptr
        sty cptr+1
        lda #INTERP_BANK
        sta cptr+2
        ldy #0
        lda [cptr],y
        sta argexp
        ldy #5
        lda [cptr],y
        sta argsgn
        rep #$20
        .al
        ldy #1
        lda [cptr],y
        sta argm
        ldy #3
        lda [cptr],y
        sta argm+2
        sep #$20
        .as
        rts

; fn_arg1 - the common ( <numeric expr> ) preamble; leaves the value in FAC.
fn_arg1:
        jsr func_open
        jsr eval
        jmp func_close

; ---- ABS / SGN / INT ----
fn_abs: jsr fn_arg1
fabs:
        lda #0
        sta facsgn
        rts

fn_sgn: jsr fn_arg1
fsgn:
        lda facexp
        beq fsgn_ret            ; SGN(0) = 0, FAC already zero
        lda facsgn
        pha
        ldx #<c_one
        ldy #>c_one
        jsr fld_fac             ; FAC = 1.0
        pla
        and #$80
        sta facsgn              ; carry the original sign
fsgn_ret:
        rts

fn_int: jsr fn_arg1
; fint - floor toward negative infinity (facc_trunc rounds toward zero).
fint:
        lda facexp
        beq fint_ret            ; zero
        cmp #$A1
        bcs fint_ret            ; >= 2^32: already integral
        lda facsgn
        bpl fint_pos            ; non-negative: truncation is the floor
        rep #$20
        .al
        lda facm                ; remember the mantissa before truncating
        sta mfsave
        lda facm+2
        sta mfsave+2
        sep #$20
        .as
        jsr facc_trunc
        rep #$20
        .al
        lda facm
        cmp mfsave
        bne fint_adj
        lda facm+2
        cmp mfsave+2
        bne fint_adj
        sep #$20
        .as
        rts                     ; was already integral
fint_adj:
        sep #$20
        .as
        ldx #<c_one             ; had a fraction: floor = trunc - 1
        ldy #>c_one
        jsr fld_arg
        jmp fsub
fint_pos:
        jmp facc_trunc
fint_ret:
        rts

; ---- SQR (Newton's iteration) ----
fn_sqr: jsr fn_arg1
fsqr:
        lda facexp
        beq fsqr_zero           ; SQR(0) = 0
        lda facsgn
        bmi fsqr_err            ; SQR(negative) -> illegal quantity
        ldx #<txval
        ldy #>txval
        jsr fst6                ; txval = x
        lda facexp              ; guess exponent = (e/2) rebiased, mantissa kept
        sec
        sbc #$80
        cmp #$80
        ror a                   ; arithmetic /2 (keeps sign)
        clc
        adc #$80
        sta facexp              ; FAC is now a rough sqrt guess
        lda #0
        sta mloop
fsqr_it:
        ldx #<tyval
        ldy #>tyval
        jsr fst6                ; tyval = y
        ldx #<txval
        ldy #>txval
        jsr fld6                ; FAC = x
        ldx #<tyval
        ldy #>tyval
        jsr farg6
        jsr fdiv                ; x / y
        ldx #<tyval
        ldy #>tyval
        jsr farg6
        jsr fadd                ; y + x/y
        ldx #<c_half
        ldy #>c_half
        jsr fld_arg
        jsr fmul                ; (y + x/y) / 2
        inc mloop
        lda mloop
        cmp #6
        bcc fsqr_it
        rts
fsqr_zero:
        jmp fac_zero
fsqr_err:
        lda #ERR_QTY
        jmp error

; ---- RND (xorshift32 -> [0,1)) ----
fn_rnd: jsr fn_arg1
frnd:
        lda facexp
        beq frnd_adv            ; RND(0): just advance
        lda facsgn
        bpl frnd_adv            ; RND(positive): advance
        rep #$20                ; RND(negative): reseed from the mantissa
        .al
        lda facm
        sta rndseed
        lda facm+2
        sta rndseed+2
        sep #$20
        .as
frnd_adv:
        jsr rnd_ensure
        jsr rnd_copy
        ldx #13
        jsr rnd_shl
        jsr rnd_xor             ; x ^= x << 13
        jsr rnd_copy
        ldx #17
        jsr rnd_shr
        jsr rnd_xor             ; x ^= x >> 17
        jsr rnd_copy
        ldx #5
        jsr rnd_shl
        jsr rnd_xor             ; x ^= x << 5
        rep #$20
        .al
        lda rndseed
        sta facm
        lda rndseed+2
        sta facm+2
        sep #$20
        .as
        lda #$80
        sta facexp              ; value = seed / 2^32  in [0,1)
        lda #0
        sta facsgn
        jmp normalize
rnd_ensure:
        rep #$20
        .al
        lda rndseed
        ora rndseed+2
        bne rnd_ens_ok
        lda #$2B41              ; a nonzero seed; xorshift never leaves nonzero
        sta rndseed
        lda #$1D87
        sta rndseed+2
rnd_ens_ok:
        sep #$20
        .as
        rts
rnd_copy:
        rep #$20
        .al
        lda rndseed
        sta rtmp
        lda rndseed+2
        sta rtmp+2
        sep #$20
        .as
        rts
rnd_xor:
        rep #$20
        .al
        lda rndseed
        eor rtmp
        sta rndseed
        lda rndseed+2
        eor rtmp+2
        sta rndseed+2
        sep #$20
        .as
        rts
rnd_shl:                        ; rtmp <<= X (32-bit)
        cpx #0
        beq rnd_shl_d
rnd_shl_lp:
        rep #$20
        .al
        asl rtmp
        rol rtmp+2
        sep #$20
        .as
        dex
        bne rnd_shl_lp
rnd_shl_d:
        rts
rnd_shr:                        ; rtmp >>= X (32-bit, logical)
        cpx #0
        beq rnd_shr_d
rnd_shr_lp:
        rep #$20
        .al
        lsr rtmp+2
        ror rtmp
        sep #$20
        .as
        dex
        bne rnd_shr_lp
rnd_shr_d:
        rts

; ---- EXP (e^x) ----
fn_exp: jsr fn_arg1
fexp:
        ldx #<c_invln2
        ldy #>c_invln2
        jsr fld_arg
        jsr fmul                ; t = x / ln2
        ldx #<tsav
        ldy #>tsav
        jsr fst6                ; tsav = t
        ldx #<c_half
        ldy #>c_half
        jsr fld_arg
        jsr fadd                ; t + 0.5
        jsr fint                ; n = floor(t + 0.5)
        ldx #<tnexp
        ldy #>tnexp
        jsr fst6                ; tnexp = n (float, for f = t - n)
        jsr acc_to_int
        lda acc
        sta mnexp               ; n as an integer, for the 2^n scaling
        ldx #<tsav
        ldy #>tsav
        jsr fld6                ; FAC = t
        ldx #<tnexp
        ldy #>tnexp
        jsr farg6
        jsr fsub                ; f = t - n  in [-0.5, 0.5]
        ldx #<c_ln2
        ldy #>c_ln2
        jsr fld_arg
        jsr fmul                ; u = f * ln2
        ldx #<tsav
        ldy #>tsav
        jsr fst6                ; tsav = u
        ldx #<c_one
        ldy #>c_one
        jsr fld_fac
        ldx #<tterm
        ldy #>tterm
        jsr fst6                ; term = 1
        ldx #<tsum
        ldy #>tsum
        jsr fst6                ; sum = 1
        lda #1
        sta mloop
fexp_lp:
        ldx #<tterm
        ldy #>tterm
        jsr fld6
        ldx #<tsav
        ldy #>tsav
        jsr farg6
        jsr fmul                ; term *= u
        ldx #<tterm
        ldy #>tterm
        jsr fst6
        rep #$20
        .al
        lda mloop
        and #$00FF
        sta fintw
        sep #$20
        .as
        jsr int_to_acc
        jsr fac_to_arg          ; ARG = k
        ldx #<tterm
        ldy #>tterm
        jsr fld6
        jsr fdiv                ; term /= k
        ldx #<tterm
        ldy #>tterm
        jsr fst6
        ldx #<tsum
        ldy #>tsum
        jsr farg6
        jsr fadd                ; sum += term
        ldx #<tsum
        ldy #>tsum
        jsr fst6
        inc mloop
        lda mloop
        cmp #10
        bcc fexp_lp
        ldx #<tsum
        ldy #>tsum
        jsr fld6                ; FAC = sum ~ 2^f
        lda facexp
        clc
        adc mnexp               ; scale by 2^n (n small; exponent add)
        sta facexp
        rts

; ---- LOG (natural log) ----
fn_log: jsr fn_arg1
flog:
        lda facexp
        bne flog_ok1
        jmp flog_err            ; LOG(0)
flog_ok1:
        lda facsgn
        bpl flog_ok2
        jmp flog_err            ; LOG(negative)
flog_ok2:
        lda facexp
        sec
        sbc #$80
        sta mnexp               ; e = exponent - 128 (mantissa is in [0.5,1))
        lda #$80
        sta facexp              ; FAC = m  (the mantissa, in [0.5,1))
        ldx #<c_sqrh
        ldy #>c_sqrh
        jsr fld_arg
        jsr fcmp                ; m vs sqrt(1/2)
        bpl flog_nod            ; m >= sqrt(1/2): no doubling
        inc facexp              ; m < sqrt(1/2): m *= 2, e -= 1
        dec mnexp
flog_nod:
        ldx #<tsav
        ldy #>tsav
        jsr fst6                ; tsav = m
        ldx #<c_one
        ldy #>c_one
        jsr fld_arg
        jsr fsub                ; m - 1
        ldx #<tnum
        ldy #>tnum
        jsr fst6                ; tnum = m - 1
        ldx #<tsav
        ldy #>tsav
        jsr fld6
        ldx #<c_one
        ldy #>c_one
        jsr fld_arg
        jsr fadd                ; m + 1
        jsr fac_to_arg          ; ARG = m + 1
        ldx #<tnum
        ldy #>tnum
        jsr fld6
        jsr fdiv                ; z = (m-1)/(m+1)
        ldx #<tz
        ldy #>tz
        jsr fst6                ; tz = z
        ldx #<tz
        ldy #>tz
        jsr farg6
        jsr fmul                ; z*z
        ldx #<tsq
        ldy #>tsq
        jsr fst6                ; tsq = z^2
        ldx #<tz
        ldy #>tz
        jsr fld6
        ldx #<tterm
        ldy #>tterm
        jsr fst6                ; p = z
        ldx #<tsum
        ldy #>tsum
        jsr fst6                ; sum = z
        lda #1
        sta mloop
flog_lp:
        ldx #<tterm
        ldy #>tterm
        jsr fld6
        ldx #<tsq
        ldy #>tsq
        jsr farg6
        jsr fmul                ; p *= z^2
        ldx #<tterm
        ldy #>tterm
        jsr fst6
        lda mloop               ; divisor = 2k + 1
        asl a
        clc
        adc #1
        rep #$20
        .al
        and #$00FF
        sta fintw
        sep #$20
        .as
        jsr int_to_acc
        jsr fac_to_arg
        ldx #<tterm
        ldy #>tterm
        jsr fld6
        jsr fdiv                ; p / (2k+1)
        ldx #<tsum
        ldy #>tsum
        jsr farg6
        jsr fadd                ; sum += p/(2k+1)
        ldx #<tsum
        ldy #>tsum
        jsr fst6
        inc mloop
        lda mloop
        cmp #8
        bcc flog_lp
        ldx #<tsum
        ldy #>tsum
        jsr fld6
        ldx #<c_two
        ldy #>c_two
        jsr fld_arg
        jsr fmul                ; ln(m) = 2 * sum
        ldx #<tsum
        ldy #>tsum
        jsr fst6                ; tsum = ln(m)
        lda mnexp               ; e -> float (sign-extended)
        sta fintw
        bpl flog_epos
        lda #$FF
        sta fintw+1
        bra flog_econv
flog_epos:
        lda #0
        sta fintw+1
flog_econv:
        jsr int_to_acc          ; FAC = e
        ldx #<c_ln2
        ldy #>c_ln2
        jsr fld_arg
        jsr fmul                ; e * ln2
        ldx #<tsum
        ldy #>tsum
        jsr farg6
        jsr fadd                ; ln(m) + e*ln2 = ln(x)
        rts
flog_err:
        lda #ERR_QTY
        jmp error

; ---- SIN / COS / TAN ----
fn_sin: jsr fn_arg1
fsin:
        ldx #<tsav              ; r = x - 2pi * floor(x/2pi + 0.5)
        ldy #>tsav
        jsr fst6                ; tsav = x
        ldx #<c_twopi
        ldy #>c_twopi
        jsr fld_arg
        jsr fdiv                ; x / 2pi
        ldx #<c_half
        ldy #>c_half
        jsr fld_arg
        jsr fadd
        jsr fint                ; n = floor(x/2pi + 0.5)
        ldx #<c_twopi
        ldy #>c_twopi
        jsr fld_arg
        jsr fmul                ; n * 2pi
        ldx #<taux
        ldy #>taux
        jsr fst6
        ldx #<tsav
        ldy #>tsav
        jsr fld6                ; FAC = x
        ldx #<taux
        ldy #>taux
        jsr farg6
        jsr fsub                ; r in [-pi, pi]
        lda facsgn
        sta msgn                ; sin is odd: remember the sign, work on |r|
        jsr fabs
        ldx #<tsav
        ldy #>tsav
        jsr fst6                ; tsav = |r| in [0, pi]
        ldx #<c_halfpi
        ldy #>c_halfpi
        jsr fld_arg
        jsr fcmp                ; |r| vs pi/2
        bmi fsin_ser
        beq fsin_ser
        ldx #<c_pi              ; |r| > pi/2: reflect r = pi - r
        ldy #>c_pi
        jsr fld_fac
        ldx #<tsav
        ldy #>tsav
        jsr farg6
        jsr fsub
        ldx #<tsav
        ldy #>tsav
        jsr fst6                ; tsav = reduced r in [0, pi/2]
fsin_ser:
        ldx #<tsav              ; term = r ; sum = r ; tsq = -r^2
        ldy #>tsav
        jsr fld6
        ldx #<tterm
        ldy #>tterm
        jsr fst6
        ldx #<tsum
        ldy #>tsum
        jsr fst6
        ldx #<tsav
        ldy #>tsav
        jsr fld6
        ldx #<tsav
        ldy #>tsav
        jsr farg6
        jsr fmul                ; r^2
        jsr facc_neg            ; -r^2
        ldx #<tsq
        ldy #>tsq
        jsr fst6
        lda #0
        sta mloop
fsin_lp:
        ldx #<tterm
        ldy #>tterm
        jsr fld6
        ldx #<tsq
        ldy #>tsq
        jsr farg6
        jsr fmul                ; term *= -r^2
        ldx #<tterm
        ldy #>tterm
        jsr fst6
        lda mloop               ; divisor from the table: (2k)(2k+1)
        asl a
        tax
        rep #$20
        .al
        lda sin_den,x
        sta fintw
        sep #$20
        .as
        jsr int_to_acc
        jsr fac_to_arg
        ldx #<tterm
        ldy #>tterm
        jsr fld6
        jsr fdiv                ; term /= (2k)(2k+1)
        ldx #<tterm
        ldy #>tterm
        jsr fst6
        ldx #<tsum
        ldy #>tsum
        jsr farg6
        jsr fadd                ; sum += term
        ldx #<tsum
        ldy #>tsum
        jsr fst6
        inc mloop
        lda mloop
        cmp #7
        bcc fsin_lp
        ldx #<tsum
        ldy #>tsum
        jsr fld6                ; FAC = sin(|r|)
        lda msgn
        and #$80
        ora facsgn
        sta facsgn              ; reapply the sign
        rts

fn_cos: jsr fn_arg1
        ldx #<c_halfpi
        ldy #>c_halfpi
        jsr fld_arg
        jsr fadd                ; cos(x) = sin(x + pi/2)
        jmp fsin

fn_tan: jsr fn_arg1
        ldx #<ttan
        ldy #>ttan
        jsr fst6                ; ttan = x
        jsr fsin                ; sin(x)
        ldx #<ttan2
        ldy #>ttan2
        jsr fst6                ; ttan2 = sin(x)
        ldx #<ttan
        ldy #>ttan
        jsr fld6                ; FAC = x
        ldx #<c_halfpi
        ldy #>c_halfpi
        jsr fld_arg
        jsr fadd
        jsr fsin                ; cos(x) = sin(x + pi/2)
        jsr fac_to_arg          ; ARG = cos(x)
        ldx #<ttan2
        ldy #>ttan2
        jsr fld6                ; FAC = sin(x)
        jmp fdiv                ; tan = sin / cos

; ---- ATN (arctangent) ----
fn_atn: jsr fn_arg1
fatn:
        lda facsgn
        sta msgn                ; atn is odd: remember the sign, work on |x|
        jsr fabs
        lda #0
        sta matnf               ; bit0 = reciprocal taken, bit1 = pi/6 shift
        ldx #<tsav
        ldy #>tsav
        jsr fst6                ; tsav = |x|
        ldx #<c_one
        ldy #>c_one
        jsr fld_arg
        jsr fcmp                ; |x| vs 1
        bmi fatn_have
        beq fatn_have
        lda #1                  ; |x| > 1: atn(x) = pi/2 - atn(1/x)
        sta matnf
        ldx #<c_one
        ldy #>c_one
        jsr fld_fac             ; FAC = 1
        ldx #<tsav
        ldy #>tsav
        jsr farg6               ; ARG = |x|
        jsr fdiv                ; 1 / |x|
        ldx #<tsav
        ldy #>tsav
        jsr fst6                ; tsav = 1/|x|  (working value in [0,1))
fatn_have:
        ldx #<c_tan15
        ldy #>c_tan15
        jsr fld_arg
        ldx #<tsav
        ldy #>tsav
        jsr fld6                ; FAC = working value
        jsr fcmp                ; working vs tan15
        bmi fatn_ser
        beq fatn_ser
        lda matnf               ; > tan15: x = (x - t30)/(1 + t30*x)
        ora #2
        sta matnf
        ldx #<c_t30
        ldy #>c_t30
        jsr fld_arg
        ldx #<tsav
        ldy #>tsav
        jsr fld6
        jsr fmul                ; t30 * x
        ldx #<c_one
        ldy #>c_one
        jsr fld_arg
        jsr fadd                ; 1 + t30*x
        ldx #<tnum
        ldy #>tnum
        jsr fst6                ; tnum = denominator
        ldx #<tsav
        ldy #>tsav
        jsr fld6
        ldx #<c_t30
        ldy #>c_t30
        jsr fld_arg
        jsr fsub                ; x - t30
        ldx #<tnum
        ldy #>tnum
        jsr farg6
        jsr fdiv                ; (x - t30)/(1 + t30*x)
        ldx #<tsav
        ldy #>tsav
        jsr fst6
fatn_ser:
        ldx #<tsav              ; term = x ; sum = x ; tsq = -x^2
        ldy #>tsav
        jsr fld6
        ldx #<tterm
        ldy #>tterm
        jsr fst6
        ldx #<tsum
        ldy #>tsum
        jsr fst6
        ldx #<tsav
        ldy #>tsav
        jsr fld6
        ldx #<tsav
        ldy #>tsav
        jsr farg6
        jsr fmul
        jsr facc_neg
        ldx #<tsq
        ldy #>tsq
        jsr fst6
        lda #1
        sta mloop
fatn_lp:
        ldx #<tterm
        ldy #>tterm
        jsr fld6
        ldx #<tsq
        ldy #>tsq
        jsr farg6
        jsr fmul                ; term *= -x^2
        ldx #<tterm
        ldy #>tterm
        jsr fst6
        lda mloop               ; addend = term / (2k+1)
        asl a
        clc
        adc #1
        rep #$20
        .al
        and #$00FF
        sta fintw
        sep #$20
        .as
        jsr int_to_acc
        jsr fac_to_arg
        ldx #<tterm
        ldy #>tterm
        jsr fld6
        jsr fdiv
        ldx #<tsum
        ldy #>tsum
        jsr farg6
        jsr fadd                ; sum += term/(2k+1)
        ldx #<tsum
        ldy #>tsum
        jsr fst6
        inc mloop
        lda mloop
        cmp #8
        bcc fatn_lp
        ldx #<tsum
        ldy #>tsum
        jsr fld6                ; FAC = atn(reduced x)
        lda matnf
        and #2
        beq fatn_noshift
        ldx #<c_pi6             ; undo the pi/6 shift
        ldy #>c_pi6
        jsr fld_arg
        jsr fadd
fatn_noshift:
        lda matnf
        and #1
        beq fatn_noinv
        ldx #<tsum              ; undo the reciprocal: atn = pi/2 - atn(1/x)
        ldy #>tsum
        jsr fst6
        ldx #<c_halfpi
        ldy #>c_halfpi
        jsr fld_fac
        ldx #<tsum
        ldy #>tsum
        jsr farg6
        jsr fsub
fatn_noinv:
        lda msgn                ; reapply the sign
        and #$80
        ora facsgn
        sta facsgn
        rts

; SIN Taylor denominators (2k)(2k+1) for k = 1..7.
sin_den:
        .word 6, 20, 42, 72, 110, 156, 210

; ---- 5-byte packed float constants (MSB first; see mathgen.py) ----
c_one:     .byte $81,$00,$00,$00,$00
c_half:    .byte $80,$00,$00,$00,$00
c_two:     .byte $82,$00,$00,$00,$00
c_pi:      .byte $82,$49,$0F,$DA,$A2
c_halfpi:  .byte $81,$49,$0F,$DA,$A2
c_twopi:   .byte $83,$49,$0F,$DA,$A2
c_invln2:  .byte $81,$38,$AA,$3B,$29
c_ln2:     .byte $80,$31,$72,$17,$F8
c_sqrh:    .byte $80,$35,$04,$F3,$34
c_t30:     .byte $80,$13,$CD,$3A,$2D
c_tan15:   .byte $7F,$09,$30,$A2,$F5
c_pi6:     .byte $80,$06,$0A,$91,$C1

; ======================================================================
; Reserved variables ST, TI and TI$ (Commodore).  ST is the KERNAL I/O
; status; TI is the jiffy clock (60ths of a second) at $A0-$A2 in bank 0,
; kept ticking by the KERNAL interrupt; TI$ is that clock as "HHMMSS", and
; assigning to it sets the clock.  These are intercepted in the variable
; parser rather than being real variables.
; ======================================================================

; ST - the I/O status byte as a number.
fn_st:
        jsr kreadst
        rep #$20
        .al
        and #$00FF
        sta fintw
        sep #$20
        .as
        jmp int_to_acc

; fn_ti_fac - FAC := the jiffy clock (a 24-bit integer read atomically).
fn_ti_fac:
        php
        sei
        lda @l $0000a2
        sta facm
        lda @l $0000a1
        sta facm+1
        lda @l $0000a0
        sta facm+2
        plp
        stz facm+3
        lda #$A0                        ; exponent for an integer in facm (2^32)
        sta facexp
        stz facsgn
        jmp normalize
fn_ti:
        jmp fn_ti_fac

; ti_mul60 / ti_div60 - FAC *= 60 / FAC := int(FAC / 60).
ti_mul60:
        ldx #<titmp
        ldy #>titmp
        jsr fst6
        jsr ti_load60
        jsr fac_to_arg
        ldx #<titmp
        ldy #>titmp
        jsr fld6
        jmp fmul
ti_div60:
        ldx #<titmp
        ldy #>titmp
        jsr fst6
        jsr ti_load60
        jsr fac_to_arg
        ldx #<titmp
        ldy #>titmp
        jsr fld6
        jsr fdiv
        jmp fint
ti_load60:
        lda #60
        sta fintw
        stz fintw+1
        jmp int_to_acc

; ti_addb - FAC += (A, an unsigned byte).
ti_addb:
        sta fintw
        stz fintw+1
        ldx #<titmp
        ldy #>titmp
        jsr fst6
        jsr int_to_acc
        jsr fac_to_arg
        ldx #<titmp
        ldy #>titmp
        jsr fld6
        jmp fadd

; TI$ (read) - format the jiffy clock as "HHMMSS" into the accumulator.
fn_tis:
        jsr fn_ti_fac                   ; FAC = jiffy
        jsr ti_div60                    ; total seconds
        ldx #<tsav
        ldy #>tsav
        jsr fst6
        jsr ti_div60                    ; total minutes
        ldx #<taux
        ldy #>taux
        jsr fst6
        ldx #<taux                      ; SS = total_sec - total_min*60
        ldy #>taux
        jsr fld6
        jsr ti_mul60
        jsr fac_to_arg
        ldx #<tsav
        ldy #>tsav
        jsr fld6
        jsr fsub
        jsr acc_to_int
        lda acc
        sta tims
        ldx #<taux                      ; HH = int(total_min / 60)
        ldy #>taux
        jsr fld6
        jsr ti_div60
        ldx #<tsav
        ldy #>tsav
        jsr fst6
        jsr acc_to_int
        lda acc
        sta timh
        ldx #<tsav                      ; MM = total_min - HH*60
        ldy #>tsav
        jsr fld6
        jsr ti_mul60
        jsr fac_to_arg
        ldx #<taux
        ldy #>taux
        jsr fld6
        jsr fsub
        jsr acc_to_int
        lda acc
        sta timm
        lda timh                        ; format the three fields
        ldx #0
        jsr fmt2
        lda timm
        jsr fmt2
        lda tims
        jsr fmt2
        lda #6
        sta saclen
        rep #$20
        .al
        lda #sbuf
        sta sacptr
        sep #$20
        .as
        lda #INTERP_BANK
        sta sacptr+2
        rts

; fmt2 - write A (0-99) as two decimal digits into sbuf,X; advances X by 2.
fmt2:
        ldy #0
fmt2_t:
        cmp #10
        bcc fmt2_d
        sec
        sbc #10
        iny
        bra fmt2_t
fmt2_d:
        pha
        tya
        clc
        adc #'0'
        sta sbuf,x
        inx
        pla
        clc
        adc #'0'
        sta sbuf,x
        inx
        rts

; TI$ = <string> - set the jiffy clock from an "HHMMSS" string in the acc.
settim_from_sacc:
        ldy #0
        jsr stm_2dig
        sta timh
        jsr stm_2dig
        sta timm
        jsr stm_2dig
        sta tims
        lda timh                        ; jiffy = ((HH*60 + MM)*60 + SS)*60
        sta fintw
        stz fintw+1
        jsr int_to_acc
        jsr ti_mul60
        lda timm
        jsr ti_addb
        jsr ti_mul60
        lda tims
        jsr ti_addb
        jsr ti_mul60
        jsr fac_to_24                   ; -> ti24 (low..high)
        php
        sei
        lda ti24
        sta @l $0000a2
        lda ti24+1
        sta @l $0000a1
        lda ti24+2
        sta @l $0000a0
        plp
        rts
stm_2dig:
        lda [sacptr],y
        jsr stm_dig
        sta timtmp
        asl a
        asl a
        asl a
        clc
        adc timtmp
        adc timtmp
        sta timtmp
        iny
        lda [sacptr],y
        jsr stm_dig
        clc
        adc timtmp
        iny
        rts
stm_dig:
        sec
        sbc #'0'
        cmp #10
        bcc sd_ok
        lda #0
sd_ok:
        rts

; fac_to_24 - FAC (a whole number, 0..2^24-1) -> ti24 (three bytes, low first).
fac_to_24:
        lda facexp
        beq f24_zero
        cmp #$81
        bcc f24_zero
        lda #$A0
        sec
        sbc facexp
        cmp #33
        bcs f24_zero
        tax
        rep #$20
        .al
        lda facm
        sta mscr
        lda facm+2
        sta mscr+2
        sep #$20
        .as
f24_shr:
        cpx #0
        beq f24_done
        rep #$20
        .al
        lsr mscr+2
        ror mscr
        sep #$20
        .as
        dex
        bra f24_shr
f24_done:
        lda mscr
        sta ti24
        lda mscr+1
        sta ti24+1
        lda mscr+2
        sta ti24+2
        rts
f24_zero:
        stz ti24
        stz ti24+1
        stz ti24+2
        rts

; ======================================================================
; JOY(<port>) - BASIC 7.0 joystick read.  Port 2 is CIA1 port A ($DC00),
; port 1 is port B ($DC01).  Returns the direction 0-8 (0 centred, 1 up,
; then clockwise) plus 128 when fire is held.  Interrupts are held off across
; the read so the keyboard scan does not corrupt it.
; ======================================================================
fn_joy:
        jsr func_open
        jsr eval
        jsr acc_to_int
        jsr func_close
        lda acc
        php
        sei
        cmp #2
        beq joy_p2
        lda #$FF                        ; port 1: deselect keyboard columns first
        sta @l $00dc00
        lda @l $00dc01
        bra joy_have
joy_p2:
        lda @l $00dc00
joy_have:
        plp
        eor #$FF                        ; the switches are active low
        pha
        and #$0F                        ; up / down / left / right bits
        tax
        lda joytab,x
        sta fintw
        stz fintw+1
        pla
        and #$10                        ; fire
        beq joy_done
        rep #$20
        .al
        lda fintw
        clc
        adc #128
        sta fintw
        sep #$20
        .as
joy_done:
        jmp int_to_acc

; joytab - direction code indexed by the four direction bits (b0 up, b1 down,
; b2 left, b3 right).  Opposing or impossible combinations map to 0.
joytab:
        .byte 0, 1, 5, 0, 7, 8, 6, 0, 3, 2, 4, 0, 0, 0, 0, 0

; ======================================================================
; PLAY "<string>" - BASIC 7.0 style music on the SID.  Unlike the C128, which
; plays in the background from the interrupt, this plays synchronously: it
; sounds the notes one after another (timed by the jiffy clock) and returns
; when the string is done.  Elements: notes A-G, # / $ before a note for sharp
; / flat, O<n> octave (0-6), W H Q I S note length, . dotted, R rest, V<n>
; voice (1-3), U<n> volume (0-9), T<n> tone/waveform (0 tri, 1 saw, 2 pulse,
; 3 noise).  Spaces and unrecognised characters are ignored.
; ======================================================================
st_play:
        jsr eval_str
        rep #$20
        .al
        lda sacptr
        sta cptr
        sep #$20
        .as
        lda sacptr+2
        sta cptr+2
        lda saclen
        sta plen
        jsr play_setup                  ; SID volume + the voice envelope
        ldy #0
play_lp:
        cpy plen
        bcc pl_go
        jmp play_end
pl_go:
        lda [cptr],y
        iny
        jsr upcase
        cmp #' '
        beq play_lp
        cmp #'O'
        bne pl_nv
        jsr play_getdig
        sta moct
        bra play_lp
pl_nv:
        cmp #'V'
        bne pl_nu
        jsr play_getdig
        sec
        sbc #1                          ; voice offset = (n-1)*7
        and #$07
        sta mscr
        asl a
        asl a
        asl a
        sec
        sbc mscr
        rep #$20
        .al
        and #$00FF
        sta mvoff
        sep #$20
        .as
        jsr play_setup
        bra play_lp
pl_nu:
        cmp #'U'
        bne pl_nt
        jsr play_getdig
        and #$0F
        sta @l $00d418
        bra play_lp
pl_nt:
        cmp #'T'
        bne pl_nx
        jsr play_getdig
        and #$03
        tax
        lda twave,x
        sta mwave
        bra play_lp
pl_nx:
        cmp #'X'
        bne pl_nsh
        jsr play_getdig                 ; filter flag: accepted, ignored
        bra play_lp
pl_nsh:
        cmp #'#'
        bne pl_nfl
        lda #1
        sta maccid
        jmp play_lp
pl_nfl:
        cmp #'$'
        bne pl_ndt
        lda #$FF
        sta maccid
        jmp play_lp
pl_ndt:
        cmp #'.'
        bne pl_nr
        rep #$20                        ; dotted: length *= 1.5
        .al
        lda mnlen
        lsr a
        clc
        adc mnlen
        sta mnlen
        sep #$20
        .as
        jmp play_lp
pl_nr:
        cmp #'R'
        bne pl_nw
        jsr play_gateoff
        jsr play_delay
        jmp play_lp
pl_nw:
        cmp #'W'
        bne pl_nh
        lda #16
        jmp play_setlen
pl_nh:
        cmp #'H'
        bne pl_nq
        lda #8
        jmp play_setlen
pl_nq:
        cmp #'Q'
        bne pl_ni
        lda #4
        jmp play_setlen
pl_ni:
        cmp #'I'
        bne pl_ns
        lda #2
        jmp play_setlen
pl_ns:
        cmp #'S'
        bne pl_nnote
        lda #1
        jmp play_setlen
pl_nnote:
        cmp #'A'
        bcc pl_skip
        cmp #'G'+1
        bcs pl_skip
        jmp play_note
pl_skip:
        jmp play_lp
play_end:
        jsr play_gateoff
        rts

play_setlen:
        rep #$20
        .al
        and #$00FF
        sta mnlen
        sep #$20
        .as
        jmp play_lp

; play_getdig - read the next string character as a decimal digit (0-9).
play_getdig:
        lda [cptr],y
        iny
        sec
        sbc #'0'
        and #$0F
        rts

; play_setup - SID volume and the current voice's envelope.
play_setup:
        phy                             ; preserve the PLAY string cursor
        jsr play_vptr                   ; tmpptr -> $D400 + voice offset
        lda #$00
        ldy #5
        sta [tmpptr],y                  ; attack/decay = 0
        lda #$F0
        ldy #6
        sta [tmpptr],y                  ; sustain full, release fast
        lda #$00
        ldy #2
        sta [tmpptr],y                  ; pulse width ~50%
        lda #$08
        ldy #3
        sta [tmpptr],y
        lda #$0F
        sta @l $00d418                  ; master volume
        ply
        rts

; play_vptr - tmpptr := $D400 + mvoff (a SID voice base, bank 0).
play_vptr:
        rep #$20
        .al
        lda #$D400
        clc
        adc mvoff
        sta tmpptr
        sep #$20
        .as
        stz tmpptr+2
        rts

; play_gateoff - clear the gate bit on the current voice.
play_gateoff:
        phy                             ; preserve the PLAY string cursor
        jsr play_vptr
        lda mwave
        ldy #4
        sta [tmpptr],y
        ply
        rts

; play_note - sound the note letter in A, applying the accidental and octave.
play_note:
        phy                             ; save the string cursor (Y is scratch below)
        sec
        sbc #'A'
        tax
        lda notetab,x
        clc
        adc maccid
        sta msemi
        stz maccid
        lda moct
        sta toct
        lda msemi
        bpl pn_nolow
        clc
        adc #12
        sta msemi
        dec toct
pn_nolow:
        lda msemi
        cmp #12
        bcc pn_nohigh
        sec
        sbc #12
        sta msemi
        inc toct
pn_nohigh:
        lda msemi
        asl a
        tax
        rep #$20
        .al
        lda freqtab4,x
        sta mfreq
        sep #$20
        .as
        lda toct                        ; shift the base (octave 4) frequency
        cmp #4
        beq pn_freq
        bcs pn_up
        lda #4
        sec
        sbc toct
        tax
pn_dn:
        rep #$20
        .al
        lsr mfreq
        sep #$20
        .as
        dex
        bne pn_dn
        bra pn_freq
pn_up:
        lda toct
        sec
        sbc #4
        tax
pn_ul:
        rep #$20
        .al
        asl mfreq
        sep #$20
        .as
        dex
        bne pn_ul
pn_freq:
        jsr play_vptr
        lda mfreq
        ldy #0
        sta [tmpptr],y                  ; frequency low
        lda mfreq+1
        ldy #1
        sta [tmpptr],y                  ; frequency high
        lda mwave
        ora #$01
        ldy #4
        sta [tmpptr],y                  ; waveform + gate on
        jsr play_delay
        jsr play_gateoff
        ply                              ; restore the string cursor
        jmp play_lp                      ; on to the next element

; play_delay - wait mnlen * mtempo jiffies, plus a one-jiffy gap between notes.
play_delay:
        rep #$20
        .al
        stz mdelay
        sep #$20
        .as
        ldx mtempo
pd_add:
        cpx #0
        beq pd_go
        rep #$20
        .al
        lda mdelay
        clc
        adc mnlen
        sta mdelay
        sep #$20
        .as
        dex
        bra pd_add
pd_go:
        rep #$20
        .al
        inc mdelay
        sep #$20
        .as
        ; fall into delay_j

; delay_j - busy-wait mdelay jiffies, watching the jiffy clock's low byte.
delay_j:
        lda @l $0000a2
        sta mlast
dj_lp:
        lda mdelay
        ora mdelay+1
        beq dj_done
        lda @l $0000a2
        cmp mlast
        beq dj_lp
        sta mlast
        rep #$20
        .al
        dec mdelay
        sep #$20
        .as
        bra dj_lp
dj_done:
        rts

; A-G -> semitone within the octave; T waveforms; octave-4 SID frequencies.
notetab:
        .byte 9, 11, 0, 2, 4, 5, 7
twave:
        .byte $10, $20, $40, $80
freqtab4:
        .word $1167, $1270, $1389, $14B2, $15ED, $173B
        .word $189C, $1A13, $1BA0, $1D45, $1F02, $20DA

; ======================================================================
; MOVE <srcbank>,<srcaddr>,<destbank>,<destaddr>,<count> - copy a block of
; bytes between any two SuperRAM banks through long pointers.  Ascending
; copy, so an overlapping move where dest > src within one bank will smear;
; that is the caller's problem, as on the bare machine.  A fine SuperRAM
; workout: count reads and writes, arbitrary banks, no KERNAL in the way.
; ======================================================================
st_move:
        jsr eval                        ; source bank
        jsr acc_to_int
        lda acc
        sta mvsbnk
        jsr mv_comma
        jsr eval                        ; source address
        jsr acc_to_int
        rep #$20
        .al
        lda acc
        sta mvsadr
        sep #$20
        .as
        jsr mv_comma
        jsr eval                        ; destination bank
        jsr acc_to_int
        lda acc
        sta mvdbnk
        jsr mv_comma
        jsr eval                        ; destination address
        jsr acc_to_int
        rep #$20
        .al
        lda acc
        sta mvdadr
        sep #$20
        .as
        jsr mv_comma
        jsr eval                        ; count
        jsr acc_to_int
        rep #$20
        .al
        lda acc
        sta mvcnt
        lda mvsadr                      ; build the two long pointers
        sta srcptr
        lda mvdadr
        sta tmpptr
        sep #$20
        .as
        lda mvsbnk
        sta srcptr+2
        lda mvdbnk
        sta tmpptr+2
mv_lp:
        rep #$20
        .al
        lda mvcnt
        beq mv_done
        dec a
        sta mvcnt
        sep #$20
        .as
        ldy #0
        lda [srcptr],y
        sta [tmpptr],y
        rep #$20
        .al
        inc srcptr
        inc tmpptr
        sep #$20
        .as
        bra mv_lp
mv_done:
        sep #$20
        .as
        rts
mv_comma:
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        beq mvc_ok
        lda #ERR_SYN
        jmp error
mvc_ok:
        jmp next_ch

; ======================================================================
; Graphics - VIC-II bitmap, BASIC 7.0 style.  The bitmap lives in VIC bank 1
; ($4000-$7FFF of host bank $00, free RAM after boot): bitmap at $6000, the
; colour matrix at $4400.  Hires is 320x200 (1 bit/pixel, colour per 8x8
; cell); multicolour is 160x200 (2 bits/pixel, four colours).  No split
; screen: in a graphics mode the text screen is simply not shown.  The draw
; colour is a BASIC 7 source: 0 = background/erase, 1 = foreground,
; 2/3 = the extra multicolour colours.  All memory here is host bank $00,
; reached through long pointers, so it is more SuperRAM exercise.
; ======================================================================
GBITMAP = $6000
GMATRIX = $4400

; plot - set (or, for source 0, clear) the pixel at gx,gy in the current mode.
plot:
        rep #$20
        .al
        lda gy
        cmp #200
        bcc pl_yok
        jmp plot_ret
pl_yok:
        sep #$20
        .as
        lda gmcm
        beq pl_hires
        jmp plot_mc
pl_hires:
        ; ---- hires ----
        rep #$20
        .al
        lda gx
        cmp #320
        bcc pl_xok
        jmp plot_ret
pl_xok:
        lda gy                          ; row = gy>>3
        lsr a
        lsr a
        lsr a
        sta gtmp
        asl a
        asl a
        asl a
        sta gtmp2                       ; row*8
        asl a
        asl a
        clc
        adc gtmp2                       ; row*40
        sta gcell
        lda gx                          ; + col (gx>>3)
        lsr a
        lsr a
        lsr a
        clc
        adc gcell
        sta gcell
        asl a
        asl a
        asl a                           ; cell*8
        sta gtmp2
        lda gy
        and #7
        clc
        adc gtmp2
        clc
        adc #GBITMAP
        sta tmpptr                      ; byte = GBITMAP + cell*8 + (gy&7)
        sep #$20
        .as
        stz tmpptr+2
        lda gx                          ; mask = $80 >> (gx&7)
        and #7
        tax
        lda #$80
ph_sh:
        cpx #0
        beq ph_shd
        lsr a
        dex
        bra ph_sh
ph_shd:
        sta gmask
        lda gsrc
        beq ph_clr
        ldy #0
        lda [tmpptr],y
        ora gmask
        sta [tmpptr],y                  ; set the bit
        rep #$20
        .al
        lda gcell
        clc
        adc #GMATRIX
        sta tmpptr
        sep #$20
        .as
        stz tmpptr+2
        lda gfg                         ; cell colour = fg<<4 | bg
        asl a
        asl a
        asl a
        asl a
        ora gbg
        ldy #0
        sta [tmpptr],y
        rts
ph_clr:
        lda gmask
        eor #$FF
        sta gmask
        ldy #0
        lda [tmpptr],y
        and gmask
        sta [tmpptr],y                  ; clear the bit
        rts
plot_ret:
        sep #$20
        .as
        rts
plot_mc:
        rep #$20
        .al
        lda gx
        cmp #160
        bcs plot_ret
        lda gy                          ; row = gy>>3
        lsr a
        lsr a
        lsr a
        sta gtmp
        asl a
        asl a
        asl a
        sta gtmp2
        asl a
        asl a
        clc
        adc gtmp2                       ; row*40
        sta gcell
        lda gx                          ; + col (gx>>2)
        lsr a
        lsr a
        clc
        adc gcell
        sta gcell
        asl a
        asl a
        asl a                           ; cell*8
        sta gtmp2
        lda gy
        and #7
        clc
        adc gtmp2
        clc
        adc #GBITMAP
        sta tmpptr
        sep #$20
        .as
        stz tmpptr+2
        lda gx                          ; shift = (3 - (gx&3)) * 2
        and #3
        sta gsh
        lda #3
        sec
        sbc gsh
        asl a
        sta gsh
        lda #3                          ; mask = %11 << shift
        ldx gsh
        beq pm_mdone
pm_msh:
        asl a
        dex
        bne pm_msh
pm_mdone:
        sta gmask
        lda gsrc                        ; val = (src&3) << shift
        and #3
        ldx gsh
        beq pm_vdone
pm_vsh:
        asl a
        dex
        bne pm_vsh
pm_vdone:
        sta gtmp
        lda gmask
        eor #$FF
        sta gmask
        ldy #0
        lda [tmpptr],y
        and gmask
        ora gtmp
        sta [tmpptr],y
        rts

; hline - horizontal run from hx1..hx2 at hy (signed, clamped to the screen).
hline:
        rep #$20
        .al
        lda hx2
        sec
        sbc hx1
        bpl hl_ord
        lda hx1                         ; swap so hx1 <= hx2
        pha
        lda hx2
        sta hx1
        pla
        sta hx2
hl_ord:
        lda hx1
        bpl hl_x1nn
        stz hx1                         ; clamp a negative left edge to 0
hl_x1nn:
        lda hx2
        bmi hl_skip                     ; whole span off the left
        cmp #320
        bcc hl_x2ok
        lda #319
        sta hx2
hl_x2ok:
        lda hx1
        cmp #320
        bcs hl_skip                     ; whole span off the right
        lda hy
        sta gy
        lda hx1
        sta gx
        sep #$20
        .as
hl_lp:
        jsr plot
        rep #$20
        .al
        lda gx
        cmp hx2
        bcs hl_done
        inc gx
        sep #$20
        .as
        bra hl_lp
hl_done:
        sep #$20
        .as
        rts
hl_skip:
        sep #$20
        .as
        rts

; line_seg - Bresenham from (dx0,dy0) to (dx1,dy1), plotting with gsrc.
line_seg:
        rep #$20
        .al
        lda dx1                         ; ddxa = |dx1-dx0|, dsignx = sign
        sec
        sbc dx0
        bpl ls_xp
        eor #$FFFF
        inc a
        sta ddxa
        lda #$FFFF
        sta dsignx
        bra ls_yd
ls_xp:
        sta ddxa
        lda #1
        sta dsignx
ls_yd:
        lda dy1                         ; ddya = -|dy1-dy0|, dsigny = sign
        sec
        sbc dy0
        bpl ls_yp
        sta ddya                        ; already negative = -|dy|
        lda #$FFFF
        sta dsigny
        bra ls_e0
ls_yp:
        eor #$FFFF
        inc a
        sta ddya                        ; -|dy|
        lda #1
        sta dsigny
ls_e0:
        lda ddxa
        clc
        adc ddya
        sta derr
        sep #$20
        .as
ls_lp:
        rep #$20
        .al
        lda dx0
        sta gx
        lda dy0
        sta gy
        sep #$20
        .as
        jsr plot
        rep #$20
        .al
        lda dx0
        cmp dx1
        bne ls_step
        lda dy0
        cmp dy1
        bne ls_step
        sep #$20
        .as
        rts
ls_step:
        lda derr
        asl a
        sta gtmp                        ; e2 = 2*err
        sec
        sbc ddya                        ; e2 - ddya
        bmi ls_noa
        lda derr
        clc
        adc ddya
        sta derr
        lda dx0
        clc
        adc dsignx
        sta dx0
ls_noa:
        lda ddxa
        sec
        sbc gtmp                        ; ddxa - e2
        bmi ls_nob
        lda derr
        clc
        adc ddxa
        sta derr
        lda dy0
        clc
        adc dsigny
        sta dy0
ls_nob:
        sep #$20
        .as
        jmp ls_lp

; circle_draw - Bresenham circle at (ccx,ccy) radius crx; outline or filled.
circle_draw:
        rep #$20
        .al
        stz cxo
        lda crx
        sta cyo
        lda #3                          ; d = 3 - 2r
        sec
        sbc crx
        sec
        sbc crx
        sta cd
        sep #$20
        .as
cd_lp:
        rep #$20
        .al
        lda cxo
        cmp cyo
        sep #$20
        .as
        beq cd_body
        bcs cd_done                     ; cxo > cyo
cd_body:
        jsr circle_pts
        rep #$20
        .al
        inc cxo
        lda cd
        bmi cd_dneg                     ; d <= 0
        lda cyo
        dec a
        sta cyo
        lda cxo                         ; d += 4*(x - y) + 10
        sec
        sbc cyo
        asl a
        asl a
        clc
        adc #10
        clc
        adc cd
        sta cd
        bra cd_upd
cd_dneg:
        lda cxo                         ; d += 4*x + 6
        asl a
        asl a
        clc
        adc #6
        clc
        adc cd
        sta cd
cd_upd:
        sep #$20
        .as
        bra cd_lp
cd_done:
        rts

; circle_pts - one Bresenham step: 8 boundary points, or 4 fill spans.
circle_pts:
        lda gfill
        bne cp_fill
        ; outline: (ccx±x, ccy±y) and (ccx±y, ccy±x)
        lda cxo
        ldx cyo
        jsr cp_oct                      ; uses (cxo as dx, cyo as dy)
        rts
cp_fill:
        ; span the two horizontal chords for +y and -y
        rep #$20
        .al
        lda ccx
        sec
        sbc cxo
        sta hx1
        lda ccx
        clc
        adc cxo
        sta hx2
        lda ccy
        clc
        adc cyo
        sta hy
        sep #$20
        .as
        jsr hline
        rep #$20
        .al
        lda ccy
        sec
        sbc cyo
        sta hy
        sep #$20
        .as
        jsr hline
        ; and the two chords for +x and -x (width = y)
        rep #$20
        .al
        lda ccx
        sec
        sbc cyo
        sta hx1
        lda ccx
        clc
        adc cyo
        sta hx2
        lda ccy
        clc
        adc cxo
        sta hy
        sep #$20
        .as
        jsr hline
        rep #$20
        .al
        lda ccy
        sec
        sbc cxo
        sta hy
        sep #$20
        .as
        jmp hline

; cp_oct - plot the 8 symmetric points for offset (cxo,cyo) around (ccx,ccy).
cp_oct:
        jsr cpo_xy                      ; (+x,+y)
        rep #$20
        .al
        lda ccy                         ; (+x,-y)
        sec
        sbc cyo
        sta gy
        lda ccx
        clc
        adc cxo
        sta gx
        sep #$20
        .as
        jsr plot
        rep #$20
        .al
        lda ccx                         ; (-x,+y)
        sec
        sbc cxo
        sta gx
        lda ccy
        clc
        adc cyo
        sta gy
        sep #$20
        .as
        jsr plot
        rep #$20
        .al
        lda ccy                         ; (-x,-y)
        sec
        sbc cyo
        sta gy
        sep #$20
        .as
        jsr plot
        rep #$20
        .al
        lda ccx                         ; (+y,+x)
        clc
        adc cyo
        sta gx
        lda ccy
        clc
        adc cxo
        sta gy
        sep #$20
        .as
        jsr plot
        rep #$20
        .al
        lda ccy                         ; (+y,-x)
        sec
        sbc cxo
        sta gy
        sep #$20
        .as
        jsr plot
        rep #$20
        .al
        lda ccx                         ; (-y,+x)
        sec
        sbc cyo
        sta gx
        lda ccy
        clc
        adc cxo
        sta gy
        sep #$20
        .as
        jsr plot
        rep #$20
        .al
        lda ccy                         ; (-y,-x)
        sec
        sbc cxo
        sta gy
        sep #$20
        .as
        jmp plot
; cpo_xy - plot (ccx+cxo, ccy+cyo).
cpo_xy:
        rep #$20
        .al
        lda ccx
        clc
        adc cxo
        sta gx
        lda ccy
        clc
        adc cyo
        sta gy
        sep #$20
        .as
        jmp plot

; ---- parsing helpers ----
g_num:                                  ; skip spaces, evaluate -> acc (16-bit)
        jsr skip_spaces
        jsr eval
        jmp acc_to_int
g_comma:
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        beq g_cok
        lda #ERR_SYN
        jmp error
g_cok:
        jmp next_ch

; ---- VIC mode control ----
gfx_on:                                 ; enter bitmap mode (bank 1, $6000/$4400)
        lda #1
        sta ggfx
        lda @l $00dd00
        and #$FC
        ora #$02
        sta @l $00dd00
        lda #$18
        sta @l $00d018
        lda #$3B
        sta @l $00d011
        lda gmcm
        beq gfxon_hi
        lda #$D8
        sta @l $00d016
        rts
gfxon_hi:
        lda #$C8
        sta @l $00d016
        rts
gfx_off:                                ; back to the text screen
        stz ggfx
        lda @l $00dd00
        ora #$03
        sta @l $00dd00
        lda txt_d018                    ; ROM charset ($15) or a CHARDEF'd one ($1C)
        sta @l $00d018
        lda #$1B
        sta @l $00d011
        lda #$C8
        sta @l $00d016
        rts
gfx_clear:                              ; wipe the bitmap and lay in the colours
        lda gfg
        asl a
        asl a
        asl a
        asl a
        sta gcolm
        lda gmcm
        beq gc_hcol
        lda gmc1
        bra gc_col
gc_hcol:
        lda gbg
gc_col:
        ora gcolm
        sta gcolm
        rep #$20
        .al
        lda #GBITMAP
        sta tmpptr
        lda #8192
        sta gtmpw
        sep #$20
        .as
        stz tmpptr+2
        ldy #0
gc_bmp:
        lda #0
        sta [tmpptr],y
        rep #$20
        .al
        inc tmpptr
        dec gtmpw
        sep #$20
        .as
        bne gc_bmp
        rep #$20
        .al
        lda #GMATRIX
        sta tmpptr
        lda #1000
        sta gtmpw
        sep #$20
        .as
        stz tmpptr+2
        ldy #0
gc_mat:
        lda gcolm
        sta [tmpptr],y
        rep #$20
        .al
        inc tmpptr
        dec gtmpw
        sep #$20
        .as
        bne gc_mat
        lda gmcm
        beq gc_bg
        rep #$20
        .al
        lda #$D800
        sta tmpptr
        lda #1000
        sta gtmpw
        sep #$20
        .as
        stz tmpptr+2
        ldy #0
gc_cram:
        lda gmc2
        sta [tmpptr],y
        rep #$20
        .al
        inc tmpptr
        dec gtmpw
        sep #$20
        .as
        bne gc_cram
gc_bg:
        lda gbg
        sta @l $00d021
        rts

; ---- statements ----
st_graphic:
        jsr g_num
        lda acc
        sta gmode
        lda #1
        sta gclr                        ; clear by default
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        bne sg_go
        jsr next_ch
        jsr g_num
        lda acc
        sta gclr
sg_go:
        lda gmode
        bne sg_gfx
        jmp gfx_off                     ; GRAPHIC 0 -> text
sg_gfx:
        cmp #3
        bne sg_hi
        lda #1                          ; GRAPHIC 3 -> multicolour
        sta gmcm
        bra sg_enter
sg_hi:
        stz gmcm                        ; GRAPHIC 1 (or other) -> hires
sg_enter:
        jsr gfx_on
        lda gclr
        beq sg_ret
        jsr gfx_clear
sg_ret:
        rts

st_color:
        jsr g_num
        lda acc
        sta gmode                       ; reuse gmode as the source index
        jsr g_comma
        jsr g_num
        lda acc
        and #$0F
        ldx gmode
        cpx #0
        beq sc_bg
        cpx #1
        beq sc_fg
        cpx #2
        beq sc_mc1
        cpx #3
        beq sc_mc2
        cpx #4
        beq sc_bord
        rts                             ; unknown source: ignore
sc_bg:
        sta gbg
        sta @l $00d021
        rts
sc_fg:
        sta gfg
        rts
sc_mc1:
        sta gmc1
        sta @l $00d022
        rts
sc_mc2:
        sta gmc2
        sta @l $00d023
        rts
sc_bord:
        sta @l $00d020
        rts

; DRAW <source>,<x>,<y> [TO <x>,<y>]...   dot, or a connected line/polyline.
st_draw:
        jsr g_num
        lda acc
        sta gsrc
        jsr g_comma
        jsr g_num
        rep #$20
        .al
        lda acc
        sta dx0
        sep #$20
        .as
        jsr g_comma
        jsr g_num
        rep #$20
        .al
        lda acc
        sta dy0
        lda dx0                         ; plot the starting dot
        sta gx
        lda dy0
        sta gy
        sep #$20
        .as
        jsr plot
sd_loop:
        jsr skip_spaces
        ldx #KIDX_TO
        jsr match_keyword
        bcc sd_done
        jsr g_num
        rep #$20
        .al
        lda acc
        sta dx1
        sep #$20
        .as
        jsr g_comma
        jsr g_num
        rep #$20
        .al
        lda acc
        sta dy1
        sep #$20
        .as
        jsr line_seg
        rep #$20
        .al
        lda dx1
        sta dx0
        lda dy1
        sta dy0
        sep #$20
        .as
        bra sd_loop
sd_done:
        rts

; BOX <source>,<x1>,<y1>,<x2>,<y2> [,<fill>]
st_box:
        jsr g_num
        lda acc
        sta gsrc
        jsr g_comma
        jsr g_num
        rep #$20
        .al
        lda acc
        sta bx1
        sep #$20
        .as
        jsr g_comma
        jsr g_num
        rep #$20
        .al
        lda acc
        sta by1
        sep #$20
        .as
        jsr g_comma
        jsr g_num
        rep #$20
        .al
        lda acc
        sta bx2
        sep #$20
        .as
        jsr g_comma
        jsr g_num
        rep #$20
        .al
        lda acc
        sta by2
        sep #$20
        .as
        stz gfill
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        bne sb_go
        jsr next_ch
        jsr g_num
        lda acc
        sta gfill
sb_go:
        lda gfill
        bne sb_fill
        ; outline: four edges
        rep #$20
        .al
        lda bx1
        sta dx0
        lda by1
        sta dy0
        lda bx2
        sta dx1
        lda by1
        sta dy1
        sep #$20
        .as
        jsr line_seg                    ; top
        rep #$20
        .al
        lda bx1
        sta dx0
        lda by2
        sta dy0
        lda bx2
        sta dx1
        lda by2
        sta dy1
        sep #$20
        .as
        jsr line_seg                    ; bottom
        rep #$20
        .al
        lda bx1
        sta dx0
        lda by1
        sta dy0
        lda bx1
        sta dx1
        lda by2
        sta dy1
        sep #$20
        .as
        jsr line_seg                    ; left
        rep #$20
        .al
        lda bx2
        sta dx0
        lda by1
        sta dy0
        lda bx2
        sta dx1
        lda by2
        sta dy1
        sep #$20
        .as
        jmp line_seg                    ; right
sb_fill:
        rep #$20
        .al
        lda by2                         ; make by1 <= by2
        sec
        sbc by1
        bpl sb_ford
        lda by1
        pha
        lda by2
        sta by1
        pla
        sta by2
sb_ford:
        lda by1
        sta hy
        sep #$20
        .as
sb_flp:
        rep #$20
        .al
        lda bx1
        sta hx1
        lda bx2
        sta hx2
        sep #$20
        .as
        jsr hline
        rep #$20
        .al
        lda hy
        cmp by2
        bcs sb_fdone
        inc hy
        sep #$20
        .as
        bra sb_flp
sb_fdone:
        sep #$20
        .as
        rts

; CIRCLE <source>,<xc>,<yc>,<radius> [,<fill>]
st_circle:
        jsr g_num
        lda acc
        sta gsrc
        jsr g_comma
        jsr g_num
        rep #$20
        .al
        lda acc
        sta ccx
        sep #$20
        .as
        jsr g_comma
        jsr g_num
        rep #$20
        .al
        lda acc
        sta ccy
        sep #$20
        .as
        jsr g_comma
        jsr g_num
        rep #$20
        .al
        lda acc
        sta crx
        sep #$20
        .as
        stz gfill
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        bne sci_go
        jsr next_ch
        jsr g_num
        lda acc
        sta gfill
sci_go:
        jmp circle_draw

; ======================================================================
; Sprites - VIC-II hardware sprites, BASIC 7.0 style.  They live in the same
; VIC bank 1 as the graphics bitmap, so use them in a GRAPHIC mode.  Each
; sprite's 63-byte shape is a block at $4000 + <vic sprite>*64 in host bank
; $00 (POKE it there, bank 0); the pointer at $47F8+<vic sprite> is set to
; match.  Sprite numbers are 1-8 as in BASIC 7 (VIC hardware 0-7).
; ======================================================================
SPRDATA = $4000
SPRPTR  = $47F8

; calc_spmask - spmask := 1 << spnum.
calc_spmask:
        ldx spnum
        lda #1
csm_lp:
        cpx #0
        beq csm_done
        asl a
        dex
        bra csm_lp
csm_done:
        sta spmask
        rts

; sp_optarg - if a comma follows, consume it and evaluate the next argument
; into acc (carry set); otherwise carry clear.
sp_optarg:
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        beq spo_yes
        clc
        rts
spo_yes:
        jsr next_ch
        jsr g_num
        sec
        rts

; sp_setbit - in the VIC register at tmpptr (bank 0), set bit spmask when acc
; is nonzero, clear it when acc is zero.
sp_setbit:
        lda acc
        beq spb_clr
        ldy #0
        lda [tmpptr],y
        ora spmask
        sta [tmpptr],y
        rts
spb_clr:
        lda spmask
        eor #$FF
        sta sptmp8
        ldy #0
        lda [tmpptr],y
        and sptmp8
        sta [tmpptr],y
        rts

; sp_reg - point tmpptr at bank-0 VIC register $D000+A.
sp_reg:
        rep #$20
        .al
        and #$00FF
        clc
        adc #$D000
        sta tmpptr
        sep #$20
        .as
        stz tmpptr+2
        rts

; SPRITE <n>[,<on>[,<colour>[,<priority>[,<xexp>[,<yexp>[,<mode>]]]]]]
st_sprite:
        jsr g_num
        lda acc
        sec
        sbc #1
        and #7
        sta spnum                       ; VIC sprite 0-7
        jsr calc_spmask
        rep #$20                        ; pointer $47F8+spnum := spnum
        .al
        lda #SPRPTR
        sta tmpptr
        sep #$20
        .as
        stz tmpptr+2
        lda spnum
        ldy spnum
        sta [tmpptr],y
        jsr sp_optarg                   ; on/off -> $D015
        bcc sp_done
        lda #$15
        jsr sp_reg
        jsr sp_setbit
        jsr sp_optarg                   ; colour -> $D027+spnum
        bcc sp_done
        lda acc
        and #$0F
        pha
        lda #$27
        jsr sp_reg
        pla
        ldy spnum
        sta [tmpptr],y
        jsr sp_optarg                   ; priority -> $D01B
        bcc sp_done
        lda #$1B
        jsr sp_reg
        jsr sp_setbit
        jsr sp_optarg                   ; x-expand -> $D01D
        bcc sp_done
        lda #$1D
        jsr sp_reg
        jsr sp_setbit
        jsr sp_optarg                   ; y-expand -> $D017
        bcc sp_done
        lda #$17
        jsr sp_reg
        jsr sp_setbit
        jsr sp_optarg                   ; multicolour -> $D01C
        bcc sp_done
        lda #$1C
        jsr sp_reg
        jsr sp_setbit
sp_done:
        rts

; MOVSPR <n>,<x>,<y> - position sprite n (raw VIC coordinates).
st_movspr:
        jsr g_num
        lda acc
        sec
        sbc #1
        and #7
        sta spnum
        jsr calc_spmask
        jsr g_comma
        jsr g_num
        rep #$20
        .al
        lda acc
        sta spx
        sep #$20
        .as
        jsr g_comma
        jsr g_num
        lda acc
        sta spy
        lda #0                          ; X low, Y at $D000 + 2*spnum
        jsr sp_reg
        lda spnum
        asl a
        tay
        lda spx
        sta [tmpptr],y
        iny
        lda spy
        sta [tmpptr],y
        lda #$10                        ; X bit 8 -> $D010
        jsr sp_reg
        lda spx+1
        and #1
        beq ms_xhc
        ldy #0
        lda [tmpptr],y
        ora spmask
        sta [tmpptr],y
        rts
ms_xhc:
        lda spmask
        eor #$FF
        sta sptmp8
        ldy #0
        lda [tmpptr],y
        and sptmp8
        sta [tmpptr],y
        rts

; SPRCOLOR <mc1>,<mc2> - the two shared multicolour sprite colours.
st_sprcolor:
        jsr g_num
        lda acc
        and #$0F
        sta @l $00d025
        jsr g_comma
        jsr g_num
        lda acc
        and #$0F
        sta @l $00d026
        rts

; ======================================================================
; CHARDEF <screencode>, <row0>, .. , <row7> - redefine one text character.
; The first CHARDEF copies the ROM character set down to RAM at $3000 (in
; VIC bank 0, the text bank) and repoints the VIC there; after that the eight
; row bytes are just written into that character's 8-byte cell.  Values may
; be hex or decimal.  The screen code is the character-generator index, as on
; the MEGA65 (code 1 = "A" in the upper-case set, etc.).
; ======================================================================
CHRBASE = $3000

st_chardef:
        jsr g_num
        lda acc
        sta chd_code
        lda chd_active
        bne chd_have
        jsr chd_setup
chd_have:
        rep #$20                        ; dest = $3000 + code*8
        .al
        lda chd_code
        and #$00FF
        asl a
        asl a
        asl a
        clc
        adc #CHRBASE
        sta tmpptr
        sep #$20
        .as
        stz tmpptr+2
        ldy #0
chd_lp:
        jsr g_comma
        jsr g_num
        lda acc
        sta [tmpptr],y
        iny
        cpy #8
        bcc chd_lp
        rts

; chd_setup - copy the ROM upper-case charset ($D000-$D7FF) into RAM at $3000
; and point the text screen at it.  Interrupts are already disabled (the whole
; interpreter runs with them off), so exposing the character ROM is safe.
chd_setup:
        php                             ; the KERNAL editor may have enabled IRQs;
        sei                             ; block them while I/O is banked out
        lda #$32                        ; expose char ROM: CHAREN=0, KERNAL kept
        sta @l $000001
        rep #$20
        .al
        lda #$D000
        sta srcptr
        lda #CHRBASE
        sta tmpptr
        lda #$0800
        sta gtmpw
        sep #$20
        .as
        stz srcptr+2
        stz tmpptr+2
        ldy #0
chds_lp:
        lda [srcptr],y
        sta [tmpptr],y
        rep #$20
        .al
        inc srcptr
        inc tmpptr
        dec gtmpw
        sep #$20
        .as
        bne chds_lp
        lda #$36                        ; restore banking (BASIC off, I/O on)
        sta @l $000001
        plp                             ; restore the previous interrupt state
        lda #$1C                        ; text $D018: screen $0400, chars $3000
        sta txt_d018
        lda #1
        sta chd_active
        lda ggfx                        ; if in text mode now, switch at once
        bne chds_ret
        lda #$1C
        sta @l $00d018
chds_ret:
        rts

; ======================================================================
; CHAR <source>, <column>, <row>, <string> [, <reverse>] - stamp text into
; the bitmap at character cell (column 0-39, row 0-24), BASIC 7.0 style.  The
; glyphs come from the RAM character set at $3000 (copied from ROM on first
; use, and honouring any CHARDEF), so a CHARDEF'd glyph shows here too.  The
; colour goes into the cell's colour memory - one colour per 8x8 cell, as the
; VIC bitmap requires.
; ======================================================================
st_char:
        jsr g_num
        lda acc
        sta csrc
        jsr g_comma
        jsr g_num
        rep #$20
        .al
        lda acc
        sta ccol
        sep #$20
        .as
        jsr g_comma
        jsr g_num
        lda acc
        sta crow
        jsr g_comma
        jsr eval_str                    ; the text
        stz crvs
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        bne ch_setup
        jsr next_ch
        jsr g_num
        lda acc
        sta crvs
ch_setup:
        lda chd_active                  ; make sure the RAM charset exists
        bne ch_col
        jsr chd_setup
ch_col:
        lda csrc                        ; cell colour byte = source colour + bg
        beq ch_c0
        cmp #1
        beq ch_c1
        cmp #2
        beq ch_c2
        lda gmc2
        bra ch_cset
ch_c0:
        lda gbg
        bra ch_cset
ch_c1:
        lda gfg
        bra ch_cset
ch_c2:
        lda gmc1
ch_cset:
        asl a
        asl a
        asl a
        asl a
        ora gbg
        sta chcolb
        lda crow                        ; chrow40 = crow * 40
        rep #$20
        .al
        and #$00FF
        asl a
        asl a
        asl a
        sta chtmp
        asl a
        asl a
        clc
        adc chtmp
        sta chrow40
        lda sacptr                      ; walk the string through cptr
        sta cptr
        sep #$20
        .as
        lda sacptr+2
        sta cptr+2
        lda saclen
        sta chlen
        ldy #0
ch_loop:
        cpy chlen
        bcs ch_done
        lda [cptr],y
        phy
        jsr petscr
        jsr char_draw
        rep #$20
        .al
        inc ccol
        sep #$20
        .as
        ply
        iny
        bra ch_loop
ch_done:
        rts

; char_draw - stamp one glyph (screen code in A) into the cell at ccol,crow.
char_draw:
        rep #$20
        .al
        and #$00FF
        asl a
        asl a
        asl a                           ; screencode * 8
        clc
        adc #CHRBASE
        sta srcptr                      ; glyph source ($3000 + sc*8)
        lda chrow40
        clc
        adc ccol
        sta chcell                      ; cell = row*40 + col
        asl a
        asl a
        asl a                           ; cell * 8
        clc
        adc #GBITMAP
        sta tmpptr                      ; bitmap destination
        sep #$20
        .as
        stz srcptr+2
        stz tmpptr+2
        ldy #0
cd_cp:
        lda [srcptr],y
        ldx crvs
        beq cd_norev
        eor #$FF
cd_norev:
        sta [tmpptr],y
        iny
        cpy #8
        bcc cd_cp
        rep #$20                        ; colour matrix cell
        .al
        lda chcell
        clc
        adc #GMATRIX
        sta tmpptr
        sep #$20
        .as
        stz tmpptr+2
        lda chcolb
        ldy #0
        sta [tmpptr],y
        rts

; petscr - PETSCII byte in A -> its screen (character-generator) code.
petscr:
        cmp #$20
        bcc ps_c1
        cmp #$40
        bcc ps_ret
        cmp #$60
        bcc ps_s40
        cmp #$80
        bcc ps_s20
        cmp #$A0
        bcc ps_a40
        cmp #$C0
        bcc ps_s40
        sec
        sbc #$80
        rts
ps_c1:
        clc
        adc #$80
        rts
ps_s40:
        sec
        sbc #$40
        rts
ps_s20:
        sec
        sbc #$20
        rts
ps_a40:
        clc
        adc #$40
ps_ret:
        rts

; ======================================================================
; RENUMBER [<newstart>[,<increment>[,<oldstart>]]] - BASIC 7.0 style.  The
; program is stored as source, so this rebuilds it: new line numbers in the
; headers AND rewritten GOTO/GOSUB/THEN/RESTORE targets (whose text length
; changes with the number).  The new program is assembled in the free scratch
; bank and copied back.  Lines below <oldstart> keep their numbers; the rest
; are renumbered from <newstart> in steps of <increment>.  Direct mode only.
; ======================================================================
RENUM_BANK = $05

st_renumber:
        lda running
        beq rn_notrun
        lda #ERR_SYN                    ; renumbering a running program corrupts it
        jmp error
rn_notrun:
        rep #$20                        ; defaults: 10, 10, 0
        .al
        lda #10
        sta newstart
        sta increment
        stz oldstart
        sep #$20
        .as
        jsr skip_spaces
        lda [txtptr]
        beq rn_args_done
        cmp #':'
        beq rn_args_done
        jsr eval
        jsr acc_to_int
        rep #$20
        .al
        lda acc
        sta newstart
        sep #$20
        .as
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        bne rn_args_done
        jsr next_ch
        jsr eval
        jsr acc_to_int
        rep #$20
        .al
        lda acc
        sta increment
        sep #$20
        .as
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        bne rn_args_done
        jsr next_ch
        jsr eval
        jsr acc_to_int
        rep #$20
        .al
        lda acc
        sta oldstart
        sep #$20
        .as
rn_args_done:
        rep #$20
        .al
        lda increment
        sep #$20                        ; back to 8-bit before the branch; Z survives
        .as
        bne rn_incok
        lda #ERR_SYN
        jmp error
rn_incok:
        rep #$20
        .al
        lda #0                          ; output cursor -> scratch bank :0000
        sta rnout
        lda #PROG_BASE                  ; input -> first line record
        sta rnin
        stz rnk
        sep #$20
        .as
        lda #RENUM_BANK
        sta rnout+2
        lda #SR_BANK
        sta rnin+2
        jsr save_txt                    ; rn_src reuses txtptr; keep the caller's

rn_line:
        lda [rnin]
        bne rn_line_go
        jmp rn_finish                   ; end of program
rn_line_go:
        ldy #1                          ; old line number
        rep #$20
        .al
        lda [rnin],y
        sta rnold
        cmp oldstart
        sep #$20
        .as
        bcc rn_keep                     ; below oldstart: keep the number
        rep #$20                        ; renumbered: newstart + rnk*increment
        .al
        lda rnk
        sta rncalck
        sep #$20
        .as
        jsr rn_calcnew
        rep #$20
        .al
        lda rncalcv
        sta rnnew2
        inc rnk
        sep #$20
        .as
        bra rn_emit_line
rn_keep:
        rep #$20
        .al
        lda rnold
        sta rnnew2
        sep #$20
        .as
rn_emit_line:
        rep #$20                        ; remember where this line's length goes
        .al
        lda rnout
        sta rnlenpos
        sep #$20
        .as
        lda rnout+2
        sta rnlenpos+2
        lda #0                          ; placeholder length byte
        jsr rn_emit
        lda rnnew2                      ; new line number
        jsr rn_emit
        lda rnnew2+1
        jsr rn_emit
        rep #$20                        ; scan the source at rnin+3
        .al
        lda rnin
        clc
        adc #3
        sta txtptr
        sep #$20
        .as
        lda #SR_BANK
        sta txtptr+2
        stz rnprev
        jsr rn_src                      ; copy source, remap targets, emit the 0
        rep #$20                        ; backfill the length = rnout - rnlenpos
        .al
        lda rnout
        sec
        sbc rnlenpos
        sep #$20
        .as
        ldy #0
        sta [rnlenpos]
        lda [rnin]                      ; advance to the next input line
        rep #$20
        .al
        and #$00FF
        clc
        adc rnin
        sta rnin
        sep #$20
        .as
        jmp rn_line
rn_finish:
        lda #0                          ; a zero length ends the program
        jsr rn_emit
        rep #$30                        ; copy scratch bank -> program bank
        .al
        .xl
        ldx #0
        ldy #0
        lda rnout
        dec a
        mvn RENUM_BANK, SR_BANK
        sep #$30
        .as
        .xs
        lda #INTERP_BANK                ; MVN left DBR at SR_BANK
        pha
        plb
        jmp rest_txt                    ; restore the caller's text pointer

; rn_calcnew - rncalcv := newstart + rncalck * increment.
rn_calcnew:
        rep #$20
        .al
        lda rncalck
        sta mscr
        lda increment
        sta mscr+2
        sep #$20
        .as
        jsr umul16
        rep #$20
        .al
        lda mscr+4
        clc
        adc newstart
        sta rncalcv
        sep #$20
        .as
        rts

; rn_emit - write A to the scratch bank at rnout and advance.
rn_emit:
        ldy #0
        sta [rnout],y
        rep #$20
        .al
        inc rnout
        sep #$20
        .as
        rts

; rn_map - rnnew := the new number for target line rntgt (unchanged if the
; line does not exist or is below oldstart).
rn_map:
        rep #$20
        .al
        lda #PROG_BASE
        sta mlptr
        stz rnk2
        sep #$20
        .as
        lda #SR_BANK
        sta mlptr+2
rm_lp:
        lda [mlptr]
        bne rm_go
        rep #$20
        .al
        lda rntgt
        sta rnnew
        sep #$20
        .as
        rts
rm_go:
        ldy #1
        rep #$20
        .al
        lda [mlptr],y
        cmp rntgt
        sep #$20
        .as
        beq rm_found
        rep #$20
        .al
        lda [mlptr],y
        cmp oldstart
        bcc rm_noinc
        inc rnk2
rm_noinc:
        sep #$20
        .as
        lda [mlptr]
        rep #$20
        .al
        and #$00FF
        clc
        adc mlptr
        sta mlptr
        sep #$20
        .as
        jmp rm_lp
rm_found:
        rep #$20
        .al
        lda rntgt
        cmp oldstart
        sep #$20
        .as
        bcs rm_renum
        rep #$20
        .al
        lda rntgt
        sta rnnew
        sep #$20
        .as
        rts
rm_renum:
        rep #$20
        .al
        lda rnk2
        sta rncalck
        sep #$20
        .as
        jsr rn_calcnew
        rep #$20
        .al
        lda rncalcv
        sta rnnew
        sep #$20
        .as
        rts

; rn_readnum - parse decimal digits at txtptr into rntgt, advancing txtptr.
rn_readnum:
        rep #$20
        .al
        stz rntgt
        sep #$20
        .as
rrn_lp:
        lda [txtptr]
        jsr is_digit
        bcc rrn_done
        sec
        sbc #'0'
        rep #$20
        .al
        and #$00FF
        sta rntmp2
        lda rntgt
        asl a
        sta rntmp
        asl a
        asl a
        clc
        adc rntmp
        clc
        adc rntmp2
        sta rntgt
        sep #$20
        .as
        jsr next_ch
        bra rrn_lp
rrn_done:
        rts

; rn_emit_dec - emit the decimal digits of ednum.
rn_emit_dec:
        stz edidx
        stz edlead
red_lp:
        lda edidx
        cmp #5
        bcs red_done
        asl a
        tax
        ldy #0
red_sub:
        rep #$20
        .al
        lda ednum
        cmp rn_pow10,x
        bcc red_subdone
        sec
        sbc rn_pow10,x
        sta ednum
        sep #$20
        .as
        iny
        bra red_sub
red_subdone:
        sep #$20
        .as
        cpy #0
        bne red_emit
        lda edlead
        bne red_emit
        lda edidx
        cmp #4
        beq red_emit
        bra red_next
red_emit:
        lda #1
        sta edlead
        tya
        clc
        adc #'0'
        jsr rn_emit
red_next:
        inc edidx
        bra red_lp
red_done:
        rts
rn_pow10:
        .word 10000, 1000, 100, 10, 1

; rn_src - copy one line's source at txtptr to the scratch bank, remapping
; GOTO/GOSUB/THEN/RESTORE targets, and emit the trailing zero.
rn_src:
rns_lp:
        lda [txtptr]
        bne rns_go
        lda #0                          ; end of source
        jmp rn_emit
rns_go:
        cmp #'"'
        bne rns_notstr
        jmp rns_str
rns_notstr:
        lda rnprev
        bne rns_copy                     ; mid-word: no keyword can start here
        rep #$20
        .al
        lda txtptr
        sta kwsave
        sep #$20
        .as
        lda txtptr+2
        sta kwsave+2
        ldx #KIDX_REM
        jsr match_keyword
        bcs rns_rem
        ldx #KIDX_GOTO
        jsr match_keyword
        bcs rns_ref
        ldx #KIDX_GOSUB
        jsr match_keyword
        bcs rns_ref
        ldx #KIDX_THEN
        jsr match_keyword
        bcs rns_ref
        ldx #KIDX_RESTORE
        jsr match_keyword
        bcs rns_ref
rns_copy:
        lda [txtptr]
        jsr rn_emit
        lda [txtptr]
        jsr rn_setprev
        jsr next_ch
        bra rns_lp
rns_ref:
        jsr rn_emit_range               ; copy the keyword itself
rns_ref_sp:
        lda [txtptr]                    ; copy any spaces after it
        cmp #32
        bne rns_ref_num
        jsr rn_emit
        jsr next_ch
        bra rns_ref_sp
rns_ref_num:
        lda [txtptr]
        jsr is_digit
        bcc rns_ref_none                 ; a name (SUB target) or nothing: leave it
        jsr rn_readnum                  ; rntgt = old target
        jsr rn_map                      ; rnnew = new target
        rep #$20
        .al
        lda rnnew
        sta ednum
        sep #$20
        .as
        jsr rn_emit_dec
        lda #1
        sta rnprev
        jmp rns_lp
rns_ref_none:
        stz rnprev
        jmp rns_lp
rns_rem:
        jsr rn_emit_range               ; REM: copy the rest of the line verbatim
rns_rem_lp:
        lda [txtptr]
        bne rns_rem_c
        jmp rns_lp
rns_rem_c:
        jsr rn_emit
        jsr next_ch
        bra rns_rem_lp
rns_str:
        lda [txtptr]                    ; copy a "..." literal whole
        jsr rn_emit
        jsr next_ch
rns_str_lp:
        lda [txtptr]
        bne rns_str_c
        jmp rns_lp
rns_str_c:
        cmp #'"'
        beq rns_str_end
        jsr rn_emit
        jsr next_ch
        bra rns_str_lp
rns_str_end:
        lda [txtptr]
        jsr rn_emit
        jsr next_ch
        stz rnprev
        jmp rns_lp

; rn_setprev - rnprev := 1 if A is alphanumeric, else 0.
rn_setprev:
        jsr is_alnum
        bcc rsp_no
        lda #1
        sta rnprev
        rts
rsp_no:
        stz rnprev
        rts

; rn_emit_range - copy the bytes from kwsave up to (not including) txtptr.
rn_emit_range:
        rep #$20
        .al
        lda kwsave
        cmp txtptr
        sep #$20
        .as
        beq rer_done
        lda [kwsave]
        jsr rn_emit
        rep #$20
        .al
        inc kwsave
        sep #$20
        .as
        bra rn_emit_range
rer_done:
        rts

; ======================================================================
; DATA / READ / RESTORE.  The data pointer walks the program text directly
; (no separate compiled table): dlptr is the current line record, dptr the
; resume position within it, d_active says whether we are between items of a
; DATA statement.  READ borrows txtptr to scan, then restores it.  RESTORE
; with a line number re-aims the pointer at the first DATA at or after it.
; ======================================================================

; DATA - a no-op at run time; skip its items to the next ':' or line end.
st_data:
        jmp data_skipstmt

; data_reset - aim the pointer at the start of the program (RUN/CLR/NEW).
data_reset:
        rep #$20
        .al
        lda #PROG_BASE
        sta dlptr
        clc
        adc #3
        sta dptr
        sep #$20
        .as
        lda #SR_BANK
        sta dlptr+2
        sta dptr+2
        stz d_active
        rts

; data_skipstmt - advance txtptr past the current statement, stopping at a
; ':' or the line's zero terminator; quoted strings are stepped over whole.
data_skipstmt:
        lda [txtptr]
        beq dss_done
        cmp #':'
        beq dss_done
        cmp #'"'
        beq dss_str
        jsr next_ch
        bra data_skipstmt
dss_str:
        jsr next_ch
dss_slp:
        lda [txtptr]
        beq dss_done
        cmp #'"'
        beq dss_sq
        jsr next_ch
        bra dss_slp
dss_sq:
        jsr next_ch
        bra data_skipstmt
dss_done:
        rts

; data_nextline - dlptr += its length; txtptr := dlptr source (dlptr+3).
data_nextline:
        lda [dlptr]
        rep #$20
        .al
        and #$00FF
        clc
        adc dlptr
        sta dlptr
        clc
        adc #3
        sta txtptr
        sep #$20
        .as
        lda #SR_BANK
        sta txtptr+2
        rts

; find_data_stmt - from txtptr (a statement-scan position in dlptr's line),
; find the next DATA statement.  Leaves txtptr just past DATA, d_active = 1;
; ?OUT OF DATA if the program ends first.
find_data_stmt:
fds_line:
        lda [dlptr]
        bne fds_stmt
        lda #ERR_DATA
        jmp error
fds_stmt:
        jsr skip_spaces
        lda [txtptr]
        beq fds_nextline
        cmp #':'
        bne fds_check
        jsr next_ch
        bra fds_stmt
fds_check:
        ldx #KIDX_DATA
        jsr match_keyword
        bcs fds_found
        jsr data_skipstmt
        lda [txtptr]
        cmp #':'
        bne fds_nextline
        jsr next_ch
        bra fds_stmt
fds_found:
        lda #1
        sta d_active
        rts
fds_nextline:
        jsr data_nextline
        bra fds_line

; data_locate - make txtptr point at the next data item's first character,
; advancing the data pointer state as needed.
data_locate:
        rep #$20
        .al
        lda dptr
        sta txtptr
        sep #$20
        .as
        lda dptr+2
        sta txtptr+2
        lda d_active
        beq dl_find
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        beq dl_comma
        cmp #':'
        beq dl_endstmt
        jsr data_nextline               ; end of line: move to the next
        stz d_active
        bra dl_find
dl_endstmt:
        jsr next_ch
        stz d_active
        bra dl_find
dl_comma:
        jsr next_ch
        jmp skip_spaces
dl_find:
        jsr find_data_stmt
        jmp skip_spaces

; read_data_num - parse a numeric data item at txtptr into the FAC.
read_data_num:
        jsr skip_spaces
        lda [txtptr]
        cmp #'-'
        beq rdn_neg
        cmp #'+'
        bne rdn_pos
        jsr next_ch
rdn_pos:
        jmp ep_dec
rdn_neg:
        jsr next_ch
        jsr ep_dec
        jmp facc_neg

; read_data_str - a string data item at txtptr into the string accumulator.
read_data_str:
        jsr skip_spaces
        lda [txtptr]
        cmp #'"'
        beq rds_quoted
        rep #$20
        .al
        lda txtptr
        sta sacptr
        sep #$20
        .as
        lda txtptr+2
        sta sacptr+2
        ldy #0
rds_ulp:
        lda [txtptr]
        beq rds_uend
        cmp #','
        beq rds_uend
        cmp #':'
        beq rds_uend
        iny
        jsr next_ch
        bra rds_ulp
rds_uend:
        sty saclen
        rts
rds_quoted:
        jsr next_ch
        rep #$20
        .al
        lda txtptr
        sta sacptr
        sep #$20
        .as
        lda txtptr+2
        sta sacptr+2
        ldy #0
rds_qlp:
        lda [txtptr]
        beq rds_qend
        cmp #'"'
        beq rds_qend
        iny
        jsr next_ch
        bra rds_qlp
rds_qend:
        sty saclen
        lda [txtptr]
        cmp #'"'
        bne rds_qret
        jsr next_ch
rds_qret:
        rts

; data_fetch - read one item (numeric -> FAC, string -> sacc), per lvtype,
; borrowing txtptr and updating the data pointer state.
data_fetch:
        rep #$20
        .al
        lda txtptr
        sta rdsave
        sep #$20
        .as
        lda txtptr+2
        sta rdsave+2
        jsr data_locate
        lda lvtype
        cmp #2
        beq df_str
        jsr read_data_num
        bra df_save
df_str:
        jsr read_data_str
df_save:
        rep #$20
        .al
        lda txtptr
        sta dptr
        sep #$20
        .as
        lda txtptr+2
        sta dptr+2
        lda #1
        sta d_active
        rep #$20
        .al
        lda rdsave
        sta txtptr
        sep #$20
        .as
        lda rdsave+2
        sta txtptr+2
        rts

; READ <var>[,<var>]...
st_read:
rdr_loop:
        jsr skip_spaces
        jsr get_lvalue
        lda curtype
        sta lvtype
        rep #$20
        .al
        lda varptr
        sta lvsave
        sep #$20
        .as
        lda varptr+2
        sta lvsave+2
        jsr data_fetch
        lda lvtype
        cmp #2
        beq rdr_str
        jsr sl_restore
        jsr var_store
        bra rdr_after
rdr_str:
        jsr sl_restore
        jsr str_assign
rdr_after:
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        bne rdr_done
        jsr next_ch
        bra rdr_loop
rdr_done:
        rts

; RESTORE [<line>]
st_restore:
        jsr skip_spaces
        lda [txtptr]
        beq rst_all
        cmp #':'
        beq rst_all
        jsr eval
        jsr acc_to_int
        rep #$20
        .al
        lda acc
        sta tmpw
        sep #$20
        .as
        jsr find_line                   ; tmpptr = record at or after the line
        rep #$20
        .al
        lda tmpptr
        sta dlptr
        sep #$20
        .as
        lda #SR_BANK
        sta dlptr+2
        bra rst_set
rst_all:
        rep #$20
        .al
        lda #PROG_BASE
        sta dlptr
        sep #$20
        .as
        lda #SR_BANK
        sta dlptr+2
rst_set:
        rep #$20
        .al
        lda dlptr
        clc
        adc #3
        sta dptr
        sep #$20
        .as
        lda #SR_BANK
        sta dptr+2
        stz d_active
        rts

; ======================================================================
; Variables - 26 words at $02:8000, reached long.
; ======================================================================
; ----------------------------------------------------------------------
; get_var - parse a variable reference at txtptr and select it.
;
; A name is a letter, an optional second letter or digit (only the first
; two characters are significant; further letters/digits are consumed and
; ignored), and an optional type suffix: % integer, $ string, none float.
; The type is folded into the two name bytes the Commodore way, so A, A%
; and A$ are three different variables.  Sets curname, curtype and - via
; find_var - varptr/varoff, creating the entry if it is new.
; ----------------------------------------------------------------------
; get_var - parse a name and select the SIMPLE variable (creating it).
get_var:
        jsr parse_name
        jmp find_var

; get_lvalue - parse a name and select the variable OR array element it
; refers to.  An immediately-following '(' means an array reference.
get_lvalue:
        jsr parse_name
        jsr skip_spaces
        lda [txtptr]
        cmp #'('
        bne gl_simple
        jmp get_arr
gl_simple:
        jmp find_var

; parse_name - read a name and type suffix, setting curname and curtype.
; Consumes the name (and % / $) but does not select storage.
parse_name:
        lda [txtptr]
        jsr upcase
        jsr is_alpha
        bcs gv_c1
        lda #ERR_SYN
        jmp error
gv_c1:
        sta curname                     ; name byte 0 = first letter
        jsr next_ch
        lda [txtptr]
        jsr upcase
        jsr is_alnum
        bcc gv_one                      ; single-character name
        sta curname+1                   ; name byte 1 = second character
        jsr next_ch
gv_more:
        lda [txtptr]                    ; discard any further name characters
        jsr is_alnum
        bcc gv_type
        jsr next_ch
        bra gv_more
gv_one:
        lda #0
        sta curname+1
gv_type:
        lda #0
        sta curtype
        lda [txtptr]
        cmp #'%'
        beq gv_int
        cmp #'$'
        beq gv_str
        rts
gv_int:
        lda #1
        sta curtype
        lda curname                     ; integer: high bit of BOTH name bytes
        ora #$80
        sta curname
        lda curname+1
        ora #$80
        sta curname+1
        jsr next_ch
        rts
gv_str:
        lda #2
        sta curtype
        lda curname+1                   ; string: high bit of the second byte
        ora #$80
        sta curname+1
        jsr next_ch
        rts

; ----------------------------------------------------------------------
; find_var - locate curname in the variable table, or create it.  The
; table is a run of VARENT-byte entries in bank VAR_BANK: two name bytes
; then five value bytes.  Sets varoff (offset of the value bytes) and
; varptr (a long pointer to them).
; ----------------------------------------------------------------------
find_var:
        rep #$20
        .al
        lda #0
        sta srcptr                      ; search pointer low 16 = table start
        sta tmpw                        ; tmpw = current entry offset
        sep #$20
        .as
        lda #VAR_BANK
        sta srcptr+2
fv_loop:
        rep #$20
        .al
        lda tmpw
        cmp vartop
        sep #$20
        .as
        bcs fv_create                   ; reached the end: not found
        ldy #0
        lda [srcptr],y
        cmp curname
        bne fv_next
        ldy #1
        lda [srcptr],y
        cmp curname+1
        bne fv_next
        jsr fv_setptr                   ; matched
        rts
fv_next:
        rep #$20
        .al
        lda srcptr
        clc
        adc #VARENT
        sta srcptr
        lda tmpw
        clc
        adc #VARENT
        sta tmpw
        sep #$20
        .as
        bra fv_loop

fv_create:
        rep #$20
        .al
        lda vartop
        clc
        adc #VARENT
        cmp strtop              ; new vartop must stay below the heap bottom
        sep #$20
        .as
        bcc fv_room
        lda #ERR_MEM
        jmp error
fv_room:
        ; srcptr already points at VAR_BANK:vartop (tmpw == vartop here)
        ldy #0
        lda curname
        sta [srcptr],y
        ldy #1
        lda curname+1
        sta [srcptr],y
        lda #0
        ldy #2
fv_zero:
        sta [srcptr],y
        iny
        cpy #VARENT
        bcc fv_zero
        jsr fv_setptr
        rep #$20
        .al
        lda vartop
        clc
        adc #VARENT
        sta vartop
        sep #$20
        .as
        rts

; fv_setptr - value bytes are two past the current entry (srcptr/tmpw).
fv_setptr:
        rep #$20
        .al
        lda tmpw
        clc
        adc #2
        sta varoff
        lda srcptr
        clc
        adc #2
        sta varptr
        sep #$20
        .as
        lda #VAR_BANK
        sta varptr+2
        rts

; ----------------------------------------------------------------------
; set_varptr - rebuild varptr from a saved varoff.  Used by the assignment
; statements after evaluating the right-hand side (which moves varptr), and
; by NEXT to reselect the loop variable.
; ----------------------------------------------------------------------
set_varptr:
        rep #$20
        .al
        lda varoff
        sta varptr
        sep #$20
        .as
        lda #VAR_BANK
        sta varptr+2
        rts

; ----------------------------------------------------------------------
; var_load / var_store - move a 16-bit value between acc and the selected
; variable.  Float and integer variables share this 16-bit path for now;
; Stage 2 replaces the float path with a 5-byte value.
; ----------------------------------------------------------------------
; var_load - unpack the 5-byte stored float into the FAC.
var_load:
        ldy #0
        lda [varptr],y
        sta facexp
        ldy #1
        lda [varptr],y
        sta facm
        ldy #2
        lda [varptr],y
        sta facm+1
        ldy #3
        lda [varptr],y
        sta facm+2
        ldy #4
        lda [varptr],y
        sta facsgn              ; carries the sign in bit 7
        and #$7F
        ora #$80                ; restore the implied leading 1
        sta facm+3
        lda facsgn
        and #$80
        sta facsgn
        rts

; var_store - pack the FAC into the 5-byte stored form.  Integer (%)
; variables truncate first; the target's type is in its name bytes.
var_store:
        ; Simple variables live below vartop; array elements live up in the
        ; heap (>= strtop > vartop).  Offset >= vartop means an array element,
        ; whose type is in curtype (there is no name at the element).
        rep #$20
        .al
        lda varptr
        cmp vartop
        sep #$20
        .as
        bcs vs_arrtype
        rep #$20
        .al
        lda varptr
        dec a
        dec a
        sta tmpptr
        sep #$20
        .as
        lda varptr+2
        sta tmpptr+2
        ldy #0
        lda [tmpptr],y
        and #$80
        beq vs_store            ; name byte 0 high bit clear -> not integer
        ldy #1
        lda [tmpptr],y
        and #$80
        beq vs_store            ; name byte 1 high bit clear -> string, not integer
        jsr facc_trunc
        bra vs_store
vs_arrtype:
        lda curtype
        cmp #1
        bne vs_store            ; not an integer element
        jsr facc_trunc
vs_store:
        ldy #0
        lda facexp
        sta [varptr],y
        ldy #1
        lda facm
        sta [varptr],y
        ldy #2
        lda facm+1
        sta [varptr],y
        ldy #3
        lda facm+2
        sta [varptr],y
        ldy #4
        lda facm+3
        and #$7F                ; drop the leading-1 bit
        ora facsgn              ; store the sign in its place
        sta [varptr],y
        rts

; ----------------------------------------------------------------------
; clr_vars - empty the variable table.  RUN and NEW clear variables.
; ----------------------------------------------------------------------
clr_vars:
        rep #$20
        .al
        lda #0
        sta vartop
        sta arrhead             ; no arrays yet (empty linked list)
        lda #STR_TOP
        sta strtop              ; arrays + string heap start empty at the top
        sep #$20
        .as
        jsr data_reset          ; RUN/CLR/NEW also rewind the DATA pointer
        rts

; ======================================================================
; Strings
;
; A string VALUE, while being evaluated, is a descriptor: saclen (a length)
; and sacptr (a 24-bit pointer to the bytes).  The bytes live in the
; program text for a literal, or in the string heap for anything built at
; run time.  The heap sits at the top of VAR_BANK and grows downward from
; STR_TOP toward the variable table; meeting it is ?OUT OF MEMORY.  There
; is no garbage collector - every assignment and concatenation allocates,
; which suits a memory stress test.
;
; A string VARIABLE keeps the descriptor in its five value bytes as
; [length, addr-lo, addr-hi, 0, 0]; the bytes themselves are in the heap.
; ======================================================================

; str_alloc - reserve A bytes of heap; returns the start address in sptmp
; (the bank is VAR_BANK).  A length of zero returns a harmless pointer.
str_alloc:
        sta sptmp
        lda #0
        sta sptmp+1
        rep #$20
        .al
        lda strtop
        sec
        sbc sptmp               ; strtop - len
        sta strtop              ; new top is one byte below the new block
        inc a
        sta sptmp               ; start = strtop - len + 1
        lda strtop
        cmp vartop
        sep #$20
        .as
        bcc sal_oom
        beq sal_oom
        rts
sal_oom:
        lda #ERR_MEM
        jmp error

; str_lit - the accumulator points at a "..." literal in the program text.
; txtptr is on the opening quote.
str_lit:
        jsr next_ch                     ; past the opening quote
        rep #$20
        .al
        lda txtptr
        sta sacptr
        sep #$20
        .as
        lda txtptr+2
        sta sacptr+2
        ldy #0
sli_cnt:
        lda [txtptr]
        beq sli_end
        cmp #'"'
        beq sli_end
        iny
        jsr next_ch
        bra sli_cnt
sli_end:
        sty saclen
        lda [txtptr]
        cmp #'"'
        bne sli_ret
        jsr next_ch                     ; past the closing quote
sli_ret:
        rts

; str_var - load a string variable's descriptor into the accumulator.
str_var:
        jsr get_lvalue
        lda curtype
        cmp #2
        beq stv_ok
        lda #ERR_TYPE
        jmp error
stv_ok:
        lda curname             ; TI$ is a reserved string name
        cmp #'T'
        bne stv_load
        lda curname+1
        cmp #'I'|$80
        bne stv_load
        jmp fn_tis
stv_load:
        ldy #0
        lda [varptr],y
        sta saclen
        rep #$20
        .al
        ldy #1
        lda [varptr],y                  ; address low+high in one read
        sta sacptr
        sep #$20
        .as
        lda #VAR_BANK
        sta sacptr+2
        rts

; str_prim - evaluate one string primary into the accumulator.
str_prim:
        jsr skip_spaces
        ldx #KIDX_CHRS
        jsr match_keyword
        bcs sp_chrs
        ldx #KIDX_LEFTS
        jsr match_keyword
        bcs sp_lefts
        ldx #KIDX_RIGHTS
        jsr match_keyword
        bcs sp_rights
        ldx #KIDX_MIDS
        jsr match_keyword
        bcs sp_mids
        ldx #KIDX_STRS
        jsr match_keyword
        bcs sp_strs
        ldx #KIDX_HEXS
        jsr match_keyword
        bcs sp_hexs
        lda [txtptr]
        cmp #'"'
        bne sp_notlit
        jmp str_lit
sp_notlit:
        jsr is_alpha
        bcs str_var
        lda #ERR_TYPE
        jmp error
sp_chrs:   jmp fn_chrs
sp_lefts:  jmp fn_lefts
sp_rights: jmp fn_rights
sp_mids:   jmp fn_mids
sp_strs:   jmp fn_strs
sp_hexs:   jmp fn_hexs

; eval_str - evaluate a string expression (primaries joined by +).
eval_str:
        jsr str_prim
esr_loop:
        jsr skip_spaces
        lda [txtptr]
        cmp #'+'
        bne esr_done
        jsr next_ch
        lda saclen                      ; move the running result to sarg
        sta sarglen
        rep #$20
        .al
        lda sacptr
        sta sargptr
        sep #$20
        .as
        lda sacptr+2
        sta sargptr+2
        jsr str_prim                    ; next primary -> sacc
        jsr str_concat                  ; sarg + sacc -> sacc
        bra esr_loop
esr_done:
        rts

; str_concat - accumulator := sarg followed by sacc.
str_concat:
        lda sarglen
        clc
        adc saclen
        bcs sco_long                    ; result would exceed 255 bytes
        jsr str_alloc                   ; A = total length; sptmp = destination
        rep #$20
        .al
        lda sptmp
        sta tmpptr
        sep #$20
        .as
        lda #VAR_BANK
        sta tmpptr+2
        ldy #0
sco_cp1:
        cpy sarglen
        beq sco_cp1d
        lda [sargptr],y
        sta [tmpptr],y
        iny
        bra sco_cp1
sco_cp1d:
        lda sarglen                     ; advance the destination by sarglen
        rep #$20
        .al
        and #$00FF
        clc
        adc tmpptr
        sta tmpptr
        sep #$20
        .as
        ldy #0
sco_cp2:
        cpy saclen
        beq sco_cp2d
        lda [sacptr],y
        sta [tmpptr],y
        iny
        bra sco_cp2
sco_cp2d:
        lda sarglen
        clc
        adc saclen
        sta saclen
        rep #$20
        .al
        lda sptmp
        sta sacptr
        sep #$20
        .as
        lda #VAR_BANK
        sta sacptr+2
        rts
sco_long:
        lda #ERR_LONG
        jmp error

; str_assign - copy the accumulator into a fresh heap block and store the
; descriptor into the selected variable [varptr].
str_assign:
        lda saclen
        beq sas_empty
        jsr str_alloc                   ; A = len; sptmp = destination
        rep #$20
        .al
        lda sptmp
        sta tmpptr
        sep #$20
        .as
        lda #VAR_BANK
        sta tmpptr+2
        ldy #0
sas_cp:
        cpy saclen
        beq sas_desc
        lda [sacptr],y
        sta [tmpptr],y
        iny
        bra sas_cp
sas_desc:
        ldy #0
        lda saclen
        sta [varptr],y
        rep #$20
        .al
        ldy #1
        lda sptmp
        sta [varptr],y                  ; address low+high
        sep #$20
        .as
        ldy #3
        lda #0
        sta [varptr],y
        ldy #4
        sta [varptr],y
        rts
sas_empty:
        lda #0
        ldy #0
sas_ez:
        sta [varptr],y
        iny
        cpy #5
        bcc sas_ez
        rts

; str_print - print the accumulator string (kout preserves X and Y).
str_print:
        ldy #0
spr_loop:
        cpy saclen
        beq spr_done
        lda [sacptr],y
        jsr kout
        iny
        bra spr_loop
spr_done:
        rts

; str_compare - compare sarg against sacc.  A = 0 (equal), $FF (sarg <
; sacc) or 1 (sarg > sacc); the shorter string is smaller when it is a
; prefix of the longer.
str_compare:
        ldy #0
scmp_loop:
        cpy sarglen
        bne scmp_ahas
        cpy saclen
        beq scmp_eq                     ; both exhausted -> equal
        bra scmp_lt                     ; sarg is a shorter prefix
scmp_ahas:
        cpy saclen
        beq scmp_gt                     ; sacc exhausted, sarg longer
        lda [sargptr],y
        cmp [sacptr],y
        bcc scmp_lt
        bne scmp_gt
        iny
        bra scmp_loop
scmp_eq:
        lda #0
        rts
scmp_lt:
        lda #$FF
        rts
scmp_gt:
        lda #1
        rts

; sniff_str - does the expression at txtptr denote a string?  Returns carry
; set if so, and consumes no input.
sniff_str:
        rep #$20
        .al
        lda txtptr
        sta sptmp                       ; save the text pointer
        sep #$20
        .as
        lda txtptr+2
        pha
        jsr skip_spaces
        lda [txtptr]
        cmp #'"'
        beq snf_yes
        jsr is_alpha
        bcc snf_no
        jsr next_ch
snf_run:
        lda [txtptr]
        jsr is_alnum
        bcc snf_chk
        jsr next_ch
        bra snf_run
snf_chk:
        lda [txtptr]
        cmp #'$'
        beq snf_yes
snf_no:
        clc
        bra snf_fin
snf_yes:
        sec
snf_fin:
        pla                             ; restore txtptr (carry is preserved)
        sta txtptr+2
        rep #$20
        .al
        lda sptmp
        sta txtptr
        sep #$20
        .as
        rts

; eval_strcmp - a string comparison, the one place a bare string is allowed
; in a numeric expression.  Leaves 1.0 or 0.0 in the FAC.
eval_strcmp:
        jsr eval_str                    ; left operand -> sacc
        lda saclen
        sta sarglen
        rep #$20
        .al
        lda sacptr
        sta sargptr
        sep #$20
        .as
        lda sacptr+2
        sta sargptr+2
        jsr skip_spaces
        lda [txtptr]
        cmp #'='
        beq esc_eq
        cmp #'<'
        beq esc_lt
        cmp #'>'
        beq esc_gt
        lda #ERR_TYPE
        jmp error
esc_eq:
        jsr next_ch
        jsr eval_str
        jsr str_compare
        beq esc_true
        bra esc_false
esc_lt:
        jsr next_ch
        lda [txtptr]
        cmp #'='
        beq esc_le
        cmp #'>'
        beq esc_ne
        jsr eval_str
        jsr str_compare
        bmi esc_true
        bra esc_false
esc_le:
        jsr next_ch
        jsr eval_str
        jsr str_compare
        bmi esc_true
        beq esc_true
        bra esc_false
esc_ne:
        jsr next_ch
        jsr eval_str
        jsr str_compare
        bne esc_true
        bra esc_false
esc_gt:
        jsr next_ch
        lda [txtptr]
        cmp #'='
        beq esc_ge
        jsr eval_str
        jsr str_compare
        beq esc_false
        bmi esc_false
        bra esc_true
esc_ge:
        jsr next_ch
        jsr eval_str
        jsr str_compare
        bmi esc_false
        bra esc_true
esc_true:
        jmp ev_true
esc_false:
        jmp ev_false

; ----------------------------------------------------------------------
; String and numeric functions.
; ----------------------------------------------------------------------
func_open:
        jsr skip_spaces
        lda [txtptr]
        cmp #'('
        beq fo_ok
        lda #ERR_SYN
        jmp error
fo_ok:
        jsr next_ch
        rts
func_comma:
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        beq fcm_ok
        lda #ERR_SYN
        jmp error
fcm_ok:
        jsr next_ch
        rts
func_close:
        jsr skip_spaces
        lda [txtptr]
        cmp #')'
        beq fcl_ok
        lda #ERR_SYN
        jmp error
fcl_ok:
        jsr next_ch
        rts

; func_str_arg - parse ( <string> ), result in the accumulator.
func_str_arg:
        jsr func_open
        jsr eval_str
        jmp func_close

; str_save_arg - move the accumulator into the second operand slot.
str_save_arg:
        lda saclen
        sta sarglen
        rep #$20
        .al
        lda sacptr
        sta sargptr
        sep #$20
        .as
        lda sacptr+2
        sta sargptr+2
        rts

; substr - accumulator := sarg[fsign .. fsign+A-1] (A = length).  The caller
; has clamped both to sarg's bounds.
substr:
        sta fdigix
        jsr str_alloc                   ; A = length -> sptmp = destination
        rep #$20
        .al
        lda sptmp
        sta tmpptr
        sep #$20
        .as
        lda #VAR_BANK
        sta tmpptr+2
        lda fsign                       ; source = sargptr + fsign
        rep #$20
        .al
        and #$00FF
        clc
        adc sargptr
        sta srcptr
        sep #$20
        .as
        lda sargptr+2
        sta srcptr+2
        ldy #0
sub_cp:
        cpy fdigix
        beq sub_done
        lda [srcptr],y
        sta [tmpptr],y
        iny
        bra sub_cp
sub_done:
        lda fdigix
        sta saclen
        rep #$20
        .al
        lda sptmp
        sta sacptr
        sep #$20
        .as
        lda #VAR_BANK
        sta sacptr+2
        rts

; LEN( <string> ) - length as a number.
fn_len:
        jsr func_str_arg
        rep #$20
        .al
        lda saclen
        and #$00FF
        sta fintw
        sep #$20
        .as
        jmp int_to_acc

; ASC( <string> ) - code of the first character.  An empty string is 0,
; as in BASIC 7.0 (the C64 would give ?ILLEGAL QUANTITY).
fn_asc:
        jsr func_str_arg
        lda saclen
        bne fasc_ok
        rep #$20
        .al
        lda #0
        bra fasc_set
fasc_ok:
        ldy #0
        lda [sacptr],y
        rep #$20
        .al
        and #$00FF
fasc_set:
        sta fintw
        sep #$20
        .as
        jmp int_to_acc

; VAL( <string> ) - parse a number from the front of the string.
fn_val:
        jsr func_str_arg
        ldy #0
fval_cp:
        cpy saclen
        beq fval_cpd
        cpy #MAXLINE
        bcs fval_cpd
        lda [sacptr],y
        sta linbuf,y
        iny
        bra fval_cp
fval_cpd:
        lda #0
        sta linbuf,y
        rep #$20
        .al
        lda txtptr
        sta sptmp                       ; save the real text pointer
        lda #linbuf
        sta txtptr
        sep #$20
        .as
        lda txtptr+2
        pha
        lda #INTERP_BANK        ; linbuf lives in the interpreter's bank
        sta txtptr+2
        jsr ep_dec                      ; FAC := number at linbuf (0 if none)
        pla
        sta txtptr+2
        rep #$20
        .al
        lda sptmp
        sta txtptr
        sep #$20
        .as
        rts

; CHR$( <n> ) - a one-character string.
fn_chrs:
        jsr func_open
        jsr eval
        jsr acc_to_int
        jsr func_close
        lda #1
        jsr str_alloc
        rep #$20
        .al
        lda sptmp
        sta tmpptr
        sep #$20
        .as
        lda #VAR_BANK
        sta tmpptr+2
        lda acc
        ldy #0
        sta [tmpptr],y
        lda #1
        sta saclen
        rep #$20
        .al
        lda sptmp
        sta sacptr
        sep #$20
        .as
        lda #VAR_BANK
        sta sacptr+2
        rts

; LEFT$( <string>, <n> )
fn_lefts:
        jsr func_open
        jsr eval_str
        jsr str_save_arg
        jsr func_comma
        jsr eval
        jsr acc_to_int
        jsr func_close
        lda #0
        sta fsign
        lda acc
        cmp sarglen
        bcc fleft_len
        lda sarglen
fleft_len:
        jmp substr

; RIGHT$( <string>, <n> )
fn_rights:
        jsr func_open
        jsr eval_str
        jsr str_save_arg
        jsr func_comma
        jsr eval
        jsr acc_to_int
        jsr func_close
        lda acc
        cmp sarglen
        bcc fright_len
        lda sarglen
fright_len:
        sta fdigix
        lda sarglen
        sec
        sbc fdigix
        sta fsign                       ; start = length - taken
        lda fdigix
        jmp substr

; MID$( <string>, <n> [, <m>] )
fn_mids:
        jsr func_open
        jsr eval_str
        jsr str_save_arg
        jsr func_comma
        jsr eval
        jsr acc_to_int
        lda acc
        bne fmid_posok
        lda #1
fmid_posok:
        sec
        sbc #1                          ; 0-based start
        sta fsign
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        beq fmid_haslen
        jsr func_close
        lda sarglen
        sec
        sbc fsign
        bcs fmid_rest
        lda #0
fmid_rest:
        jmp substr
fmid_haslen:
        jsr next_ch
        jsr eval
        jsr acc_to_int
        jsr func_close
        lda sarglen
        sec
        sbc fsign                       ; bytes available from the start
        bcc fmid_empty
        sta fdigix
        lda acc
        cmp fdigix
        bcc fmid_uselen
        lda fdigix
fmid_uselen:
        jmp substr
fmid_empty:
        lda #0
        jmp substr

; STR$( <n> ) - format a number, Commodore-style with a leading space for
; non-negative values.
fn_strs:
        jsr func_open
        jsr eval
        jsr func_close
        lda #0
        sta sbufi
        lda facexp
        beq fstr_space                  ; zero counts as non-negative
        lda facsgn
        bpl fstr_space
        bra fstr_go
fstr_space:
        lda #' '
        sta sbuf
        inc sbufi
fstr_go:
        lda #1
        sta soutf                       ; capture print_dec into sbuf
        jsr print_dec
        lda #0
        sta soutf
        lda sbufi
        jsr str_alloc
        rep #$20
        .al
        lda sptmp
        sta tmpptr
        sep #$20
        .as
        lda #VAR_BANK
        sta tmpptr+2
        ldy #0
fstr_cp:
        cpy sbufi
        beq fstr_done
        lda sbuf,y
        sta [tmpptr],y
        iny
        bra fstr_cp
fstr_done:
        lda sbufi
        sta saclen
        rep #$20
        .al
        lda sptmp
        sta sacptr
        sep #$20
        .as
        lda #VAR_BANK
        sta sacptr+2
        rts

; INSTR( <haystack>, <needle> [, <start>] ) - 1-based position of needle in
; haystack at or after start (default 1), or 0 if not found.  The string
; bytes never move once allocated (the heap only ever grows downward into
; fresh space), so saving each operand's descriptor is enough - no copies.
fn_instr:
        jsr func_open
        jsr eval_str                    ; haystack -> sacc
        lda saclen
        sta ins1len
        rep #$20
        .al
        lda sacptr
        sta ins1ptr
        sep #$20
        .as
        lda sacptr+2
        sta ins1ptr+2
        jsr func_comma
        jsr eval_str                    ; needle -> sacc
        lda saclen
        sta ins2len
        rep #$20
        .al
        lda sacptr
        sta ins2ptr
        sep #$20
        .as
        lda sacptr+2
        sta ins2ptr+2

        lda #1
        sta instst
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        bne fins_close
        jsr next_ch
        jsr eval
        jsr acc_to_int
        lda acc
        bne fins_st
        lda #1                          ; clamp start 0 / negative to 1
fins_st:
        sta instst
fins_close:
        jsr func_close

        lda ins2len
        beq fins_none                   ; empty needle -> 0
        cmp ins1len
        beq fins_room
        bcs fins_none                   ; needle longer than haystack
fins_room:
        lda instst
        sec
        sbc #1
        sta fsign                       ; fsign = p, the 0-based position
fins_scan:
        lda ins1len
        sec
        sbc ins2len                     ; last position a match could start at
        cmp fsign
        bcc fins_none                   ; p past the last possible start
        lda fsign                       ; haystack pointer at offset p
        rep #$20
        .al
        and #$00FF
        clc
        adc ins1ptr
        sta tmpptr
        sep #$20
        .as
        lda ins1ptr+2
        sta tmpptr+2
        ldy #0
fins_cmp:
        cpy ins2len
        beq fins_match
        lda [ins2ptr],y
        sta sptmp
        lda [tmpptr],y
        cmp sptmp
        bne fins_miss
        iny
        bra fins_cmp
fins_miss:
        inc fsign
        bra fins_scan
fins_match:
        lda fsign
        clc
        adc #1                          ; report a 1-based position
        rep #$20
        .al
        and #$00FF
        sta fintw
        sep #$20
        .as
        jmp int_to_acc
fins_none:
        rep #$20
        .al
        lda #0
        sta fintw
        sep #$20
        .as
        jmp int_to_acc

; DEC( <hex string> ) - the value of a hexadecimal string (up to 16 bits),
; e.g. DEC("D020") = 53280.  Stops at the first non-hex character.  Built as
; a binary float so the full unsigned range is exact - x16 is just +4 on the
; exponent - which int_to_acc's signed path could not give for >$7FFF.
fn_dec:
        jsr func_str_arg                ; hex string -> sacc
        jsr fac_zero
        ldy #0
fdec_lp:
        cpy saclen
        beq fdec_done
        lda [sacptr],y
        jsr hex_digit
        bcc fdec_done                   ; first non-hex ends the number
        phy
        pha
        jsr fac_x16
        pla
        jsr fac_add_digit
        ply
        iny
        bra fdec_lp
fdec_done:
        rts

; fac_x16 - multiply the FAC by 16 (exact: shift the binary exponent by 4).
fac_x16:
        lda facexp
        beq fx16_done                   ; zero stays zero
        clc
        adc #4
        sta facexp
fx16_done:
        rts

; HEX$( <n> ) - four upper-case hex digits of the 16-bit value of n.
fn_hexs:
        jsr func_open
        jsr eval
        jsr acc_to_int
        jsr func_close
        lda acc+1                       ; high byte, high nibble
        lsr a
        lsr a
        lsr a
        lsr a
        jsr nib2hex
        sta sbuf
        lda acc+1
        and #$0F
        jsr nib2hex
        sta sbuf+1
        lda acc                         ; low byte, high nibble
        lsr a
        lsr a
        lsr a
        lsr a
        jsr nib2hex
        sta sbuf+2
        lda acc
        and #$0F
        jsr nib2hex
        sta sbuf+3
        lda #4
        jsr str_alloc
        rep #$20
        .al
        lda sptmp
        sta tmpptr
        sep #$20
        .as
        lda #VAR_BANK
        sta tmpptr+2
        ldy #0
fhex_cp:
        cpy #4
        beq fhex_done
        lda sbuf,y
        sta [tmpptr],y
        iny
        bra fhex_cp
fhex_done:
        lda #4
        sta saclen
        rep #$20
        .al
        lda sptmp
        sta sacptr
        sep #$20
        .as
        lda #VAR_BANK
        sta sacptr+2
        rts

; nib2hex - low nibble of A -> its hex character.
nib2hex:
        and #$0F
        cmp #10
        bcc n2h_dig
        clc
        adc #'A'-10
        rts
n2h_dig:
        clc
        adc #'0'
        rts

; ======================================================================
; Arrays  (bank ARRAY_BANK == VAR_BANK).  Each element is 5 bytes - the same
; layout as a simple variable's value - so var_load/var_store/str_assign work
; on an element once varptr points at it.  Entries are allocated from the same
; top-down heap as strings and linked together (head = arrhead), so they can
; interleave with string bytes and never need to be moved.  Entry layout:
;   +0 name0  +1 name1  +2..3 next (offset of next array, 0 = end)  +4 ndims
;   +5.. dim sizes (ndims words)  then the element data (product*5 bytes).
; ======================================================================

; umul16 - mscr+4 := mscr+0 * mscr+2 (16-bit, low word).
umul16:
        rep #$20
        .al
        lda #0
        sta mscr+4
um_lp:
        lda mscr+2
        beq um_done
        lsr a
        sta mscr+2
        bcc um_noadd
        lda mscr+4
        clc
        adc mscr
        sta mscr+4
um_noadd:
        asl mscr
        bra um_lp
um_done:
        sep #$20
        .as
        rts

; get_arr - resolve an array reference whose name is in curname/curtype;
; txtptr is on '('.  Leaves varptr on the selected element.
get_arr:
        lda curname                     ; subscript eval reuses curname/curtype
        sta arrnm
        lda curname+1
        sta arrnm+1
        lda curtype
        sta arrtyp
        jsr next_ch                     ; past '('
        lda #0
        sta arrnd
ga_sub:
        jsr eval
        jsr acc_to_int
        ldx arrnd
        txa
        asl a
        tax
        rep #$20
        .al
        lda acc
        sta arrsub,x
        sep #$20
        .as
        inc arrnd
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        beq ga_more
        cmp #')'
        beq ga_close
        lda #ERR_SYN
        jmp error
ga_more:
        jsr next_ch
        lda arrnd
        cmp #3
        bcc ga_sub
        lda #ERR_SUBSCR
        jmp error
ga_close:
        jsr next_ch
        lda arrnm                       ; restore the array name/type
        sta curname
        lda arrnm+1
        sta curname+1
        lda arrtyp
        sta curtype
        ; fall through to arr_resolve

; arr_resolve - find array curname or auto-create it with size-11 dims, then
; compute varptr for element arrsub[0..arrnd-1].
arr_resolve:
        jsr arr_find
        bcc ares_create
        ldy #4
        lda [srcptr],y                  ; existing dimension count must match
        cmp arrnd
        beq ares_dims
        lda #ERR_SUBSCR
        jmp error
ares_dims:
        jsr arr_loaddims
        jmp arr_element
ares_create:
        ldx #0
arc_dfl:
        cpx arrnd
        bcs arc_make
        txa
        asl a
        tay
        rep #$20
        .al
        lda #11
        sta arrdim,y
        sep #$20
        .as
        inx
        bra arc_dfl
arc_make:
        jsr arr_make
        jmp arr_element

; arr_find - walk the array linked list for curname.  Carry set = found
; (srcptr at the entry, arent = its offset); carry clear = not found.
arr_find:
        rep #$20
        .al
        lda arrhead                     ; start at the head of the list
        sta arent
        sta srcptr
        sep #$20
        .as
        lda #ARRAY_BANK
        sta srcptr+2
af_scan:
        rep #$20
        .al
        lda arent                       ; 0 = end of list (offset 0 is variables)
        sep #$20
        .as
        beq af_none
        ldy #0
        lda [srcptr],y
        cmp curname
        bne af_skip
        ldy #1
        lda [srcptr],y
        cmp curname+1
        bne af_skip
        sec
        rts
af_skip:
        rep #$20
        .al
        ldy #2
        lda [srcptr],y                  ; next = absolute offset of next entry
        sta arent
        sta srcptr
        sep #$20
        .as
        bra af_scan
af_none:
        clc
        rts

; arr_loaddims - read the entry at srcptr's dimension sizes into arrdim.
arr_loaddims:
        ldx #0
        ldy #5
        lda arrnd
        sta arhdr                       ; counter
ald_lp:
        lda arhdr
        beq ald_done
        rep #$20
        .al
        lda [srcptr],y
        sta arrdim,x
        sep #$20
        .as
        inx
        inx
        iny
        iny
        dec arhdr
        bra ald_lp
ald_done:
        rts

; arr_prod - prodw := product of arrdim over arrnd dimensions.
arr_prod:
        rep #$20
        .al
        lda #1
        sta prodw
        sep #$20
        .as
        ldx #0
arp_lp:
        cpx arrnd
        bcs arp_done
        txa
        asl a
        tay
        rep #$20
        .al
        lda prodw
        sta mscr
        lda arrdim,y
        sta mscr+2
        sep #$20
        .as
        phx
        jsr umul16
        plx
        rep #$20
        .al
        lda mscr+4
        sta prodw
        sep #$20
        .as
        inx
        bra arp_lp
arp_done:
        rts

; arr_make - allocate an entry for curname with arrnd dims (sizes in arrdim)
; from the top-down heap and link it at the head of the array list.
arr_make:
        jsr arr_prod
        rep #$20
        .al
        lda prodw                       ; datasize = product * 5
        asl a
        asl a
        clc
        adc prodw
        sta mscr
        sep #$20
        .as
        lda arrnd                       ; header size = 5 + arrnd*2
        asl a
        clc
        adc #5
        sta arhdr
        rep #$20
        .al
        and #$00FF
        clc
        adc mscr                        ; entsize = header + datasize
        sta mscr+2
        lda strtop                      ; carve entsize off the heap top
        sec
        sbc mscr+2                      ; new strtop = strtop - entsize
        cmp vartop                      ; must stay above the variable region
        sep #$20
        .as
        bcc arm_oom
        beq arm_oom
        rep #$20
        .al
        sta strtop                      ; commit the new heap bottom
        inc a                           ; base = new strtop + 1
        sta srcptr                      ; this entry's offset
        sep #$20
        .as
        lda #ARRAY_BANK
        sta srcptr+2
        bra arm_room
arm_oom:
        lda #ERR_MEM
        jmp error
arm_room:
        ldy #0
        lda curname
        sta [srcptr],y
        iny
        lda curname+1
        sta [srcptr],y
        rep #$20
        .al
        ldy #2
        lda arrhead                     ; next = old head (0 if this is the first)
        sta [srcptr],y
        lda srcptr                      ; make this entry the new head
        sta arrhead
        sep #$20
        .as
        ldy #4
        lda arrnd
        sta [srcptr],y
        ldx #0
        ldy #5
arm_dloop:
        cpx arrnd
        bcs arm_data
        phy
        txa
        asl a
        tay
        rep #$20
        .al
        lda arrdim,y
        sep #$20
        .as
        ply
        rep #$20
        .al
        sta [srcptr],y
        sep #$20
        .as
        iny
        iny
        inx
        bra arm_dloop
arm_data:
        lda arhdr                       ; data pointer = srcptr + header
        rep #$20
        .al
        and #$00FF
        clc
        adc srcptr
        sta tmpptr
        sep #$20
        .as
        lda srcptr+2
        sta tmpptr+2
arm_zloop:
        rep #$20
        .al
        lda mscr                        ; remaining data bytes
        beq arm_zdone
        dec a
        sta mscr
        sep #$20
        .as
        lda #0
        ldy #0
        sta [tmpptr],y
        rep #$20
        .al
        inc tmpptr
        sep #$20
        .as
        bra arm_zloop
arm_zdone:
        sep #$20                        ; reached from the 16-bit zero loop
        .as
        rts

; arr_element - varptr := address of element arrsub[] in the array at arent
; with dimensions arrdim[].  Bounds-checks each subscript.
arr_element:
        rep #$20
        .al
        lda #0
        sta arlin
        sep #$20
        .as
        ldx #0
ael_lp:
        cpx arrnd
        bcs ael_addr
        txa
        asl a
        tay
        rep #$20
        .al
        lda arrsub,y
        cmp arrdim,y
        sep #$20
        .as
        bcc ael_ok
        lda #ERR_SUBSCR
        jmp error
ael_ok:
        rep #$20
        .al
        lda arlin
        sta mscr
        lda arrdim,y
        sta mscr+2
        sep #$20
        .as
        phx
        phy
        jsr umul16
        ply
        plx
        rep #$20
        .al
        lda mscr+4
        clc
        adc arrsub,y
        sta arlin                       ; linear = linear*dim + subscript
        sep #$20
        .as
        inx
        bra ael_lp
ael_addr:
        lda arrnd
        asl a
        clc
        adc #5
        sta arhdr                       ; header size
        rep #$20
        .al
        lda arlin
        asl a
        asl a
        clc
        adc arlin                       ; linear * 5
        sta mscr
        lda arhdr
        and #$00FF
        clc
        adc mscr
        clc
        adc arent
        sta varptr
        sep #$20
        .as
        lda #ARRAY_BANK
        sta varptr+2
        rts

; DIM name(size[,size[,size]]) [, name(...)] ...
st_dim:
        jsr check_direct
        jsr skip_spaces
        jsr parse_name
        lda curname
        sta arrnm
        lda curname+1
        sta arrnm+1
        lda curtype
        sta arrtyp
        jsr func_open
        lda #0
        sta arrnd
sd_size:
        jsr eval
        jsr acc_to_int
        ldx arrnd
        txa
        asl a
        tax
        rep #$20
        .al
        lda acc
        inc a                           ; a size is the bound + 1
        sta arrdim,x
        sep #$20
        .as
        inc arrnd
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        beq sd_more
        cmp #')'
        beq sd_close
        lda #ERR_SYN
        jmp error
sd_more:
        jsr next_ch
        lda arrnd
        cmp #3
        bcc sd_size
        lda #ERR_SUBSCR
        jmp error
sd_close:
        jsr next_ch
        lda arrnm
        sta curname
        lda arrnm+1
        sta curname+1
        lda arrtyp
        sta curtype
        jsr arr_find
        bcc sd_new
        lda #ERR_REDIM
        jmp error
sd_new:
        jsr arr_make
        jsr skip_spaces
        lda [txtptr]
        cmp #','
        beq sd_next
        rts
sd_next:
        jsr next_ch
        jmp st_dim

; ======================================================================
; Text helpers
; ======================================================================
next_ch:
        rep #$20
        .al
        inc txtptr
        sep #$20
        .as
        rts

skip_spaces:
        lda [txtptr]
        cmp #32
        bne ss_done
        jsr next_ch
        bra skip_spaces
ss_done:
        rts

save_txt:
        ldx #0
sv_lp:
        lda txtptr,x
        sta txtsave,x
        inx
        cpx #3
        bcc sv_lp
        rts

rest_txt:
        ldx #0
rs_lp:
        lda txtsave,x
        sta txtptr,x
        inx
        cpx #3
        bcc rs_lp
        rts

; set_txt_to_buf - point the interpreter at linbuf, which is in bank $00.
; The same [dp] long pointer serves both, which is why direct-mode
; statements need no separate execution path.
set_txt_to_buf:
        rep #$20
        .al
        lda #linbuf
        sta txtptr
        sep #$20
        .as
        lda #INTERP_BANK        ; linbuf is a buffer in the interpreter's bank
        sta txtptr+2
        rts

;	Skips from the CURRENT Y, not from the start.  It used to do LDY #0,
;	which quietly undid store_line's step past the line number - so every
;	line was stored with its own number embedded in the text, and RUN then
;	tried to execute "10 PRINT 3" as a statement.  Callers that want the
;	whole buffer set Y themselves.
skip_spaces_buf:
ssb_lp:
        lda linbuf,y
        cmp #32
        bne ssb_done
        iny
        bra ssb_lp
ssb_done:
        rts

parse_lineno_buf:
        rep #$20
        .al
        lda #0
        sta tmpw
        sep #$20
        .as
pl_lp:
        lda linbuf,y
        jsr is_digit
        bcc pl_done
        sec
        sbc #'0'
        pha
        rep #$20
        .al
        lda tmpw
        asl
        sta acc
        asl
        asl
        clc
        adc acc
        sta tmpw
        sep #$20
        .as
        pla
        rep #$20
        .al
        and #$00FF
        clc
        adc tmpw
        sta tmpw
        sep #$20
        .as
        iny
        bra pl_lp
pl_done:
        rts

; parse_num_buf - parse a signed decimal (optional fraction) from linbuf,y
; into acc as 16.16 fixed point.  Used by INPUT.
; parse_num_buf - parse a signed decimal (optional fraction) from linbuf,y
; into the FAC.  Used by INPUT.
parse_num_buf:
        jsr fac_zero
        lda #0
        sta signf
        lda linbuf,y
        cmp #'-'
        bne pn_int
        lda #1
        sta signf
        iny
pn_int:
        lda linbuf,y
        jsr is_digit
        bcc pn_dot
        pha
        jsr fac_x10
        pla
        jsr fac_add_digit
        iny
        bra pn_int
pn_dot:
        lda #0
        sta divcnt
        lda linbuf,y
        cmp #'.'
        bne pn_scale
        iny
pn_fd:
        lda linbuf,y
        jsr is_digit
        bcc pn_scale
        pha
        jsr fac_x10
        pla
        jsr fac_add_digit
        dec divcnt
        iny
        bra pn_fd
pn_scale:
        lda divcnt
        beq pn_sign
pn_scdiv:
        jsr fac_div10
        inc divcnt
        bne pn_scdiv
pn_sign:
        lda signf
        beq pn_ret
        jsr facc_neg
pn_ret:
        rts

; ======================================================================
; Character classification
; ======================================================================
is_digit:
        cmp #'0'
        bcc id_no
        cmp #'9'+1
        bcs id_no
        sec
        rts
id_no:
        clc
        rts

is_alpha:
        jsr upcase
        cmp #'A'
        bcc ia_no
        cmp #'Z'+1
        bcs ia_no
        sec
        rts
ia_no:
        clc
        rts

is_alnum:
        jsr is_digit
        bcs ian_yes
        jsr is_alpha
        bcs ian_yes
        clc
        rts
ian_yes:
        sec
        rts

upcase:
        cmp #'a'
        bcc uc_done
        cmp #'z'+1
        bcs uc_done
        and #$DF
uc_done:
        rts

hex_digit:
        jsr upcase
        jsr is_digit
        bcc hd_alpha
        sec
        sbc #'0'
        sec
        rts
hd_alpha:
        cmp #'A'
        bcc hd_no
        cmp #'F'+1
        bcs hd_no
        sec
        sbc #'A'-10
        sec
        rts
hd_no:
        clc
        rts

; print_dec - print the FAC as a decimal number, Commodore-style: fixed
; notation for magnitudes roughly 1e-9 .. 1e9, scientific outside that.
print_dec:
        lda facexp
        bne pd_nz
        lda #'0'
        jmp kout
pd_nz:
        lda facsgn
        bpl pd_pos
        lda #'-'
        jsr kout
pd_pos:
        lda #0
        sta facsgn                      ; work with the magnitude
        ; find decExp (signf) so the value is in [1,10)
        lda #0
        sta signf
pd_hi:
        jsr arg_set_10
        jsr fcmp
        bmi pd_lo
        jsr fac_div10
        inc signf
        bra pd_hi
pd_lo:
        jsr pd_setarg1
        jsr fcmp
        bpl pd_dig
        jsr fac_x10
        dec signf
        bra pd_lo
        ; extract nine significant digits into fbuf.  The digit index lives
        ; in fdigix, not X: acc_to_int and fac_x10 (fmul) both use X as an
        ; internal counter and leave it zero, so an X-based index would send
        ; every digit to fbuf+0.
pd_dig:
        lda #0
        sta fdigix
pd_dl:
        lda fdigix
        cmp #9
        bcs pd_trim
        jsr acc_to_int
        ldx fdigix
        lda acc
        sta fbuf,x
        lda acc
        jsr fac_sub_digit
        jsr fac_x10
        inc fdigix
        bra pd_dl
pd_trim:
        jsr acc_to_int                  ; the next digit decides rounding
        lda acc
        cmp #5
        bcc pd_trimz
        ldx #8                          ; round up, propagating the carry
pd_rup:
        inc fbuf,x
        lda fbuf,x
        cmp #10
        bcc pd_trimz
        lda #0
        sta fbuf,x
        dex
        bpl pd_rup
        lda #1                          ; carried out of the top digit
        sta fbuf
        inc signf                       ; ...which bumps the decimal exponent
pd_trimz:
        ldx #8
pd_tl:
        lda fbuf,x
        bne pd_td
        cpx #0
        beq pd_td
        dex
        bra pd_tl
pd_td:
        stx tmpw                        ; index of the last significant digit
        lda signf
        bmi pd_neg
        cmp #9
        bcc pd_dofix
        jmp pd_sci
pd_dofix:
        jmp pd_fixp
pd_neg:
        cmp #$F7                        ; -9
        bcs pd_dofn
        jmp pd_sci
pd_dofn:
        jmp pd_fixn

; ARG := 1.0
pd_setarg1:
        lda #FEXP_ONE
        sta argexp
        lda #0
        sta argsgn
        rep #$20
        .al
        lda #0
        sta argm
        lda #$8000
        sta argm+2
        sep #$20
        .as
        rts

; fixed notation, decExp >= 0
pd_fixp:
        ldx #0
pd_fpi:
        cpx tmpw
        beq pd_fpid
        bcs pd_fpiz
pd_fpid:
        lda fbuf,x
        bra pd_fpio
pd_fpiz:
        lda #0
pd_fpio:
        clc
        adc #'0'
        jsr kout
        cpx signf
        beq pd_fpe
        inx
        bra pd_fpi
pd_fpe:
        lda tmpw                        ; any fraction digits left?
        cmp signf
        bcc pd_ret
        beq pd_ret
        lda #'.'
        jsr kout
        inx
pd_fpf:
        lda fbuf,x
        clc
        adc #'0'
        jsr kout
        cpx tmpw
        beq pd_ret
        inx
        bra pd_fpf
pd_ret:
        rts

; fixed notation, decExp < 0  (".", leading zeros, then the digits)
pd_fixn:
        lda #'.'
        jsr kout
        lda signf
        eor #$FF                        ; leading zeros = -decExp - 1
        tax
pd_fnz:
        cpx #0
        beq pd_fnd
        lda #'0'
        jsr kout
        dex
        bra pd_fnz
pd_fnd:
        ldx #0
pd_fnp:
        lda fbuf,x
        clc
        adc #'0'
        jsr kout
        cpx tmpw
        beq pd_ret
        inx
        bra pd_fnp

; scientific notation
pd_sci:
        lda fbuf
        clc
        adc #'0'
        jsr kout
        lda tmpw
        beq pd_scie
        lda #'.'
        jsr kout
        ldx #1
pd_scif:
        lda fbuf,x
        clc
        adc #'0'
        jsr kout
        cpx tmpw
        beq pd_scie
        inx
        bra pd_scif
pd_scie:
        lda #'E'
        jsr kout
        lda signf
        bpl pd_scip
        lda #'-'
        jsr kout
        lda signf
        eor #$FF
        inc a
        bra pd_scin
pd_scip:
        lda #'+'
        jsr kout
        lda signf
pd_scin:
        ldx #0
pd_scit:
        cmp #10
        bcc pd_scid
        sbc #10
        inx
        bra pd_scit
pd_scid:
        pha
        txa
        clc
        adc #'0'
        jsr kout
        pla
        clc
        adc #'0'
        jmp kout

; ======================================================================
; Errors
; ======================================================================
; print_msg - print the zero-terminated string at A(lo)/Y(hi) in bank 0.
print_msg:
        sta srcptr
        sty srcptr+1
        lda #0
        sta srcptr+2
        ldy #0
pmsg_lp:
        lda [srcptr],y
        beq pmsg_done
        jsr kout
        iny
        bra pmsg_lp
pmsg_done:
        rts

error:
        sta errcode
        jsr crlf
        lda #'?'
        jsr kout
        ldx errcode             ; select the message text (codes are 1-based)
        dex
        lda errmsg_lo,x
        ldy errmsg_hi,x
        jsr print_msg           ; A=lo, Y=hi
        lda #<msg_error
        ldy #>msg_error
        jsr print_msg           ; " ERROR"

        lda running
        beq er_done
        lda #<msg_in
        ldy #>msg_in
        jsr print_msg           ; " IN "
        rep #$20
        .al
        lda curline
        sta fintw
        sep #$20
        .as
        jsr int_to_acc          ; line number is a plain integer
        jsr print_dec
er_done:
        jsr crlf
        lda #0
        sta running
        ; unwind to the direct-mode loop: the interpreter's own stack
        ; depth is unknown at this point, so it is reset outright
        rep #$20
        .al
        lda #$01FF
        tcs
        sep #$20
        .as
        jmp ready_loop

ERR_SYN         = 1
ERR_LINE        = 2
ERR_DIV         = 3
ERR_MEM         = 4
ERR_DEEP        = 5
ERR_RET         = 6
ERR_NEXT        = 7
ERR_IO          = 8
ERR_TYPE        = 9             ; type mismatch (string vs number)
ERR_LONG        = 10           ; string too long (> 255)
ERR_SUBSCR      = 11           ; bad subscript (array bounds / dimensions)
ERR_REDIM       = 12           ; array already dimensioned
ERR_DIRECT      = 13           ; statement not allowed in direct mode
ERR_QTY         = 14           ; illegal quantity (LOG of <=0, SQR of negative)
ERR_DATA        = 15           ; out of data (READ past the last DATA item)

; ======================================================================
; Keyword tables.  Order matters only in that longer keywords sharing a
; prefix must come first; none here do.
; ======================================================================
KIDX_PRINT        = 0
KIDX_LET          = 1
KIDX_GOTO         = 2
KIDX_GOSUB        = 3
KIDX_RETURN       = 4
KIDX_IF           = 5
KIDX_THEN         = 6
KIDX_FOR          = 7
KIDX_TO           = 8
KIDX_STEP         = 9
KIDX_NEXT         = 10
KIDX_INPUT        = 11
KIDX_POKE         = 12
KIDX_PEEK         = 13
KIDX_END          = 14
KIDX_STOP         = 15
KIDX_REM          = 16
KIDX_LIST         = 17
KIDX_RUN          = 18
KIDX_NEW          = 19
KIDX_SYS          = 20
KIDX_LOAD         = 21
KIDX_SAVE         = 22
KIDX_SLOW         = 23
KIDX_FAST         = 24
KIDX_LEN          = 25
KIDX_ASC          = 26
KIDX_VAL          = 27
KIDX_CHRS         = 28
KIDX_STRS         = 29
KIDX_LEFTS        = 30
KIDX_RIGHTS       = 31
KIDX_MIDS         = 32
KIDX_DIM          = 33
KIDX_CLR          = 34
KIDX_GET          = 35
KIDX_BLOAD        = 36
KIDX_BSAVE        = 37
KIDX_SUB          = 38
KIDX_INSTR        = 39
KIDX_DEC          = 40
KIDX_HEXS         = 41
KIDX_ABS          = 42
KIDX_SGN          = 43
KIDX_INT          = 44
KIDX_SQR          = 45
KIDX_SIN          = 46
KIDX_COS          = 47
KIDX_TAN          = 48
KIDX_ATN          = 49
KIDX_LOG          = 50
KIDX_EXP          = 51
KIDX_RND          = 52
KIDX_MOVE         = 53
KIDX_GRAPHIC      = 54
KIDX_COLOR        = 55
KIDX_DRAW         = 56
KIDX_BOX          = 57
KIDX_CIRCLE       = 58
KIDX_SPRITE       = 59
KIDX_MOVSPR       = 60
KIDX_SPRCOLOR     = 61
KIDX_DATA         = 62
KIDX_READ         = 63
KIDX_RESTORE      = 64
KIDX_CHARDEF      = 65
KIDX_RENUMBER     = 66
KIDX_OPEN         = 67
KIDX_CLOSE        = 68
KIDX_CHAR         = 69
KIDX_JOY          = 70
KIDX_PLAY         = 71

kwtab_lo:
        .byte <kw_print, <kw_let,  <kw_goto, <kw_gosub, <kw_return
        .byte <kw_if,    <kw_then, <kw_for,  <kw_to,    <kw_step
        .byte <kw_next,  <kw_input,<kw_poke, <kw_peek,  <kw_end
        .byte <kw_stop,  <kw_rem,  <kw_list, <kw_run,   <kw_new
        .byte <kw_sys,   <kw_load, <kw_save
        .byte <kw_slow,  <kw_fast
        .byte <kw_len,   <kw_asc,  <kw_val
        .byte <kw_chrs,  <kw_strs, <kw_lefts, <kw_rights, <kw_mids
        .byte <kw_dim,   <kw_clr,  <kw_get
        .byte <kw_bload, <kw_bsave
        .byte <kw_sub
        .byte <kw_instr, <kw_dec,  <kw_hexs
        .byte <kw_abs,   <kw_sgn,  <kw_int,  <kw_sqr
        .byte <kw_sin,   <kw_cos,  <kw_tan,  <kw_atn
        .byte <kw_log,   <kw_exp,  <kw_rnd
        .byte <kw_move
        .byte <kw_graphic, <kw_color, <kw_draw, <kw_box, <kw_circle
        .byte <kw_sprite, <kw_movspr, <kw_sprcolor
        .byte <kw_data, <kw_read, <kw_restore
        .byte <kw_chardef
        .byte <kw_renumber
        .byte <kw_open, <kw_close
        .byte <kw_char
        .byte <kw_joy
        .byte <kw_play
        .byte 0
kwtab_hi:
        .byte >kw_print, >kw_let,  >kw_goto, >kw_gosub, >kw_return
        .byte >kw_if,    >kw_then, >kw_for,  >kw_to,    >kw_step
        .byte >kw_next,  >kw_input,>kw_poke, >kw_peek,  >kw_end
        .byte >kw_stop,  >kw_rem,  >kw_list, >kw_run,   >kw_new
        .byte >kw_sys,   >kw_load, >kw_save
        .byte >kw_slow,  >kw_fast
        .byte >kw_len,   >kw_asc,  >kw_val
        .byte >kw_chrs,  >kw_strs, >kw_lefts, >kw_rights, >kw_mids
        .byte >kw_dim,   >kw_clr,  >kw_get
        .byte >kw_bload, >kw_bsave
        .byte >kw_sub
        .byte >kw_instr, >kw_dec,  >kw_hexs
        .byte >kw_abs,   >kw_sgn,  >kw_int,  >kw_sqr
        .byte >kw_sin,   >kw_cos,  >kw_tan,  >kw_atn
        .byte >kw_log,   >kw_exp,  >kw_rnd
        .byte >kw_move
        .byte >kw_graphic, >kw_color, >kw_draw, >kw_box, >kw_circle
        .byte >kw_sprite, >kw_movspr, >kw_sprcolor
        .byte >kw_data, >kw_read, >kw_restore
        .byte >kw_chardef
        .byte >kw_renumber
        .byte >kw_open, >kw_close
        .byte >kw_char
        .byte >kw_joy
        .byte >kw_play
        .byte 0
kwtab_len:
        .byte 5,3,4,5,6
        .byte 2,4,3,2,4
        .byte 4,5,4,4,3
        .byte 4,3,4,3,3
        .byte 3,4,4
        .byte 4,4
        .byte 3,3,3
        .byte 4,4,5,6,4
        .byte 3,3,3
        .byte 5,5               ; BLOAD BSAVE
        .byte 3                 ; SUB
        .byte 5,3,4             ; INSTR DEC HEX$
        .byte 3,3,3,3           ; ABS SGN INT SQR
        .byte 3,3,3,3           ; SIN COS TAN ATN
        .byte 3,3,3             ; LOG EXP RND
        .byte 4                 ; MOVE
        .byte 7,5,4,3,6         ; GRAPHIC COLOR DRAW BOX CIRCLE
        .byte 6,6,8             ; SPRITE MOVSPR SPRCOLOR
        .byte 4,4,7             ; DATA READ RESTORE
        .byte 7                 ; CHARDEF
        .byte 8                 ; RENUMBER
        .byte 4,5               ; OPEN CLOSE
        .byte 4                 ; CHAR
        .byte 3                 ; JOY
        .byte 4                 ; PLAY
        .byte 0                 ; terminator: no keyword matched

; Only the statement keywords are dispatched; the rest are matched in
; context by the code that needs them, and their vectors are never used.
kwvec:
        .word st_print, st_let,  st_goto, st_gosub, st_return
        .word st_if,    st_bad,  st_for,  st_bad,   st_bad
        .word st_next,  st_input,st_poke, st_bad,   st_end
        .word st_end,   st_rem,  st_list, st_run,   st_new
        .word st_sys,   st_load, st_save
        .word st_slow,  st_fast
        .word st_bad,   st_bad,  st_bad          ; LEN ASC VAL (functions)
        .word st_bad,   st_bad,  st_bad, st_bad, st_bad  ; CHR$ STR$ LEFT$ RIGHT$ MID$
        .word st_dim,   st_clr,  st_get
        .word st_bload, st_bsave
        .word st_sub
        .word st_bad,   st_bad,  st_bad   ; INSTR DEC HEX$ (functions)
        .word st_bad,   st_bad,  st_bad,  st_bad   ; ABS SGN INT SQR
        .word st_bad,   st_bad,  st_bad,  st_bad   ; SIN COS TAN ATN
        .word st_bad,   st_bad,  st_bad             ; LOG EXP RND
        .word st_move
        .word st_graphic, st_color, st_draw, st_box, st_circle
        .word st_sprite, st_movspr, st_sprcolor
        .word st_data, st_read, st_restore
        .word st_chardef
        .word st_renumber
        .word st_open, st_close
        .word st_char
        .word st_bad            ; JOY (function)
        .word st_play

st_bad:
        lda #ERR_SYN
        jmp error

kw_print:  .text "PRINT"
kw_let:    .text "LET"
kw_goto:   .text "GOTO"
kw_gosub:  .text "GOSUB"
kw_return: .text "RETURN"
kw_if:     .text "IF"
kw_then:   .text "THEN"
kw_for:    .text "FOR"
kw_to:     .text "TO"
kw_step:   .text "STEP"
kw_next:   .text "NEXT"
kw_input:  .text "INPUT"
kw_poke:   .text "POKE"
kw_peek:   .text "PEEK"
kw_end:    .text "END"
kw_stop:   .text "STOP"
kw_rem:    .text "REM"
kw_list:   .text "LIST"
kw_run:    .text "RUN"
kw_new:    .text "NEW"
kw_sys:    .text "SYS"
kw_load:   .text "LOAD"
kw_save:   .text "SAVE"
kw_slow:   .text "SLOW"
kw_fast:   .text "FAST"
kw_len:    .text "LEN"
kw_asc:    .text "ASC"
kw_val:    .text "VAL"
kw_chrs:   .text "CHR$"
kw_strs:   .text "STR$"
kw_lefts:  .text "LEFT$"
kw_rights: .text "RIGHT$"
kw_mids:   .text "MID$"
kw_dim:    .text "DIM"
kw_clr:    .text "CLR"
kw_get:    .text "GET"
kw_bload:  .text "BLOAD"
kw_bsave:  .text "BSAVE"
kw_sub:    .text "SUB"
kw_instr:  .text "INSTR"
kw_dec:    .text "DEC"
kw_hexs:   .text "HEX$"
kw_abs:    .text "ABS"
kw_sgn:    .text "SGN"
kw_int:    .text "INT"
kw_sqr:    .text "SQR"
kw_sin:    .text "SIN"
kw_cos:    .text "COS"
kw_tan:    .text "TAN"
kw_atn:    .text "ATN"
kw_log:    .text "LOG"
kw_exp:    .text "EXP"
kw_rnd:    .text "RND"
kw_move:   .text "MOVE"
kw_graphic: .text "GRAPHIC"
kw_color:  .text "COLOR"
kw_draw:   .text "DRAW"
kw_box:    .text "BOX"
kw_circle: .text "CIRCLE"
kw_sprite: .text "SPRITE"
kw_movspr: .text "MOVSPR"
kw_sprcolor: .text "SPRCOLOR"
kw_data:   .text "DATA"
kw_read:   .text "READ"
kw_restore: .text "RESTORE"
kw_chardef: .text "CHARDEF"
kw_renumber: .text "RENUMBER"
kw_open:   .text "OPEN"
kw_close:  .text "CLOSE"
kw_char:   .text "CHAR"
kw_joy:    .text "JOY"
kw_play:   .text "PLAY"

; ======================================================================
; Messages and storage
; ======================================================================
banner:
        .byte 30                        ; text colour: green
        .byte 147                       ; clear screen (fills colour RAM green)
        .text "SUPERCPU BASIC V1.0"
        .byte 13
        .text "SCOTT HUTTER"
        .byte 13, 13, 0
msg_ready:
        .text "READY."
        .byte 13, 0
msg_error:
        .text " ERROR"
        .byte 0
msg_in:
        .text " IN "
        .byte 0

; Error message text, Commodore-style.  Indexed by error code (1-based); the
; routine adds the leading '?' and the trailing " ERROR".
erm_syn:   .text "SYNTAX"
          .byte 0
erm_undef: .text "UNDEF'D STATEMENT"
          .byte 0
erm_dz:   .text "DIVISION BY ZERO"
          .byte 0
erm_mem:   .text "OUT OF MEMORY"
          .byte 0
erm_ret:   .text "RETURN WITHOUT GOSUB"
          .byte 0
erm_next:  .text "NEXT WITHOUT FOR"
          .byte 0
erm_io:    .text "FILE NOT FOUND"
          .byte 0
erm_type:  .text "TYPE MISMATCH"
          .byte 0
erm_long:  .text "STRING TOO LONG"
          .byte 0
erm_subsc: .text "BAD SUBSCRIPT"
          .byte 0
erm_redim: .text "REDIM'D ARRAY"
          .byte 0
erm_direct: .text "ILLEGAL DIRECT"
          .byte 0
erm_qty:  .text "ILLEGAL QUANTITY"
          .byte 0
erm_data: .text "OUT OF DATA"
          .byte 0

errmsg_lo:
        .byte <erm_syn,   <erm_undef, <erm_dz,  <erm_mem,  <erm_mem
        .byte <erm_ret,   <erm_next,  <erm_io,   <erm_type, <erm_long
        .byte <erm_subsc, <erm_redim, <erm_direct, <erm_qty, <erm_data
errmsg_hi:
        .byte >erm_syn,   >erm_undef, >erm_dz,  >erm_mem,  >erm_mem
        .byte >erm_ret,   >erm_next,  >erm_io,   >erm_type, >erm_long
        .byte >erm_subsc, >erm_redim, >erm_direct, >erm_qty, >erm_data

image_end:                      ; the bootstrap copies $2000..image_end to bank $02

; ----------------------------------------------------------------------
; Uninitialised scratch and state.  Held in free low RAM (not in the loaded
; image) so the code + tables stay clear of the direct page at DPBASE.  None
; of it needs a defined value at start: state bytes are written before read
; and the FOR/GOSUB stacks are governed by forsp/gossp.
; ----------------------------------------------------------------------
        * = $0C00
fbuf = *              ; digit scratch for print_dec
        * = * + 10
sbuf = *              ; capture buffer for STR$
        * = * + 24
; Array scratch (transient within one DIM or array reference).
arrnd:  .byte ?                  ; dimension count of the current reference
arrsub = *              ; up to three subscripts / DIM sizes (words)
        * = * + 6
arrdim = *              ; resolved array's dimension sizes (words)
        * = * + 6
arent:  .word ?                  ; offset of the resolved entry in ARRAY_BANK
arlin:  .word ?                  ; linear element index
arrnm:  .word ?                  ; array name saved across subscript evaluation
arrtyp: .byte ?                  ; array type saved across subscript evaluation
prodw:  .word ?                  ; element-count accumulator
arhdr:  .byte ?                  ; header size / loop counter scratch

jumped:         .byte ?
stopped:        .byte ?
slnum:          .word ?
pokebnk:        .byte ?
sysbnk:         .byte ?
sysadr:         .word ?
sysa:           .byte ?
sysx:           .byte ?
sysy:           .byte ?
fdev:           .byte ?
fsec:           .byte ?
fnlen:          .byte ?
flfn:           .byte ?          ; logical file number for OPEN/CLOSE/etc.
timh:           .byte ?          ; TI$ hours / minutes / seconds
timm:           .byte ?
tims:           .byte ?
timtmp:         .byte ?          ; TI$ digit-parse scratch
ti24:           .byte ?, ?, ?    ; 24-bit jiffy value for TI$ =
titmp:          .byte ?, ?, ?, ?, ?, ?   ; float temp for the TI helpers
FNMAX           = 16
fnbuf = *
        * = * + FNMAX
acc_hi:         .byte ?
txtsave = *
        * = * + 3

linbuf = *
        * = * + MAXLINE + 1     ; 80 characters plus the zero terminator

SUBNMAX         = 16            ; significant characters in a SUB name
subnm = *
        * = * + SUBNMAX

gosstk = *
        * = * + GOSDEPTH*4

; FOR frame (16 bytes): var offset(2), limit(4, 16.16), step(4, 16.16),
; text ptr(2), text bank(1), line ptr(2).
forstk_var = *
        * = * + FORDEPTH*32
forstk_lim      = forstk_var + 2
forstk_stp      = forstk_var + 8
forstk_txt      = forstk_var + 14
forstk_bnk      = forstk_var + 16
forstk_lin      = forstk_var + 17

; Math scratch.  Each 6-byte float temp is [exp, m0..m3, sgn] (working form).
tsav  = *
        * = * + 6
taux  = *
        * = * + 6
tterm = *
        * = * + 6
tsum  = *
        * = * + 6
tsq   = *
        * = * + 6
tnexp = *
        * = * + 6
tz    = *
        * = * + 6
tnum  = *
        * = * + 6
txval = *
        * = * + 6
tyval = *
        * = * + 6
ttan  = *
        * = * + 6
ttan2 = *
        * = * + 6
mfsave:  .word ?, ?             ; mantissa snapshot for INT (floor)
rndseed: .word ?, ?             ; 32-bit xorshift state for RND
rtmp:    .word ?, ?             ; RND shift scratch
mnexp:   .byte ?                ; EXP/LOG integer exponent
msgn:    .byte ?                ; saved sign for SIN/ATN
matnf:   .byte ?                ; ATN reduction flags (bit0 recip, bit1 shift)
mloop:   .byte ?                ; series loop counter
mvsbnk:  .byte ?                ; MOVE source bank
mvsadr:  .word ?                ; MOVE source address
mvdbnk:  .byte ?                ; MOVE destination bank
mvdadr:  .word ?                ; MOVE destination address
mvcnt:   .word ?                ; MOVE byte count

; Graphics state and scratch.
gx:      .word ?                ; plot coordinates
gy:      .word ?
gcell:   .word ?                ; computed 8x8 cell index
gtmp:    .word ?                ; plot/line scratch
gtmp2:   .word ?
gtmpw:   .word ?                ; clear-loop counter
gmask:   .byte ?                ; bit/field mask
gsh:     .byte ?                ; multicolour pixel shift
gfg:     .byte ?                ; foreground colour
gbg:     .byte ?                ; background colour
gmc1:    .byte ?                ; multicolour 1
gmc2:    .byte ?                ; multicolour 2
gmcm:    .byte ?                ; 0 = hires, 1 = multicolour
gsrc:    .byte ?                ; current draw source (0-3)
gfill:   .byte ?                ; fill flag
gcolm:   .byte ?                ; matrix fill colour byte
gmode:   .byte ?                ; GRAPHIC mode / COLOR source scratch
gclr:    .byte ?                ; GRAPHIC clear flag
dx0:     .word ?                ; line endpoints and Bresenham state
dy0:     .word ?
dx1:     .word ?
dy1:     .word ?
ddxa:    .word ?
ddya:    .word ?
dsignx:  .word ?
dsigny:  .word ?
derr:    .word ?
bx1:     .word ?                ; BOX corners
by1:     .word ?
bx2:     .word ?
by2:     .word ?
ccx:     .word ?                ; CIRCLE centre, radius and midpoint state
ccy:     .word ?
crx:     .word ?
cxo:     .word ?
cyo:     .word ?
cd:      .word ?
hx1:     .word ?                ; hline span
hx2:     .word ?
hy:      .word ?
spnum:   .byte ?                ; VIC sprite number 0-7
spmask:  .byte ?                ; 1 << spnum
spx:     .word ?                ; sprite X (0-511)
spy:     .byte ?                ; sprite Y
sptmp8:  .byte ?                ; sprite bit-clear scratch
dptr:    .byte ?, ?, ?          ; DATA reader resume position (24-bit)
rdsave:  .byte ?, ?, ?          ; READ's saved txtptr
d_active: .byte ?               ; 1 = positioned within a DATA statement
ggfx:     .byte ?               ; 0 = text mode, 1 = a graphics mode
chd_active: .byte ?             ; 1 = RAM character set is set up
txt_d018:  .byte ?              ; $D018 value to use for text ($15 or $1C)
chd_code:  .byte ?              ; CHARDEF target screen code
csrc:     .byte ?              ; CHAR colour source
ccol:     .word ?              ; CHAR column (advances per character)
crow:     .byte ?              ; CHAR row
crvs:     .byte ?              ; CHAR reverse flag
chcolb:   .byte ?              ; CHAR cell colour byte
chrow40:  .word ?              ; crow * 40
chcell:   .word ?              ; current cell index
chtmp:    .word ?              ; CHAR scratch
chlen:    .byte ?              ; CHAR string length
moct:     .byte ?              ; PLAY octave
toct:     .byte ?              ; PLAY working octave
mvoff:    .word ?              ; PLAY SID voice register offset
mnlen:    .word ?              ; PLAY note length (in sixteenths)
mwave:    .byte ?              ; PLAY waveform
maccid:   .byte ?              ; PLAY pending accidental
msemi:    .byte ?              ; PLAY semitone
mfreq:    .word ?              ; PLAY SID frequency
mtempo:   .byte ?              ; PLAY jiffies per sixteenth
mdelay:   .word ?              ; PLAY delay counter
mlast:    .byte ?              ; PLAY jiffy-watch byte
plen:     .byte ?              ; PLAY string length
newstart: .word ?              ; RENUMBER: first new line number
increment: .word ?             ; RENUMBER: step
oldstart: .word ?              ; RENUMBER: first old line to renumber
rnold:    .word ?              ; current line's old number
rnnew2:   .word ?              ; current line's new number
rnk:      .word ?              ; running count of renumbered lines
rnk2:     .word ?              ; same, while mapping a target
rntgt:    .word ?              ; a reference's old target number
rnnew:    .word ?              ; its new target number
rncalck:  .word ?              ; rn_calcnew input
rncalcv:  .word ?              ; rn_calcnew output
ednum:    .word ?              ; number being emitted as decimal
rntmp:    .word ?              ; rn_readnum scratch
rntmp2:   .word ?
edidx:    .byte ?              ; decimal-emit digit position
edlead:   .byte ?              ; decimal-emit leading-zero flag
rnprev:   .byte ?              ; 1 = previous source char was alphanumeric
