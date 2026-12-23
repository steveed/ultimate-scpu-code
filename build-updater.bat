@echo off
setlocal EnableExtensions EnableDelayedExpansion

rem Build the ROM-free release kit and verify a local personalized Bank-1 updater.
rem Usage: build-updater.bat [ROM_FILE] [UPSTREAM_DIR] [USB_DESTINATION]

call :main %*
set "SCRIPT_RESULT=!ERRORLEVEL!"
goto :script_end

:main
if /I "%~1"=="--help" goto :usage
if /I "%~1"=="-h" goto :usage

pushd "%~dp0" || goto :fail
set "REPO_ROOT=%CD%"
set "PINNED_UPSTREAM=dddd29b25d64c79d3a8cab95d8b86e1f8cafb816"
set "APPROVED_ROM_SHA=30314d1ce44a8d262ef8adf0ecf2552d9b20b13763686381c57a697bd56039f3"

if not defined SCPU_ROM set "SCPU_ROM=C:\SCPU-ROM\supercpu.dos.2.04.bin"
if not "%~1"=="" set "SCPU_ROM=%~f1"

if not defined UPSTREAM_DIR (
    for %%D in ("%REPO_ROOT%\..\1541ultimate-upstream") do set "UPSTREAM_DIR=%%~fD"
)
if not "%~2"=="" set "UPSTREAM_DIR=%~f2"

if not defined USB_DEST set "USB_DEST="
if not "%~3"=="" set "USB_DEST=%~3"

echo.
echo Ultimate SuperCPU 128 - build persistent updater
echo ==================================================
echo Repository : %REPO_ROOT%
echo ROM        : %SCPU_ROM%
echo Upstream   : %UPSTREAM_DIR%
echo.

call :require_tool quartus_sh
if errorlevel 1 goto :fail
call :require_tool nios2-elf-gcc
if errorlevel 1 goto :fail
call :require_tool nios2-elf-objcopy
if errorlevel 1 goto :fail
call :require_tool make
if errorlevel 1 goto :fail
call :require_tool gcc
if errorlevel 1 goto :fail
call :require_tool bash
if errorlevel 1 goto :fail
call :require_tool sha256sum
if errorlevel 1 goto :fail
call :require_tool git
if errorlevel 1 goto :fail
call :require_tool python
if errorlevel 1 goto :fail

quartus_sh --version | findstr /C:"Version 18.1" >nul
if errorlevel 1 (
    echo ERROR: Quartus 18.1 is required. Open the Intel FPGA Lite 18.1
    echo        Nios II Command Shell, then run this batch file again.
    goto :fail
)

for /f "delims=" %%V in ('nios2-elf-gcc -dumpversion') do set "NIOS_GCC=%%V"
if not "!NIOS_GCC!"=="5.3.0" (
    echo ERROR: Expected Nios II GCC 5.3.0, but found !NIOS_GCC!.
    goto :fail
)

if not exist "%SCPU_ROM%" (
    echo ERROR: SuperCPU DOS ROM not found:
    echo        %SCPU_ROM%
    echo Supply it as the first argument or set SCPU_ROM.
    goto :fail
)
for %%F in ("%SCPU_ROM%") do set "ROM_SIZE=%%~zF"
if not "!ROM_SIZE!"=="131072" (
    echo ERROR: The ROM must be exactly 131072 bytes; found !ROM_SIZE!.
    goto :fail
)
set "SCPU_ROM_MAKE=%SCPU_ROM:\=/%"
for /f "tokens=1" %%H in ('sha256sum "!SCPU_ROM_MAKE!"') do set "SOURCE_ROM_SHA=%%H"
if /I not "!SOURCE_ROM_SHA!"=="!APPROVED_ROM_SHA!" (
    echo ERROR: The ROM is not the approved SuperCPU DOS 2.04 image.
    echo Expected SHA-256: !APPROVED_ROM_SHA!
    echo Actual SHA-256:   !SOURCE_ROM_SHA!
    goto :fail
)
set "UPSTREAM_MAKE=%UPSTREAM_DIR:\=/%"

echo [1/8] Cleaning and building Nios firmware...
make -C firmware clean
if errorlevel 1 goto :fail
make -C firmware "SCPU_ROM=!SCPU_ROM_MAKE!"
if errorlevel 1 goto :fail

echo [2/8] Cleaning and building the FPGA image and baked power-on loader...
make -C quartus clean
if errorlevel 1 goto :fail
make -C quartus scpu128
if errorlevel 1 goto :fail
call :check_fpga_build
if errorlevel 1 goto :fail

