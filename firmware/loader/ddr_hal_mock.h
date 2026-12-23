/*
 * ddr_hal_mock.h -- host controls for the DDR calibration unit test (test_ddr.c).
 */
#ifndef DDR_HAL_MOCK_H
#define DDR_HAL_MOCK_H

extern int  mock_ddr_init_timeout; /* ddr_wait_init -> timeout                          */
extern long mock_phase_fail_at;    /* -1 never; else the Nth ddr_phase_step returns 0    */
extern int  mock_test_good_val;    /* ddr_test_good return (3 = healthy, 0 = no window)  */

void ddr_mock_reset(void);

#endif /* DDR_HAL_MOCK_H */
