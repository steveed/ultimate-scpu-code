#ifndef SCPU_HW_H
#define SCPU_HW_H

#include <stdint.h>

#define JTAG_UART_BASE               0x00008000u
#define JTAG_UART_DATA               (*(volatile uint32_t *)(JTAG_UART_BASE + 0x00u))
#define JTAG_UART_CONTROL            (*(volatile uint32_t *)(JTAG_UART_BASE + 0x04u))

#define LED_PIO_BASE                 0x00008030u
#define FW_BASE                      0x04000000u

#define FW_CTRL                      (*(volatile uint32_t *)(FW_BASE + 0x00u))
#define FW_STATUS                    (*(volatile uint32_t *)(FW_BASE + 0x04u))
#define FW_DEBUG_SELECT              (*(volatile uint32_t *)(FW_BASE + 0x08u))
#define FW_DEBUG_DATA                (*(volatile uint32_t *)(FW_BASE + 0x0Cu))
#define FW_AUX_CTRL                  (*(volatile uint32_t *)(FW_BASE + 0x10u))
#define FW_MS                        (*(volatile uint32_t *)(FW_BASE + 0x14u))
#define FW_VDCQ_STATUS               (*(volatile uint32_t *)(FW_BASE + 0x18u))  /* [10:0] count, [16] overflow; write 1 = clear */
#define FW_VDCQ_POP                  (*(volatile uint32_t *)(FW_BASE + 0x1Cu))  /* read = head word, and pops it */
#define VDCQ_COUNT_MASK              0x000007FFu
#define VDCQ_OVERFLOW                0x00010000u
#define VDCQ_CLEAR                   0x00000001u
/* Queue word: bits 31:30 type (0 byte, 1 fill, 2 copy, 3 = second word of
 * a fill/copy), 23:8 address, 7:0 data / count (0 = 256) / fill value. */
#define VDCQ_TYPE(w)                 ((uint8_t)((w) >> 30))
#define VDCQ_ADDR(w)                 ((uint16_t)(((w) >> 8) & 0xFFFFu))
#define VDCQ_LOW(w)                  ((uint8_t)((w) & 0xFFu))

#define FW_DDR_IO_BASE               (FW_BASE + 0x000100u)
#define DDR2_ADDR_LOW                (*(volatile uint8_t *)(FW_DDR_IO_BASE + 0x00u))
#define DDR2_ADDR_HIGH               (*(volatile uint8_t *)(FW_DDR_IO_BASE + 0x01u))
#define DDR2_COMMAND                 (*(volatile uint8_t *)(FW_DDR_IO_BASE + 0x02u))
#define DDR2_PHASEDONE               (*(volatile uint8_t *)(FW_DDR_IO_BASE + 0x05u))
#define DDR2_READMODE                (*(volatile uint8_t *)(FW_DDR_IO_BASE + 0x08u))
#define DDR2_PLLPHASE                (*(volatile uint8_t *)(FW_DDR_IO_BASE + 0x09u))
#define DDR2_ENABLE                  (*(volatile uint8_t *)(FW_DDR_IO_BASE + 0x0Cu))
#define DDR2_WRITERECOVERY           (*(volatile uint8_t *)(FW_DDR_IO_BASE + 0x0Du))
#define DDR2_ADDITIVE_LAT            (*(volatile uint8_t *)(FW_DDR_IO_BASE + 0x0Eu))

#define FW_HOST_RAM_BASE             (FW_BASE + 0x010000u)
#define FW_HOST_IO_BASE              (FW_BASE + 0x020000u)

#define SCPU_FPGA_C64_CHAR_BASE      0x02FA0000u
#define SCPU_FPGA_RAM0_BASE          0x02FB0000u
#define SCPU_FPGA_ROM_SHADOW_BASE    0x02FC0000u
#define SCPU_FPGA_C64_SHADOW_BASE    0x02FD0000u
#define SCPU_FPGA_RAM1_BASE          0x02FE0000u
#define SCPU_VDC_RAM_BASE            0x02FF0000u

#define SCPU_ROM_IMAGE_SIZE          131072u
#define SCPU_BANK_SIZE               65536u
#define SCPU_VDC_TEXT_PLANE_BYTES    2048u

#define CTRL_ENABLE                  0x01u
#define CTRL_SOFT_RESET              0x02u
#define CTRL_HOST_STOP               0x04u
#define CTRL_TURBO                   0x08u
#define CTRL_JIFFY                   0x10u
#define CTRL_COL80_RELEASED          0x20u
#define CTRL_MIRROR_OFF              0x40u
#define CTRL_IRQ_MASK                0x80u

#define STATUS_DDR_INIT_DONE         0x00000001u
#define STATUS_DDR_CAL_DONE          0x00000002u
#define STATUS_DDR_IDLE              0x00000004u
#define STATUS_C128_STOPPED          0x00000008u
#define STATUS_C64_MODE              0x00000010u  /* core c64_mode latch (GO64) */
#define STATUS_RESET_IN              0x00000800u  /* C128 RESET line held low (sensed on the slot) */
#define STATUS_HOST_NMI              0x00001000u  /* firmware is asserting the host /NMI */
#define STATUS_HOST_NMI_SEEN         0x00002000u  /* sticky: a host /NMI was asserted since reset */

#define AUX_HOST_NMI                 0x01u
#define AUX_DMA_REL_OFF              0x02u  /* experiment: no /DMA refresh release window */
#define AUX_HOST_C64                 0x04u  /* the PHYSICAL machine is in C64 mode */
#define AUX_C64_WRITE_HANDOFF        0x40u  /* selector 01: accepted C64 post-fall write handoff */
#define AUX_C64_ADDR_PREDRIVE        0xA0u  /* diagnostic only: disrupts C64 VIC/DRAM refresh under traffic */
#define AUX_MMU_STALL(n)             ((((uint32_t)(n)) & 0xFFu) << 8)  /* bits 15..8: MMU-write pacing, clocks per $FF00/$D50x write; readback in bits 23..16 */

static inline void mmio_write32(uint32_t addr, uint32_t value)
{
    *(volatile uint32_t *)addr = value;
}

static inline uint32_t mmio_read32(uint32_t addr)
{
    return *(volatile uint32_t *)addr;
}

static inline void bridge_write8(uint32_t local_addr, uint8_t value)
{
    *(volatile uint8_t *)(FW_BASE + local_addr) = value;
}

static inline uint8_t bridge_read8(uint32_t local_addr)
{
    return *(volatile uint8_t *)(FW_BASE + local_addr);
}

/* Host (C128) RAM through the DMA window. Only served while the host is
 * stopped: a write during host run is acknowledged and dropped, a read
 * returns garbage. */
static inline void host_ram_write8(uint16_t host_addr, uint8_t value)
{
    bridge_write8(0x010000u + host_addr, value);
}

static inline uint8_t host_ram_read8(uint16_t host_addr)
{
    return bridge_read8(0x010000u + host_addr);
}

static inline void bridge_write32(uint32_t local_addr, uint32_t value)
{
    *(volatile uint32_t *)(FW_BASE + local_addr) = value;
}

static inline uint32_t bridge_read32(uint32_t local_addr)
{
    return *(volatile uint32_t *)(FW_BASE + local_addr);
}

#endif
