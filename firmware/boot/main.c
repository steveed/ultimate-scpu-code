#include "../common/scpu_hw.h"

enum {
    MR          = 0x0232,
    EMROCD_AL0 = 0x4780,
    EMR_AL0    = 0x4442,
    EMROCD_AL1 = 0x4788,
    EMR_AL1    = 0x444A,
    EMR2        = 0x8000,
    EMR3        = 0xC000,
    DLLRST      = 0x0100,

    CLK_DIVIDER     = 10,
    VCO_PHASE_STEPS = 8,
    PHASE_STEPS     = CLK_DIVIDER * VCO_PHASE_STEPS,

    MOVE_WRITE_CLOCK   = 0x34,
    MOVE_READ_CLOCK    = 0x35,
    TEST_ADDR0         = SCPU_FPGA_RAM0_BASE + 0x1000u,
    TEST_ADDR1         = SCPU_FPGA_RAM0_BASE + 0x1004u,
    TEST_ADDR2         = SCPU_FPGA_RAM0_BASE + 0x1008u,
    TESTVALUE1         = 0x55AA6699u,
    TESTVALUE2         = 0x12345678u,
    TESTVALUE3         = 0xCAFEBABEu
};

static uint8_t cal_ok;
static uint8_t cal_mode;
static uint8_t cal_best_pos;
static uint8_t cal_best_len;
static uint32_t cal_read0;
static uint32_t cal_read1;
static uint32_t cal_read2;

static void delay(unsigned count)
{
    while (count--)
        __asm__ volatile ("nop");
}

static void led_set(uint32_t on)
{
    mmio_write32(LED_PIO_BASE, on ? 1u : 0u);
}

static void uart_putc(char c)
{
    unsigned guard;

    if (c == '\n')
        uart_putc('\r');

    for (guard = 0; guard < 100000; guard++) {
        if ((JTAG_UART_CONTROL & 0xFFFF0000u) != 0) {
            JTAG_UART_DATA = (uint8_t)c;
            return;
        }
    }
}

static void uart_puts(const char *s)
{
    while (*s)
        uart_putc(*s++);
}

static void uart_hex4(uint32_t value)
{
    value &= 0x0Fu;
    uart_putc((char)(value < 10u ? ('0' + value) : ('A' + value - 10u)));
}

static void uart_hex8(uint32_t value)
{
    uart_hex4(value >> 4);
    uart_hex4(value);
}

static void uart_hex16(uint32_t value)
{
    uart_hex8(value >> 8);
    uart_hex8(value);
}

static void uart_hex32(uint32_t value)
{
    uart_hex16(value >> 16);
    uart_hex16(value);
}

static void ddr_addr(uint16_t addr)
{
    DDR2_ADDR_LOW = (uint8_t)addr;
    DDR2_ADDR_HIGH = (uint8_t)(addr >> 8);
    delay(64);
}

static void ddr_command(uint8_t command)
{
    DDR2_COMMAND = command;
    delay(64);
}

static int ddr_phase_step(uint8_t value)
{
    unsigned guard;

    DDR2_PLLPHASE = value;

    for (guard = 0; guard < 100000; guard++) {
        if ((DDR2_PHASEDONE & 1u) != 0) {
            delay(16);
            return 1;
        }
    }

    uart_puts("PHASE TIMEOUT ");
    uart_hex8(value);
    uart_puts(" PD");
    uart_hex8(DDR2_PHASEDONE);
    uart_puts("\n");
    delay(16);
    return 0;
}

static int try_mode(uint8_t mode)
{
    int phase;
    int rep;
    int good;
    int state = 0;
    int last_begin = 0;
    int best_pos = -1;
    int best_length = 0;

    bridge_write32(TEST_ADDR0, TESTVALUE1);
    bridge_write32(TEST_ADDR1, TESTVALUE2);
    bridge_write32(TEST_ADDR2, TESTVALUE3);
    DDR2_READMODE = mode;
    delay(256);

    for (phase = 0; phase < (2 * PHASE_STEPS); phase++) {
        good = 0;
        for (rep = 0; rep < 7; rep++) {
            if (bridge_read32(TEST_ADDR0) == TESTVALUE1)
                good++;
            if (bridge_read32(TEST_ADDR1) == TESTVALUE2)
                good++;
            if (bridge_read32(TEST_ADDR2) == TESTVALUE3)
                good++;
        }

        if (state == 0 && good >= 20) {
            last_begin = phase;
            state = 1;
        } else if (state == 1 && good < 20) {
            state = 0;
            if ((phase - last_begin) > best_length) {
                best_length = phase - last_begin;
                best_pos = last_begin + (best_length >> 1);
            }
        }

        ddr_phase_step(MOVE_READ_CLOCK);
    }

    if (state == 1 && ((2 * PHASE_STEPS) - last_begin) > best_length) {
        best_length = (2 * PHASE_STEPS) - last_begin;
        best_pos = last_begin + (best_length >> 1);
    }

    if (best_pos < 0 || best_length < 8)
        return 0;

    for (phase = 0; phase < best_pos; phase++)
        ddr_phase_step(MOVE_READ_CLOCK);

    uart_puts("MODE ");
    uart_hex8(mode);
    uart_puts(" BEST ");
    uart_hex8((uint8_t)best_pos);
    uart_puts(" LEN ");
    uart_hex8((uint8_t)best_length);
    uart_puts("\n");

    for (rep = 0; rep < 64; rep++) {
        if (bridge_read32(TEST_ADDR0) != TESTVALUE1)
            return 0;
        if (bridge_read32(TEST_ADDR1) != TESTVALUE2)
            return 0;
        if (bridge_read32(TEST_ADDR2) != TESTVALUE3)
            return 0;
    }

    cal_ok = 1;
    cal_mode = mode;
    cal_best_pos = (uint8_t)best_pos;
    cal_best_len = (uint8_t)best_length;
    return 1;
}

