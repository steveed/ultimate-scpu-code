/*
 * ddr_hal.h -- the small operation set the DDR2 calibration control flow (ddr_cal.c)
 * depends on. hal_nios.c binds these to real MMIO (DDR2_* registers via the fw bridge);
 * ddr_hal_mock.c models a calibratable DDR with an injectable phase-step timeout so the
 * calibration's timeout handling is unit-tested on the host (test_ddr.c).
 */
#ifndef LOADER_DDR_HAL_H
#define LOADER_DDR_HAL_H

#include <stdint.h>

int      ddr_wait_init(void);       /* bounded wait for DDR init-done; 0 ok, 1 timeout   */
void     ddr_enable(uint8_t v);     /* DDR2_ENABLE = v                                   */
void     ddr_send_addr(uint16_t a); /* mode-register address strobe                      */
void     ddr_send_cmd(uint8_t c);   /* mode-register command strobe                      */
uint8_t  ddr_additive_lat(void);    /* DDR2_ADDITIVE_LAT & 0x0F                           */
void     ddr_set_readmode(uint8_t m);/* DDR2_READMODE = m                                */
int      ddr_phase_step(uint8_t v); /* one PLL phase step; 1 = phasedone, 0 = TIMEOUT    */
void     ddr_test_write(void);      /* write the 3 DDR test words                         */
int      ddr_test_good(void);       /* read the 3 test words once; count matches (0..3)   */
void     ddr_delay(unsigned n);     /* short bounded delay                               */

/* Full firmware-owned mode-register init + read-clock calibration. 0 on success (cal_done
 * asserted), nonzero on init timeout, phase-step timeout, or exhausted attempts. */
int ddr_calibrate(void);

#endif /* LOADER_DDR_HAL_H */
