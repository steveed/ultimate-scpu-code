/* DDR2 calibration and memory test for the Ultimate II+L.
 *
 * The calibration sequence follows ddr2_calibrator_lattice.c from
 * GideonZ/1541ultimate (GPL-3.0). Results go to the JTAG mailbox.
 *
 * The boot memory only accepts whole-word writes: keep every variable that may
 * live in RAM 32 bits wide. The build checks for byte stores off sp and gp. */
#include <stdint.h>

#define MBOX      ((volatile uint32_t *)0x10000000)
#define DDR8(o)   (*(volatile uint8_t *)(0x10100000 + (o)))
#define CYCLES    (*(volatile uint32_t *)0x10200000)
#define SIZE_LOG2 (*(volatile uint8_t *)0x10300000)

#define DDR_ADDR_LO   DDR8(0x0)
#define DDR_ADDR_HI   DDR8(0x1)
#define DDR_COMMAND   DDR8(0x2)
#define DDR_PHASE     DDR8(0x3)
#define PLL_SELECT    DDR8(0x4)
#define PLL_PULSE     DDR8(0x5)
#define PLL_MEASURE   DDR8(0x5)
#define DDR_VALIDCNT  DDR8(0x7)
#define DDR_READDELAY DDR8(0x8)
#define DDR_PHYCTRL   DDR8(0xB)
#define DDR_ENABLE    DDR8(0xC)
#define DDR_BURSTDET  DDR8(0xD)
#define DDR_DLL_LOCK  DDR8(0xE)

enum { CLOCKPIN = 1, ODT = 2, REFRESH = 4, CKE = 8 };
enum { CMD_MODE = 0, CMD_REFRESH = 1, CMD_PRECHARGE = 2, CMD_ACTIVE = 3, CMD_READ = 5 };
enum {
    MR_BL4 = 0x0232, MR_BL8 = 0x0233, DLL_RESET = 0x0100,
    EMR = 0x4400 | 0x4040 | 0x4010,         /* no DQSn, 150 ohm, AL=2 */
    OCD_DEFAULT = 0x4380, EMR2 = 0x8000, EMR3 = 0xC000, ALL_BANKS = 0x0400,
};
#define BURSTS 120

/* Mailbox words; tools/read_memtest.py knows these. */
enum {
    M_MAGIC, M_STATE, M_HEARTBEAT, M_ATTEMPTS, M_CHOICE, M_STEPS, M_MEASURE,
    M_TOGGLES, M_PASSES, M_ERRORS, M_ERR_ADDR, M_ERR_WANT, M_ERR_GOT, M_ERR_PHASE,
    M_ERR_BITS, M_PHASE, M_SIZE, M_WRITE_CYCLES, M_READ_CYCLES, M_DLL, M_RETRY_OK,
    M_CALIB = 32, M_PHASES = 64,
};
enum { S_START = 1, S_CALIBRATING, S_TESTING, S_NO_CALIBRATION };

static uint32_t heartbeat, errors, error_bits, retry_ok;

static void delay(uint32_t n) { while (n--) __asm__ volatile("nop"); }
static void beat(void) { MBOX[M_HEARTBEAT] = ++heartbeat; }

static void command(uint32_t addr, uint32_t cmd)
{
    DDR_ADDR_LO = addr;
    DDR_ADDR_HI = addr >> 8;
    DDR_COMMAND = cmd;
}

static void init_mode_regs(void)
{
    DDR_ENABLE = CLOCKPIN | CKE;            /* refresh off */
    command(ALL_BANKS, CMD_PRECHARGE);
    command(EMR2, CMD_MODE);
    command(EMR3, CMD_MODE);
    command(EMR, CMD_MODE);
    command(MR_BL8 | DLL_RESET, CMD_MODE);
    command(ALL_BANKS, CMD_PRECHARGE);
    for (int i = 0; i < 4; i++)
        command(ALL_BANKS, CMD_REFRESH);
    command(MR_BL8, CMD_MODE);
    command(EMR, CMD_MODE);
    command(EMR | OCD_DEFAULT, CMD_MODE);
    command(EMR, CMD_MODE);
    delay(1000);
}

