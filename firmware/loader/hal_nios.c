/*
 * hal_nios.c -- target (Nios II) implementation of hal.h.
 *
 *  - flash_spi (read-only) at 0x00008040: CTRL/DATA/STATUS. Only opcodes 0x9F and 0x03
 *    are ever issued (the block rejects anything else); every wait is bounded.
 *  - DDR2 "firmware-owned" mode-register init + read-clock calibration, ported verbatim
 *    from the proven firmware/boot/main.c bring-up, wrapped to RETURN success/failure
 *    (with a bounded init-done wait) instead of spinning.
 *  - gate_pio at 0x00008060 and the FW register block for the handoff idle check.
 */
#include "hal.h"
#include "loader.h"
#include "ddr_hal.h"
#include "../common/scpu_hw.h"

/* ---- flash_spi register map (quartus/nios/ip/flash_spi/flash_spi.vhd) --------- */
#define SPI_CTRL    0x00008040u   /* b0 csn (1=deasserted), b1 sel, b2 selck */
#define SPI_DATA    0x00008044u   /* W: start 8-bit shift; R: last rx byte    */
#define SPI_STATUS  0x00008048u   /* b0 busy, b1 err (sticky)                 */
#define SPI_BUSY    0x00000001u
#define SPI_ERR     0x00000002u
/* CTRL field combinations (CSn active-low: bit0=1 -> deasserted/high). */
#define CTRL_CSNHI_SEL      0x3u   /* csn=1, sel=1, selck=0 */
#define CTRL_CSNHI_SEL_CLK  0x7u   /* csn=1, sel=1, selck=1 (bank-1 latched, idle) */
#define CTRL_CSNLO_SEL_CLK  0x6u   /* csn=0 (asserted), sel=1, selck=1 (transacting) */

#define SPI_GUARD 200000u

#define GATE_PIO_BASE 0x00008060u

static int spi_wait_idle(void)
{
    unsigned g;
    for (g = 0; g < SPI_GUARD; g++)
        if ((mmio_read32(SPI_STATUS) & SPI_BUSY) == 0u)
            return 0;
    return 1;   /* timeout */
}

/* Shift one byte out and return the received byte; 0 on success. */
static int spi_xfer(uint8_t tx, uint8_t *rx)
{
    if (spi_wait_idle())
        return 1;
    mmio_write32(SPI_DATA, tx);
    if (spi_wait_idle())
        return 1;
    if (rx)
        *rx = (uint8_t)(mmio_read32(SPI_DATA) & 0xFFu);
    return 0;
}

int hal_flash_select_bank1(void)
{
    /* Move the bank latch only with CSn high, SCK low: SEL=1 then SELCK 0->1. */
    mmio_write32(SPI_CTRL, CTRL_CSNHI_SEL);
    mmio_write32(SPI_CTRL, CTRL_CSNHI_SEL_CLK);
    return (mmio_read32(SPI_STATUS) & SPI_ERR) ? 1 : 0;
}

int hal_flash_jedec(uint8_t id[3])
{
    int rc = 0;
    mmio_write32(SPI_CTRL, CTRL_CSNLO_SEL_CLK);       /* assert CSn, arms first_byte  */
    rc |= spi_xfer(0x9Fu, 0);                         /* opcode (whitelisted)         */
    rc |= spi_xfer(0x00u, &id[0]);
    rc |= spi_xfer(0x00u, &id[1]);
    rc |= spi_xfer(0x00u, &id[2]);
    mmio_write32(SPI_CTRL, CTRL_CSNHI_SEL_CLK);       /* deassert CSn                 */
    if (rc || (mmio_read32(SPI_STATUS) & SPI_ERR))
        return 1;
    return 0;
}

int hal_flash_read_open(uint32_t addr)
{
    int rc = 0;
    mmio_write32(SPI_CTRL, CTRL_CSNLO_SEL_CLK);       /* assert CSn, arms first_byte  */
    rc |= spi_xfer(0x03u, 0);                         /* READ opcode (whitelisted)    */
    rc |= spi_xfer((uint8_t)(addr >> 16), 0);
    rc |= spi_xfer((uint8_t)(addr >> 8), 0);
    rc |= spi_xfer((uint8_t)addr, 0);
    if (rc || (mmio_read32(SPI_STATUS) & SPI_ERR)) {
        mmio_write32(SPI_CTRL, CTRL_CSNHI_SEL_CLK);   /* deassert CSn on failure       */
        return 1;
    }
    return 0;                                         /* CSn stays asserted           */
}