static void ddr2_calibrate(void)
{
    int attempt;
    int mode;

    uart_puts("\nSCPU128 BOOT DDRCAL\n");
    uart_puts("STATUS ");
    uart_hex32(FW_STATUS);
    uart_puts(" ENABLE ");
    uart_hex8(DDR2_ENABLE);
    uart_puts(" PD ");
    uart_hex8(DDR2_PHASEDONE);
    uart_puts(" WR ");
    uart_hex8(DDR2_WRITERECOVERY);
    uart_puts(" AL ");
    uart_hex8(DDR2_ADDITIVE_LAT);
    uart_puts("\n");

    DDR2_ENABLE = 7;
    delay(1000);

    ddr_addr(0x0400);
    ddr_command(2);

    ddr_addr(EMR2);
    ddr_command(0);

    ddr_addr(EMR3);
    ddr_command(0);

    ddr_addr((DDR2_ADDITIVE_LAT & 0x0F) ? EMROCD_AL1 : EMROCD_AL0);
    ddr_command(0);

    ddr_addr(DLLRST);
    ddr_command(0);

    ddr_addr(0x0400);
    ddr_command(2);

    ddr_command(1);
    ddr_command(1);
    ddr_command(1);
    ddr_command(1);

    ddr_addr(MR);
    ddr_command(0);

    ddr_addr((DDR2_ADDITIVE_LAT & 0x0F) ? EMR_AL1 : EMR_AL0);
    ddr_command(0);

    delay(1000);

    for (attempt = 0; attempt < 8; attempt++) {
        uart_puts("ATTEMPT ");
        uart_hex8((uint8_t)attempt);
        uart_puts("\n");
        for (mode = 7; mode >= 0; mode--) {
            if (try_mode((uint8_t)mode)) {
                DDR2_ENABLE = 0x87;
                delay(1000);
                uart_puts("CAL OK STATUS ");
                uart_hex32(FW_STATUS);
                uart_puts(" ENABLE ");
                uart_hex8(DDR2_ENABLE);
                uart_puts(" MODE ");
                uart_hex8(cal_mode);
                uart_puts(" POS ");
                uart_hex8(cal_best_pos);
                uart_puts(" LEN ");
                uart_hex8(cal_best_len);
                uart_puts("\n");
                return;
            }
        }
        ddr_phase_step(MOVE_WRITE_CLOCK);
    }

    uart_puts("CAL FAIL STATUS ");
    uart_hex32(FW_STATUS);
    uart_puts(" ENABLE ");
    uart_hex8(DDR2_ENABLE);
    uart_puts(" PD ");
    uart_hex8(DDR2_PHASEDONE);
    uart_puts("\n");

    for (;;) {
        led_set(1);
        delay(200000);
        led_set(0);
        delay(200000);
    }
}

int main(void)
{
    uint32_t n = 0;

    while ((FW_STATUS & STATUS_DDR_INIT_DONE) == 0)
        ;

    ddr2_calibrate();

    for (;;) {
        if ((n & 0x003FFFFFu) == 0) {
            cal_read0 = bridge_read32(TEST_ADDR0);
            cal_read1 = bridge_read32(TEST_ADDR1);
            cal_read2 = bridge_read32(TEST_ADDR2);

            uart_puts("FINAL STATUS ");
            uart_hex32(FW_STATUS);
            uart_puts(" ENABLE ");
            uart_hex8(DDR2_ENABLE);
            uart_puts(" OK ");
            uart_hex8(cal_ok);
            uart_puts(" M ");
            uart_hex8(cal_mode);
            uart_puts(" P ");
            uart_hex8(cal_best_pos);
            uart_puts(" L ");
            uart_hex8(cal_best_len);
            uart_puts(" R ");
            uart_hex32(cal_read0);
            uart_putc(' ');
            uart_hex32(cal_read1);
            uart_putc(' ');
            uart_hex32(cal_read2);
            uart_puts("\n");
        }
        led_set((n >> 20) & 1u);
        n++;
    }
}
