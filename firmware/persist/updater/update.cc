/*
 * update.cc -- SCPU128 Bank-1 installer (runs on the Ultimate-II+ as a .u2p).
 *
 * This is the STOCK U2+ updater write path: it selects Bank 1 (REMOTE_FLASHSEL_1 only,
 * never _0) and programs exactly two slots through the upstream flash_buffer():
 *   FLASH_ID_BOOTFPGA <- our SuperCPU128 runtime bitstream (byte-swapped .swp)
 *   FLASH_ID_APPL     <- our SuperCPU128 application blob (firmware + 128K ROM)
 * Bank 0 (recovery) is never touched -- undo is the built-in MIDDLE-button recovery plus the
 * official 3.15a .u2p. No custom flash writer is linked; flash_buffer erases, programs, and
 * reads-back-verifies each page itself. APPL is not started if BOOTFPGA fails.
 *
 * Both embedded payloads are page-padded (0xFF) to a whole 256-byte page at build time, so the
 * final flash_buffer page write never reads past the payload. Before unprotecting or erasing
 * anything, BOTH payloads are preflighted (length + CRC32 of the padded artifact vs build-time
 * expectations); a corrupt/truncated build therefore writes nothing.
 */
#include "update_common.h"      /* stock updater helpers: setup(), screen, user_interface,
                                   flash_buffer(), write_protect(), REMOTE_FLASHSEL_*, FLASH_ID_* */
#include "preflight.h"
#include "rom_patch.h"
#include "scpu_payload_info.h"   /* generated from the PADDED artifacts: SCPU_{BOOTFPGA,APPL}_{LEN,CRC} */
#include "versions.h"            /* APPL_VERSION */

/* Embedded, page-padded payloads (update_binaries.s). */
extern "C" uint8_t _scpu_bootfpga_start;
extern "C" uint8_t _scpu_bootfpga_end;
extern "C" uint8_t _scpu_appl_start;
extern "C" uint8_t _scpu_appl_end;

/*
 * The release template is deliberately not installable. Its APPL contains a
 * zero-filled ROM segment and this record remains in TEMPLATE state. The local
 * injector patches the nested APPL CRCs, this whole-APPL CRC, and the state.
 * Volatile forces the Nios code to read the record instead of folding these
 * build-time values into instructions, keeping it safely patchable by structure.
 */
extern "C" __attribute__((used, section(".data.scpu_rom_patch")))
const volatile scpu_rom_patch_info scpu_rom_patch_record = {
    { 'S', 'C', 'P', 'U', '1', '2', '8', 'R',
      'O', 'M', 'P', 'A', 'T', 'C', 'H', '1' },
    SCPU_ROM_PATCH_VERSION,
    SCPU_ROM_PATCH_STATE_TEMPLATE,
    SCPU_APPL_LEN,
    SCPU_APPL_CRC,
    ~SCPU_APPL_CRC,
    SCPU_ROM_PATCH_ROM_LEN,
    SCPU_ROM_PATCH_ZERO_CRC,
    ~SCPU_ROM_PATCH_ZERO_CRC
};
typedef char scpu_patch_record_wire_size[(sizeof(scpu_rom_patch_info) == 48u) ? 1 : -1];

/* Bank-1 slot region sizes (must equal flash_addresses_u2p in w25q_flash.cc). */
#define SCPU_BOOTFPGA_REGION 0x0C0000u   /* [0x000000, 0x0C0000) */
#define SCPU_APPL_REGION     0x140000u   /* [0x0C0000, 0x200000) */

/*
 * Confirmation that TRULY defaults to No. The stock popup(msg, BUTTON_YES|BUTTON_NO) focuses
 * YES by default (UIPopup::active_button==0 -> first enabled button, which is YES), so a
 * reflexive Return would install. The custom overload takes an explicit button order: index 0
 * is the default-focused button, and UIPopup::poll returns (1<<index). We put "No" at index 0
 * so Return/Space returns (1<<0) and only an explicit "Yes" returns (1<<1). We proceed ONLY on
 * the Yes code.
 */
static const char *k_confirm_names[] = { "No", "Yes" };
static const char  k_confirm_keys[]  = { 'n', 'y' };
#define CONFIRM_ABORT_INDEX   0
#define CONFIRM_PROCEED_INDEX 1
#define CONFIRM_PROCEED_CODE  (1 << CONFIRM_PROCEED_INDEX)   /* == 2, explicit Yes */
#define CONFIRM_DEFAULT_CODE  (1 << CONFIRM_ABORT_INDEX)     /* == 1, what Return yields */
/* Static proof of the property (the toolchain predates C++11 static_assert): a false condition
 * makes a negative-size array typedef, which fails to compile. The default-focused button is the
 * abort button, and the proceed code is distinct from the default/Return result. */