/* Step the 50 MHz system clock until its edges line up with the 100 MHz
 * controller clock, then back off two steps. */
static void align_sys_clock(void)
{
    uint32_t prev, cur = 0x80, i;
    PLL_SELECT = 1;
    for (i = 0; i < 96; i++) {
        prev = cur;
        delay(1000);
        cur = PLL_MEASURE;
        MBOX[M_PHASES + i] = cur;
        if (prev < 0x80 && cur >= 0x80)
            break;
        PLL_PULSE = 1;
    }
    PLL_SELECT = 5;                         /* same clock, other direction */
    PLL_PULSE = 1;
    PLL_PULSE = 1;
    delay(1000);
    MBOX[M_STEPS] = i;
    MBOX[M_MEASURE] = PLL_MEASURE;
}

static void set_timing(uint32_t rd, uint32_t sel)
{
    DDR_READDELAY = rd << 3 | sel;
    DDR_PHYCTRL = 0x80;                     /* reset the DQS buffer */
    DDR_PHYCTRL = 0;
    DDR_PHYCTRL = 1;                        /* reload the delay code */
    delay(200);
}

static uint32_t calibrate(void)
{
    uint32_t choice = 0;

    init_mode_regs();
    command(0, CMD_ACTIVE);
    for (int rd = 2; rd >= 0 && !choice; rd--) {
        uint32_t run = 0;
        for (uint32_t sel = 0; sel < 8; sel++) {
            uint32_t det = 0, valids;
            set_timing(rd, sel);
            DDR_VALIDCNT = 0;
            for (int i = 0; i < BURSTS; i++) {
                DDR_COMMAND = CMD_READ;
                delay(3);
                if (DDR_BURSTDET)
                    det++;
            }
            valids = DDR_VALIDCNT;
            MBOX[M_CALIB + rd * 8 + sel] = 1u << 31 | valids << 8 | det;
            if (det == BURSTS && valids == 2 * BURSTS) {
                if (++run > 1)
                    choice = 0x100 | rd << 3 | (sel - ((run - 1) >> 1));
            } else {
                if (choice)
                    break;
                run = 0;
            }
        }
    }
    command(ALL_BANKS, CMD_PRECHARGE);
    if (choice)
        set_timing(choice >> 3 & 3, choice & 7);
    command(MR_BL4, CMD_MODE);
    command(ALL_BANKS, CMD_PRECHARGE);
    MBOX[M_CHOICE] = choice;
    return choice;
}

static void align_half_rate(void)
{
    uint32_t i;
    for (i = 0; i < 200; i++) {
        DDR_PHASE = 1;
        if (DDR_PHASE)
            break;
    }
    MBOX[M_TOGGLES] = i;
}

static void __attribute__((noinline)) mismatch(volatile uint32_t *p, uint32_t want, uint32_t got, uint32_t phase)
{
    if (!errors) {
        MBOX[M_ERR_ADDR] = (uint32_t)p;
        MBOX[M_ERR_WANT] = want;
        MBOX[M_ERR_GOT] = got;
        MBOX[M_ERR_PHASE] = phase;
    }
    /* Does a second read agree? If so the write was lost, not the read. */
    if (*p == want)
        MBOX[M_RETRY_OK] = ++retry_ok;
    error_bits |= want ^ got;
    MBOX[M_ERR_BITS] = error_bits;
    MBOX[M_ERRORS] = ++errors;
}

/* 0: address, 1: inverted address, 2: pseudo-random, 3: all lines toggling */
static inline __attribute__((always_inline)) uint32_t next(uint32_t kind, uint32_t x, uint32_t addr)
{
    switch (kind) {
    case 0:  return addr;
    case 1:  return ~addr;
    case 2:  x ^= x << 13; x ^= x >> 17; return x ^ x << 5;
    default: return addr & 4 ? 0xFF00FF00 : 0x00FF00FF;
    }
}