echo [3/8] Building and testing persistent-payload tools...
make -C firmware/persist clean all check
if errorlevel 1 goto :fail
gcc -std=c99 -Wall -Wextra -O2 firmware/persist/tools/swap.c -o firmware/persist/tools/swap.exe
if errorlevel 1 goto :fail
if not exist "firmware\persist\result" mkdir "firmware\persist\result"

echo [4/8] Extracting runtime firmware and auditing the 128 KiB ROM...
nios2-elf-objcopy -O binary --only-section=.text --only-section=.rwdata firmware/scpu128/result/ultimate-scpu128-firmware.elf firmware/persist/result/runtime.bin
if errorlevel 1 goto :fail
nios2-elf-objcopy -O binary --only-section=.scpu_rom firmware/scpu128/result/ultimate-scpu128-firmware.elf firmware/persist/result/rom.bin
if errorlevel 1 goto :fail
for %%F in ("firmware\persist\result\runtime.bin") do set "RUNTIME_SIZE=%%~zF"
for %%F in ("firmware\persist\result\rom.bin") do set "PACKED_ROM_SIZE=%%~zF"
if not "!PACKED_ROM_SIZE!"=="131072" (
    echo ERROR: Extracted ROM is !PACKED_ROM_SIZE! bytes, not 131072.
    goto :fail
)
if !RUNTIME_SIZE! LSS 1 (
    echo ERROR: Extracted runtime is empty.
    goto :fail
)
if !RUNTIME_SIZE! GTR 32768 (
    echo ERROR: Extracted runtime is !RUNTIME_SIZE! bytes; maximum is 32768.
    goto :fail
)
for /f "tokens=1" %%H in ('sha256sum "firmware/persist/result/rom.bin"') do set "PACKED_ROM_SHA=%%H"
if /I not "!PACKED_ROM_SHA!"=="!SOURCE_ROM_SHA!" (
    echo ERROR: Extracted ROM does not match the supplied ROM.
    goto :fail
)

echo [5/8] Creating BOOTFPGA and the zero-ROM APPL template...
firmware\persist\tools\swap.exe quartus/output_files/ultimate-scpu128.rbf firmware/persist/result/scpu128-bootfpga.swp
if errorlevel 1 goto :fail
python -c "from pathlib import Path; Path(r'firmware/persist/result/rom-template-zero.bin').write_bytes(bytes(131072))"
if errorlevel 1 goto :fail
firmware\persist\pack_app.exe firmware/persist/result/scpu128-appl-template.blob --entry 0x0 0x0:firmware/persist/result/runtime.bin 0x04f00000:firmware/persist/result/rom-template-zero.bin
if errorlevel 1 goto :fail
firmware\persist\verify_app.exe firmware/persist/result/scpu128-appl-template.blob
if errorlevel 1 goto :fail

echo [6/8] Preparing the pinned Ultimate-II+ updater dependency...
if not exist "%UPSTREAM_DIR%\.git" (
    echo Cloning the upstream updater framework...
    git clone https://github.com/GideonZ/1541ultimate.git "%UPSTREAM_DIR%"
    if errorlevel 1 goto :fail
    git -C "%UPSTREAM_DIR%" checkout %PINNED_UPSTREAM%
    if errorlevel 1 goto :fail
)
for /f "delims=" %%H in ('git -C "%UPSTREAM_DIR%" rev-parse HEAD') do set "UPSTREAM_HEAD=%%H"
if /I not "!UPSTREAM_HEAD!"=="%PINNED_UPSTREAM%" (
    echo ERROR: The upstream checkout is at !UPSTREAM_HEAD!.
    echo        Required commit: %PINNED_UPSTREAM%
    echo Resolve any upstream work, then run:
    echo   git -C "%UPSTREAM_DIR%" checkout %PINNED_UPSTREAM%
    goto :fail
)
git -C "%UPSTREAM_DIR%" submodule update --init software/httpd software/lwip
if errorlevel 1 goto :fail
make -C "!UPSTREAM_MAKE!/tools" hex2bin
if errorlevel 1 goto :fail
make -C "!UPSTREAM_MAKE!/software/nios_appl_bsp"
if errorlevel 1 goto :fail
make -C "!UPSTREAM_MAKE!/target/libs/nios2/lwip"
if errorlevel 1 goto :fail