int hal_flash_read_byte(uint8_t *out)
{
    return spi_xfer(0x00u, out);
}

void hal_flash_read_close(void)
{
    mmio_write32(SPI_CTRL, CTRL_CSNHI_SEL_CLK);       /* deassert CSn (bank latch held)*/
}

int hal_flash_idle_ok(void)
{
    uint32_t ctrl = mmio_read32(SPI_CTRL);
    uint32_t st   = mmio_read32(SPI_STATUS);
    if ((ctrl & 0x1u) == 0u)     /* CSn must be high (deasserted) */
        return 1;
    if (st & (SPI_BUSY | SPI_ERR))
        return 1;
    return 0;
}

/* ======================= DDR2 op HAL (ddr_cal.c binds to these) ================ */
enum {
    TEST_ADDR0 = SCPU_FPGA_RAM0_BASE + 0x1000u,
    TEST_ADDR1 = SCPU_FPGA_RAM0_BASE + 0x1004u,
    TEST_ADDR2 = SCPU_FPGA_RAM0_BASE + 0x1008u,
    TESTVALUE1 = 0x55AA6699u,
    TESTVALUE2 = 0x12345678u,
    TESTVALUE3 = 0xCAFEBABEu,
    DDR_INIT_GUARD  = 2000000,
    DDR_PHASE_GUARD = 100000
};

void ddr_delay(unsigned n)
{
    while (n--)
        __asm__ volatile ("nop");
}

int ddr_wait_init(void)
{
    unsigned g;
    for (g = 0; g < (unsigned)DDR_INIT_GUARD; g++)
        if (FW_STATUS & STATUS_DDR_INIT_DONE)
            return 0;
    return 1;   /* init-done timeout */
}

void ddr_enable(uint8_t v) { DDR2_ENABLE = v; }

void ddr_send_addr(uint16_t a)
{
    DDR2_ADDR_LOW  = (uint8_t)a;
    DDR2_ADDR_HIGH = (uint8_t)(a >> 8);
    ddr_delay(64);
}

void ddr_send_cmd(uint8_t c) { DDR2_COMMAND = c; ddr_delay(64); }

uint8_t ddr_additive_lat(void) { return (uint8_t)(DDR2_ADDITIVE_LAT & 0x0Fu); }

void ddr_set_readmode(uint8_t m) { DDR2_READMODE = m; }

int ddr_phase_step(uint8_t v)
{
    unsigned g;
    DDR2_PLLPHASE = v;
    for (g = 0; g < (unsigned)DDR_PHASE_GUARD; g++)
        if ((DDR2_PHASEDONE & 1u) != 0u) {
            ddr_delay(16);
            return 1;
        }
    ddr_delay(16);
    return 0;   /* PHASEDONE timeout */
}

void ddr_test_write(void)
{
    bridge_write32(TEST_ADDR0, TESTVALUE1);
    bridge_write32(TEST_ADDR1, TESTVALUE2);
    bridge_write32(TEST_ADDR2, TESTVALUE3);
}

int ddr_test_good(void)
{
    int good = 0;
    if (bridge_read32(TEST_ADDR0) == TESTVALUE1) good++;
    if (bridge_read32(TEST_ADDR1) == TESTVALUE2) good++;
    if (bridge_read32(TEST_ADDR2) == TESTVALUE3) good++;
    return good;
}

int hal_ddr_init(void) { return ddr_calibrate(); }


/* ======================= writes / handoff / gate ============================== */
void hal_write_word(uint32_t dest, uint32_t word)
{
    mmio_write32(dest, word);
}

int hal_host_idle_ok(void)
{
    /* Shared pure predicate against the actual fw-bridge reset state (0x38 / 0). */
    return handoff_host_idle(FW_CTRL, FW_AUX_CTRL);
}

void hal_gate_open(void)
{
    mmio_write32(GATE_PIO_BASE, 1u);   /* gate_pio DATA bit0 = 1 -> open */
}
