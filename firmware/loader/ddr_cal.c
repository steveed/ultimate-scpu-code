/*
 * ddr_cal.c -- firmware-owned DDR2 mode-register init + read-clock calibration control
 * flow, ported from the proven firmware/boot/main.c bring-up and factored behind ddr_hal.h
 * so it is shared by the Nios target (real MMIO) and a host unit test (injectable
 * phase-step timeout). Unlike the original, EVERY ddr_phase_step() timeout is propagated
 * as a calibration failure so a missing PHASEDONE can never silently continue from a stale
 * phase.
 */
#include "ddr_hal.h"

enum {
    MR         = 0x0232,
    EMROCD_AL0 = 0x4780,
    EMR_AL0    = 0x4442,
    EMROCD_AL1 = 0x4788,
    EMR_AL1    = 0x444A,
    EMR2       = 0x8000,
    EMR3       = 0xC000,
    DLLRST     = 0x0100,

    CLK_DIVIDER     = 10,
    VCO_PHASE_STEPS = 8,
    PHASE_STEPS     = CLK_DIVIDER * VCO_PHASE_STEPS,

    MOVE_WRITE_CLOCK = 0x34,
    MOVE_READ_CLOCK  = 0x35
};

/* Sweep the read clock across a mode; find + center the widest good window; verify.
 * Returns 1 = calibrated, 0 = no usable window, -1 = phase-step TIMEOUT (fatal). */
static int try_mode(uint8_t mode)
{
    int phase, rep, good, state = 0, last_begin = 0, best_pos = -1, best_length = 0;

    ddr_test_write();
    ddr_set_readmode(mode);
    ddr_delay(256);

    for (phase = 0; phase < (2 * PHASE_STEPS); phase++) {
        good = 0;
        for (rep = 0; rep < 7; rep++)
            good += ddr_test_good();          /* 0..3 per read -> 0..21 over 7 reps */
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
        if (ddr_phase_step(MOVE_READ_CLOCK) == 0)
            return -1;                         /* phasedone timeout -> fatal */
    }
    if (state == 1 && ((2 * PHASE_STEPS) - last_begin) > best_length) {
        best_length = (2 * PHASE_STEPS) - last_begin;
        best_pos = last_begin + (best_length >> 1);
    }
    if (best_pos < 0 || best_length < 8)
        return 0;

    for (phase = 0; phase < best_pos; phase++)
        if (ddr_phase_step(MOVE_READ_CLOCK) == 0)
            return -1;

    for (rep = 0; rep < 64; rep++)
        if (ddr_test_good() != 3)
            return 0;
    return 1;
}

int ddr_calibrate(void)
{
    int attempt, mode, r;

    if (ddr_wait_init())
        return 1;

    ddr_enable(7);                             /* clock + odt + refresh, cal_done still 0 */
    ddr_delay(1000);

    ddr_send_addr(0x0400); ddr_send_cmd(2);    /* precharge all */
    ddr_send_addr(EMR2);   ddr_send_cmd(0);
    ddr_send_addr(EMR3);   ddr_send_cmd(0);
    ddr_send_addr(ddr_additive_lat() ? EMROCD_AL1 : EMROCD_AL0); ddr_send_cmd(0);
    ddr_send_addr(DLLRST); ddr_send_cmd(0);
    ddr_send_addr(0x0400); ddr_send_cmd(2);    /* precharge all */
    ddr_send_cmd(1); ddr_send_cmd(1); ddr_send_cmd(1); ddr_send_cmd(1); /* 4x refresh */
    ddr_send_addr(MR); ddr_send_cmd(0);
    ddr_send_addr(ddr_additive_lat() ? EMR_AL1 : EMR_AL0); ddr_send_cmd(0);
    ddr_delay(1000);

    for (attempt = 0; attempt < 8; attempt++) {
        for (mode = 7; mode >= 0; mode--) {
            r = try_mode((uint8_t)mode);
            if (r == 1) {
                ddr_enable(0x87);              /* assert cal_done */
                ddr_delay(1000);
                return 0;
            }
            if (r < 0)
                return 1;                      /* phase-step timeout -> fail, gate stays closed */
        }
        if (ddr_phase_step(MOVE_WRITE_CLOCK) == 0)
            return 1;                          /* write-clock phase-step timeout -> fail */
    }
    return 1;                                  /* exhausted all attempts/modes */
}
