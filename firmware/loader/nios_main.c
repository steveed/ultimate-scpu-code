/*
 * nios_main.c -- Nios entry for the boot-RAM loader. Runs loader_run(); on success the
 * gate is already open, so it transfers directly to the validated runtime entry at
 * on-chip 0. On any failure the gate stays closed and it shows the bounded LED code
 * (N blinks, pause, repeat) forever. Never returns.
 */
#include "loader.h"
#include "hal.h"
#include "../common/scpu_hw.h"

static void led(uint32_t on)
{
    mmio_write32(LED_PIO_BASE, on ? 1u : 0u);
}

static void busy_delay(uint32_t n)
{
    while (n--)
        __asm__ volatile ("nop");
}

/* Blink `code` times, long pause, repeat forever (bounded LED failure indication). */
static void led_code_forever(int code)
{
    int i;
    for (;;) {
        for (i = 0; i < code; i++) {
            led(1); busy_delay(2000000u);
            led(0); busy_delay(2000000u);
        }
        busy_delay(10000000u);
    }
}

void loader_main(void)
{
    uint32_t entry = 0;
    int rc = loader_run(&entry);

    if (rc == LED_OK) {
        /* Gate open + everything validated: transfer directly to runtime at 0. */
        __asm__ volatile ("jmp %0" :: "r"(entry));
    }

    /* Best-effort: leave the flash CSn deasserted before halting on the LED code. */
    hal_flash_read_close();
    led_code_forever(rc);
}
