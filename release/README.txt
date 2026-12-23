Ultimate SuperCPU 128 - create, install, and recover
=====================================================

The distributed template does not contain the CMD SuperCPU DOS ROM. You must
supply your own legally obtained, unmodified SuperCPU DOS 2.04 ROM.

CREATE THE READY-TO-RUN UPDATER

1. Keep these files together in one folder:

     ultimate-scpu128-template.bin
     make-updater.bat
     make-updater.ps1
     README.txt
     SHA256SUMS.txt

2. Copy your ROM into that same folder and name it exactly:

     supercpu.dos.2.04.bin

   It must be exactly 131072 bytes. Do not rename a different ROM to match.

3. Double-click make-updater.bat.

4. Wait for SUCCESS. The script creates:

     ultimate-scpu128.u2p
     ultimate-scpu128.u2p.sha256

The script verifies the exact template, the ROM size and SHA-256, every nested
CRC, and the finished updater. A wrong ROM or damaged or mismatched template
produces no usable updater.

DO NOT try to flash ultimate-scpu128-template.bin. It is intentionally marked
incomplete and the installer will refuse it even if it is renamed.

INSTALL THE SUPERCPU 128 IMAGE

1. Copy ultimate-scpu128.u2p to a USB stick. The ROM file is not needed on the
   stick because your generated updater now contains it.
2. Disconnect any USB-Blaster or JTAG cable from the cartridge.
3. Insert the USB stick into the Ultimate-II+ and open its file browser.
4. Select ultimate-scpu128.u2p and choose Run Update.
5. At "Install SuperCPU 128 to Bank 1?", deliberately select Yes. No is the
   default.
6. Wait for "Done. SuperCPU 128 installed.", then power the machine off.
7. Power on normally. The cartridge should now boot as a SuperCPU 128.

Only runtime Bank 1 is written. Recovery Bank 0 is not touched.

The generated ultimate-scpu128.u2p contains your ROM. Do not redistribute it.

RESTORE STOCK ULTIMATE-II+ FIRMWARE

1. Obtain the official Ultimate-II+ updater named update_v3.15a.u2p:

     size:    2587584 bytes
     SHA-256: 923c512089eeecd506d221fb30fc695b4741d9dfc88328a373f2f9076526e546

2. Copy it to a USB stick.
3. Power the computer off and disconnect any USB-Blaster or JTAG cable.
4. Hold the MIDDLE cartridge button while powering on. Keep it held until the
   Ultimate-II+ Recovery screen appears.
5. Run update_v3.15a.u2p from the Ultimate menu and allow it to restore Bank 1.
6. Wait for completion before powering off or removing the USB stick.

Use the same recovery procedure if a SuperCPU installation is interrupted.