echo [7/8] Building and verifying the ROM-free release template...
bash firmware/persist/updater/build_u2p.sh firmware/persist/result/scpu128-bootfpga.swp firmware/persist/result/scpu128-appl-template.blob "!UPSTREAM_MAKE!"
if errorlevel 1 goto :fail
pushd release
sha256sum -c SHA256SUMS.txt
set "VERIFY_RESULT=!ERRORLEVEL!"
popd
if not "!VERIFY_RESULT!"=="0" goto :fail

echo Creating and reread-verifying a local personalized updater...
call release\make-updater.bat "!SCPU_ROM!" "%REPO_ROOT%\firmware\persist\result\ultimate-scpu128.u2p" "%REPO_ROOT%\release\ultimate-scpu128-template.bin"
if errorlevel 1 goto :fail
if not exist "firmware\persist\result\ultimate-scpu128.u2p" goto :fail

echo [8/8] Optionally copying the verified personalized updater to USB...
if not defined USB_DEST (
    set /p "USB_DEST=USB drive or folder (for example E:\), or type SKIP: "
)
if /I "!USB_DEST!"=="SKIP" goto :install_steps
if not defined USB_DEST goto :install_steps
if not exist "!USB_DEST!" (
    echo ERROR: USB destination does not exist: !USB_DEST!
    goto :fail
)
copy /Y "firmware\persist\result\ultimate-scpu128.u2p" "!USB_DEST!\ultimate-scpu128.u2p" >nul
if errorlevel 1 goto :fail
copy /Y "firmware\persist\result\ultimate-scpu128.u2p.sha256" "!USB_DEST!\ultimate-scpu128.u2p.sha256" >nul
if errorlevel 1 goto :fail
copy /Y "release\README.txt" "!USB_DEST!\SCPU128-README.txt" >nul
if errorlevel 1 goto :fail
echo Copied the personalized updater and verification files to !USB_DEST!.

:install_steps
echo.
echo BUILD COMPLETE. The ROM-free release kit is in release\.
echo A verified local updater is in firmware\persist\result\ultimate-scpu128.u2p.
echo The updater cannot safely start itself from this PC.
echo To install it permanently in Bank 1:
echo   1. Disconnect the USB-Blaster/JTAG cable.
echo   2. Insert the USB stick in the Ultimate II+.
echo   3. Boot the stock menu ^(hold the middle button at power-on if needed^).
echo   4. Run ultimate-scpu128.u2p and deliberately select Yes.
echo   5. Wait for "Done. SuperCPU 128 installed." before powering off.
echo.
echo Bank 0 recovery is not written.
popd
exit /b 0

:check_fpga_build
if not exist "quartus\output_files\ultimate-scpu128.sof" (
    echo ERROR: Quartus produced no SOF.
    exit /b 1
)
if not exist "quartus\output_files\ultimate-scpu128.rbf" (
    echo ERROR: Quartus produced no RBF.
    exit /b 1
)
findstr /R /C:"Flow Status.*Successful" "quartus\output_files\ultimate-scpu128.flow.rpt" >nul
if errorlevel 1 (
    echo ERROR: Quartus flow status is not Successful.
    exit /b 1
)
echo Quartus flow status:
findstr /C:"Flow Status" "quartus\output_files\ultimate-scpu128.flow.rpt"
findstr /R /C:"Slack : -" "quartus\output_files\ultimate-scpu128.sta.summary" >nul
if not errorlevel 1 (
    echo.
    echo ERROR: TimeQuest reported negative slack:
    findstr /N /R /C:"Slack : -" "quartus\output_files\ultimate-scpu128.sta.summary"
    echo This release requires non-negative slack at every reported corner.
    exit /b 1
)
exit /b 0

:require_tool
where %~1 >nul 2>nul
if errorlevel 1 (
    echo ERROR: Required tool '%~1' is not available.
    echo Open Intel FPGA Lite 18.1 ^> Nios II Command Shell and try again.
    exit /b 1
)
exit /b 0

:fail
echo.
echo BUILD FAILED. Review the error above; no updater was installed by this script.
popd 2>nul
exit /b 1

:usage
echo Usage: build-updater.bat [ROM_FILE] [UPSTREAM_DIR] [USB_DESTINATION]
echo.
echo Defaults:
echo   ROM_FILE        C:\SCPU-ROM\supercpu.dos.2.04.bin
echo   UPSTREAM_DIR    ..\1541ultimate-upstream
echo   USB_DESTINATION prompted after a successful build
echo.
echo Run this from the Intel FPGA Lite 18.1 Nios II Command Shell.
exit /b 0

:script_end
endlocal & exit /b %SCRIPT_RESULT%
