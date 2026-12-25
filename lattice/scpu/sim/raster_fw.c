/* Firmware for tb_raster_sync: put a small C64 program where the core finds its
 * ROM and RAM, and start the core at once in C64 mode. */
#include "common/scpu_hw.h"

/* Metal Dust's search for raster line $FE, byte for byte from "lda #$FE" on. */
static const uint8_t program[] = {
    0x78, 0xD8, 0xA2, 0xFF, 0x9A,       /* sei cld ldx #$ff txs */
    0xA9, 0x2F, 0x85, 0x00,             /* I/O in, ROMs out */
    0xA9, 0x35, 0x85, 0x01,
    0xA9, 0xFF, 0x85, 0x40,             /* the NTSC flag */
    0x8D, 0x7A, 0xD0,                   /* sta $d07a: 1 MHz */
    0xEA, 0xEA, 0xEA, 0xEA,
    0xA9, 0xFE,                         /*        lda #$fe */
    0xCD, 0x12, 0xD0,                   /* poll:  cmp $d012 */
    0xD0, 0xFB,                         /*        bne poll */
    0xA0, 0x09,                         /*        ldy #9 */
    0x88, 0xD0, 0xFD,                   /* delay: dey, bne delay */
    0xAD, 0x40, 0x00,                   /*        lda flag */
    0xD0, 0x00, 0xD0, 0x00,
    0xA9, 0xFE,
    0xCD, 0x12, 0xD0,                   /*        cmp $d012 */
    0xD0, 0xE8,                         /*        bne poll */
    0x8D, 0x20, 0xD0,                   /* converged: sta $d020 */
    0x4C, 0x35, 0xE0,
};

void platform_start(void)
{
    static const uint32_t places[] = { 0x02FD0000u, 0x02FB0000u, 0x0F000000u >> 4, SCPU_FPGA_ROM_SHADOW_BASE };

    for (uint32_t p = 0; p < 4; p++) {
        for (uint32_t i = 0; i < sizeof(program); i++)
            bridge_write8(places[p] + 0xE000u + i, program[i]);
        bridge_write8(places[p] + 0xFFFCu, 0x00);
        bridge_write8(places[p] + 0xFFFDu, 0xE0);
    }
    FW_CTRL = CTRL_SOFT_RESET | CTRL_HOST_STOP | CTRL_TURBO | CTRL_JIFFY | CTRL_COL80_RELEASED;
    *(volatile uint32_t *)0x00008060u = 3;      /* open the gate, once armed */
    while (!(FW_STATUS & STATUS_C128_STOPPED))
        ;
    FW_AUX_CTRL = AUX_MMU_STALL(19) | AUX_HOST_C64 | AUX_C64_WRITE_HANDOFF;
    FW_CTRL = CTRL_ENABLE | CTRL_HOST_STOP | CTRL_TURBO | CTRL_JIFFY | CTRL_COL80_RELEASED;
}

int main(void)
{
    for (;;)
        ;
}
