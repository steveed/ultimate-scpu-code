/*
 * update_binaries.s -- embeds ONLY the two SCPU128 Bank-1 payloads in the updater template.
 * No recovery image, no Bank-0 payload, no cartridge/drive ROMs. At build time the APPL's
 * 128 KiB ROM segment is all zeros; make-updater.bat replaces it before the file gains a .u2p
 * extension. The included files are PAGE-PADDED (0xFF) to whole 256-byte pages, so the stock
 * flash_buffer's final page write never reads past a payload. The *_end symbols include padding.
 */
    .section ".rodata"

    .global _scpu_bootfpga_start
    .global _scpu_bootfpga_end
    .global _scpu_appl_start
    .global _scpu_appl_end

    .align 4
_scpu_bootfpga_start:
    .incbin "scpu128-bootfpga.pad"
_scpu_bootfpga_end:

    .align 4
_scpu_appl_start:
    .incbin "scpu128-appl.pad"
_scpu_appl_end:
