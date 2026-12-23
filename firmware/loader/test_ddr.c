/*
 * test_ddr.c -- host unit test for ddr_calibrate() (ddr_cal.c) via the mock DDR HAL.
 * Proves the healthy calibration succeeds and, critically, that a PHASEDONE (phase-step)
 * timeout is NOT ignored -- it fails calibration so the loader keeps the gate closed and
 * reports LED_ERR_DDR. Also covers the init-done timeout and the no-window/exhausted path.
 */
#include "ddr_hal.h"
#include "ddr_hal_mock.h"
#include <stdio.h>

static int g_fail;
#define CHECK(cond, msg) do { \
    if (cond) printf("  PASS %s\n", (msg)); \
    else { printf("  FAIL %s\n", (msg)); g_fail++; } } while (0)

int main(void)
{
    ddr_mock_reset();
    CHECK(ddr_calibrate() == 0, "healthy: DDR calibrates (window found + verified)");

    ddr_mock_reset(); mock_ddr_init_timeout = 1;
    CHECK(ddr_calibrate() != 0, "init-done timeout -> calibration fails");

    ddr_mock_reset(); mock_phase_fail_at = 5;   /* fail a read-clock phase step mid-sweep */
    CHECK(ddr_calibrate() != 0, "read-clock phase-step timeout -> fails (not ignored)");

    ddr_mock_reset(); mock_test_good_val = 0;   /* never a usable window -> exhaust attempts */
    CHECK(ddr_calibrate() != 0, "no read window -> calibration fails (exhausted)");

    if (g_fail == 0) { printf("ALL PASS\n"); return 0; }
    printf("FAILED (%d)\n", g_fail); return 1;
}