#define SCPU_STATIC_ASSERT(cond, tag) typedef char scpu_sa_##tag[(cond) ? 1 : -1]
SCPU_STATIC_ASSERT(CONFIRM_ABORT_INDEX == 0, abort_is_default_focus);
SCPU_STATIC_ASSERT(CONFIRM_PROCEED_CODE != CONFIRM_DEFAULT_CODE, proceed_differs_from_default);
SCPU_STATIC_ASSERT(CONFIRM_PROCEED_CODE == 2, proceed_is_yes_code);
SCPU_STATIC_ASSERT(CONFIRM_DEFAULT_CODE == 1, default_is_no_code);

void do_update(void)
{
    uint32_t actual_appl_len;
    uint32_t expected_appl_len;
    uint32_t expected_appl_crc;
    scpu_rom_patch_result patch_result;

    /* Bank-1 select ONLY. This binary contains no REMOTE_FLASHSEL_0. */
    REMOTE_FLASHSEL_1;
    REMOTE_FLASHSELCK_0;
    REMOTE_FLASHSELCK_1;

    setup("\033\025** SuperCPU 128 Installer **\n\033\037");

    console_print(screen, "\nInstalls SuperCPU 128 into Bank 1 (Runtime FPGA + Application).\n"
                          "Bank 0 recovery is NOT touched. To undo: hold the MIDDLE button at\n"
                          "power-on, then run the official Ultimate-II+ 3.15a .u2p.\n\n");

    actual_appl_len = (uint32_t)(&_scpu_appl_end - &_scpu_appl_start);
    patch_result = scpu_rom_patch_validate(&scpu_rom_patch_record, actual_appl_len);
    if (patch_result != SCPU_ROM_PATCH_OK) {
        console_print(screen, "\033\022Updater is not personalized: ");
        console_print(screen, scpu_rom_patch_strerror(patch_result));
        console_print(screen, ".\nNothing was written. Run make-updater.bat first.\n\033\037");
        while (1) { }
    }
    expected_appl_len = scpu_rom_patch_record.appl_len;
    expected_appl_crc = scpu_rom_patch_record.appl_crc;

    /* Explicit confirmation; genuinely defaults to No (see notes above). */
    if (user_interface->popup("Install SuperCPU 128 to Bank 1?", 2, k_confirm_names, k_confirm_keys)
            != CONFIRM_PROCEED_CODE) {
        console_print(screen, "\nAborted. Nothing was written. Power OFF now.\n");
        while (1) { }
    }

    /* Preflight BOTH embedded payloads BEFORE unprotecting or erasing anything. A corrupt or
     * truncated build writes nothing. Lengths/CRCs are of the page-padded artifacts. */
    if (scpu_preflight(&_scpu_bootfpga_start, &_scpu_bootfpga_end,
                       SCPU_BOOTFPGA_LEN, SCPU_BOOTFPGA_CRC, SCPU_BOOTFPGA_REGION) != PF_OK ||
        scpu_preflight(&_scpu_appl_start, &_scpu_appl_end,
                       expected_appl_len, expected_appl_crc, SCPU_APPL_REGION) != PF_OK) {
        console_print(screen, "\n\033\022Embedded payload check FAILED. Nothing written.\n\033\037");
        while (1) { }
    }

    Flash *flash = get_flash();
    flash->protect_disable();

    /* Stock updater write path: erase + program + read-back verify, per page. */
    console_print(screen, "Flashing Runtime FPGA...\n");
    bool ok = flash_buffer(flash, screen, FLASH_ID_BOOTFPGA,
                           &_scpu_bootfpga_start, &_scpu_bootfpga_end, "", "SuperCPU128 Runtime FPGA");
    if (ok) {
        console_print(screen, "Flashing Application...\n");
        ok = flash_buffer(flash, screen, FLASH_ID_APPL,
                          &_scpu_appl_start, &_scpu_appl_end, APPL_VERSION, "SuperCPU128 Application");
    }

    /* Restore write protection on every post-unprotect exit (best effort). */
    write_protect(flash, 2048);

    if (ok) {
        console_print(screen, "\n\033\025Done. SuperCPU 128 installed. Power OFF the machine now.\n\033\037");
    } else {
        console_print(screen, "\n\033\022Install FAILED. Hold the MIDDLE button at power-on for recovery,\n"
                              "then run the official 3.15a .u2p.\n\033\037");
    }
    while (1) { }
}

extern "C" int ultimate_main(int argc, char *argv[])
{
    (void)argc; (void)argv;
    do_update();
    return 0;
}