static inline __attribute__((always_inline)) void full_test(uint32_t kind, uint32_t seed, uint32_t size)
{
    volatile uint32_t *p, *end = (volatile uint32_t *)size;
    uint32_t x, t;

    MBOX[M_PHASE] = kind << 4;
    beat();
    t = CYCLES;
    for (p = 0, x = seed; p != end; p++) {
        x = next(kind, x, (uint32_t)p);
        *p = x;
    }
    MBOX[M_WRITE_CYCLES] = CYCLES - t;

    MBOX[M_PHASE] = kind << 4 | 1;
    beat();
    t = CYCLES;
    for (p = 0, x = seed; p != end; p++) {
        uint32_t got;
        x = next(kind, x, (uint32_t)p);
        got = *p;
        if (got != x)
            mismatch(p, x, got, kind << 4 | 1);
    }
    MBOX[M_READ_CYCLES] = CYCLES - t;
}

/* One function per pattern: code runs uncached from boot memory, so every
 * instruction in these loops counts, and GCC would merge them again. */
#define TEST(kind) \
    static void __attribute__((noipa, optimize("O2"))) test##kind(uint32_t seed, uint32_t size) \
    { full_test(kind, seed, size); }
TEST(0)
TEST(1)
TEST(2)
TEST(3)

/* Byte writes must leave their neighbours alone (the DM pin). */
static void byte_test(uint32_t size)
{
    volatile uint32_t *p, *end = (volatile uint32_t *)size;

    MBOX[M_PHASE] = 0x40;
    beat();
    for (p = 0; p != end; p++)
        *p = 0xA5C33C5A;
    for (p = 0; p != end; p++)
        ((volatile uint8_t *)p)[(uint32_t)p >> 2 & 3] = 0x7E;
    for (p = 0; p != end; p++) {
        uint32_t shift = ((uint32_t)p >> 2 & 3) << 3;
        uint32_t want = (0xA5C33C5A & ~(0xFFu << shift)) | 0x7Eu << shift;
        uint32_t got = *p;
        if (got != want)
            mismatch(p, want, got, 0x40);
    }
}

int main(void)
{
    uint32_t size = 1u << SIZE_LOG2, quick = size >> 6;

    for (uint32_t i = 0; i < 240; i++)
        MBOX[i] = 0;
    MBOX[M_STATE] = S_START;
    MBOX[M_SIZE] = size;
    MBOX[M_DLL] = DDR_DLL_LOCK;
    MBOX[M_MAGIC] = 0x5C128D02;

    DDR_ENABLE = CLOCKPIN;
    delay(5000);
    DDR_ENABLE = CLOCKPIN | CKE;

    MBOX[M_STATE] = S_CALIBRATING;
    for (uint32_t attempt = 1; ; attempt++) {
        MBOX[M_ATTEMPTS] = attempt;
        beat();
        align_sys_clock();
        if (calibrate())
            break;
        if (attempt == 5) {
            MBOX[M_STATE] = S_NO_CALIBRATION;
            for (;;) {
                delay(1000000);
                beat();
            }
        }
    }
    align_half_rate();
    DDR_ENABLE = CLOCKPIN | CKE | REFRESH | ODT;
    MBOX[M_STATE] = S_TESTING;

    /* A quick look at the first 1/64th, then the whole memory for ever. */
    for (uint32_t pass = 0, seed = 0x5C128001; ; pass++) {
        uint32_t n = pass ? size : quick;
        test0(seed, n);
        test1(seed, n);
        test2(seed, n);
        test3(seed, n);
        byte_test(quick);
        seed += 0x9E3779B8;                 /* never reaches zero: always odd */
        MBOX[M_PASSES] = pass + 1;
    }
}
