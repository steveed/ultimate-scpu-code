/*
 * ddr_hal_mock.c -- host double for ddr_hal.h. Models a DDR that calibrates on the first
 * mode (every read is good, so try_mode finds a full window) unless a knob injects an
 * init-done timeout, a phase-step timeout, or a no-window condition.
 */
#include "ddr_hal.h"
#include "ddr_hal_mock.h"

int  mock_ddr_init_timeout;
long mock_phase_fail_at;
int  mock_test_good_val;

static long g_phase_count;

void ddr_mock_reset(void)
{
    mock_ddr_init_timeout = 0;
    mock_phase_fail_at = -1;
    mock_test_good_val = 3;   /* all three test words read back -> healthy */
    g_phase_count = 0;
}

int ddr_wait_init(void)          { return mock_ddr_init_timeout ? 1 : 0; }
void ddr_enable(uint8_t v)       { (void)v; }
void ddr_send_addr(uint16_t a)   { (void)a; }
void ddr_send_cmd(uint8_t c)     { (void)c; }
uint8_t ddr_additive_lat(void)   { return 0; }
void ddr_set_readmode(uint8_t m) { (void)m; }
void ddr_test_write(void)        { }
int  ddr_test_good(void)         { return mock_test_good_val; }
void ddr_delay(unsigned n)       { (void)n; }

int ddr_phase_step(uint8_t v)
{
    (void)v;
    if (mock_phase_fail_at >= 0 && g_phase_count == mock_phase_fail_at) {
        g_phase_count++;
        return 0;   /* injected PHASEDONE timeout */
    }
    g_phase_count++;
    return 1;
}
