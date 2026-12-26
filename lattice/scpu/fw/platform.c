/* What must happen on the U2+L before the shared firmware starts: calibrate the
 * DDR2, take the SuperCPU ROM from the Mac over JTAG, and wait for permission
 * to use the expansion port. Runs before main() in ../../../firmware/scpu128.
 *
 * The calibration is the one that ../../memtest proved; it follows
 * ddr2_calibrator_lattice.c from GideonZ/1541ultimate (GPL-3.0). */
#include "common/scpu_hw.h"

#define DDR8(o)       (*(volatile uint8_t *)(FW_DDR_IO_BASE + (o)))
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

#define GATE          (*(volatile uint32_t *)0x00008060u)
#define RX_STATUS     (*(volatile uint32_t *)0x00008070u)
#define RX_DATA       (*(volatile uint32_t *)0x00008074u)
#define MBOX          ((volatile uint32_t *)0x00008800u)

enum { CLOCKPIN = 1, ODT = 2, REFRESH = 4, CKE = 8 };
enum { CMD_MODE = 0, CMD_REFRESH = 1, CMD_PRECHARGE = 2, CMD_ACTIVE = 3, CMD_READ = 5 };
enum {
    MR_BL4 = 0x0232, MR_BL8 = 0x0233, DLL_RESET = 0x0100,
    EMR = 0x4400 | 0x4040 | 0x4010, OCD_DEFAULT = 0x4380,
    EMR2 = 0x8000, EMR3 = 0xC000, ALL_BANKS = 0x0400,
};
#define BURSTS 120

/* Mailbox words and messages; tools/scpu.py knows these. */
enum { M_MAGIC, M_STATE, M_ATTEMPTS, M_CHOICE, M_STEPS, M_TOGGLES, M_POINTER, M_WORDS, M_SUM, M_OVERRUN, M_GOOD };
enum { S_START = 1, S_CALIBRATING, S_NO_CALIBRATION, S_WAITING, S_RUNNING };
enum { RX_ARMED = 4, RX_OVERRUN = 2, RX_VALID = 1 };
enum { K_ADDRESS = 0x10, K_WORD = 0x11, K_CHECK = 0x12, K_RUN = 0x13 };

static void nops(uint32_t n) { while (n--) __asm__ volatile("nop"); }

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
    nops(5000);
}

/* Step the 50 MHz clock until it lines up with the 100 MHz one, then back two. */
static void align_sys_clock(void)
{
    uint32_t prev, cur = 0x80, i;
    PLL_SELECT = 1;
    for (i = 0; i < 96; i++) {
        prev = cur;
        nops(5000);
        cur = PLL_MEASURE;
        if (prev < 0x80 && cur >= 0x80)
            break;
        PLL_PULSE = 1;
    }
    PLL_SELECT = 5;
    PLL_PULSE = 1;
    PLL_PULSE = 1;
    nops(5000);
    MBOX[M_STEPS] = i;
}

static void set_timing(uint32_t rd, uint32_t sel)
{
    DDR_READDELAY = rd << 3 | sel;
    DDR_PHYCTRL = 0x80;
    DDR_PHYCTRL = 0;
    DDR_PHYCTRL = 1;
    nops(1000);
}

static uint32_t calibrate(void)
{
    uint32_t choice = 0, good = 0;

    init_mode_regs();
    command(0, CMD_ACTIVE);
    for (int rd = 2; rd >= 0 && !choice; rd--) {
        uint32_t run = 0;
        for (uint32_t sel = 0; sel < 8; sel++) {
            uint32_t det = 0;
            set_timing(rd, sel);
            DDR_VALIDCNT = 0;
            for (int i = 0; i < BURSTS; i++) {
                DDR_COMMAND = CMD_READ;
                nops(20);
                if (DDR_BURSTDET)
                    det++;
            }
            if (det == BURSTS && DDR_VALIDCNT == 2 * BURSTS) {
                good |= 1u << (rd << 3 | sel);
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
    MBOX[M_GOOD] = good;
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

static uint32_t sum_memory(uint32_t from, uint32_t to)
{
    uint32_t s = 0;
    for (; from != to; from += 4)
        s = (s << 1 | s >> 31) + bridge_read32(from);
    return s;
}

/* Take words from the Mac until it says to go and the port is armed. */
static void receive(void)
{
    uint32_t start = 0, p = 0;

    for (;;) {
        uint32_t s = RX_STATUS, data;
        if (!(s & RX_VALID))
            continue;
        data = RX_DATA;
        switch (s >> 8 & 0xFF) {
        case K_ADDRESS:
            start = p = data & 0x03FFFFFCu;
            break;
        case K_WORD:
            if (p >= 0x00100000u)           /* below are registers and the C128 */
                bridge_write32(p, data);
            p += 4;
            break;
        case K_CHECK:                       /* read back what is in memory */
            MBOX[M_POINTER] = start;
            MBOX[M_SUM] = sum_memory(start, p);
            MBOX[M_OVERRUN] = s >> 1 & 1;
            MBOX[M_WORDS] = data;           /* last: tells the Mac we are done */
            break;
        case K_RUN:
            if (s & RX_ARMED)
                return;
        }
    }
}

void platform_start(void)
{
    for (uint32_t i = 0; i < 16; i++)
        MBOX[i] = 0;
    MBOX[M_STATE] = S_START;
    MBOX[M_MAGIC] = 0x5C128C01;

    DDR_ENABLE = CLOCKPIN;
    nops(25000);
    DDR_ENABLE = CLOCKPIN | CKE;
    MBOX[M_STATE] = S_CALIBRATING;
    for (uint32_t attempt = 1; ; attempt++) {
        MBOX[M_ATTEMPTS] = attempt;
        align_sys_clock();
        if (calibrate())
            break;
        if (attempt == 5) {
            MBOX[M_STATE] = S_NO_CALIBRATION;
            for (;;)
                ;
        }
    }
    align_half_rate();
    DDR_ENABLE = CLOCKPIN | CKE | REFRESH | ODT;
    GATE = 2;
    MBOX[M_STATE] = S_WAITING;
    receive();
    MBOX[M_STATE] = S_RUNNING;
    GATE = 3;
}
