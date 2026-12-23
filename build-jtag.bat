@echo off
setlocal EnableExtensions EnableDelayedExpansion

rem Build and temporarily program the FPGA over JTAG as described in BUILDING.md.
rem Usage: build-jtag.bat [ROM_FILE] [JTAG_CABLE]

call :main %*
set "SCRIPT_RESULT=!ERRORLEVEL!"
goto :script_end

:main
if /I "%~1"=="--help" goto :usage
if /I "%~1"=="-h" goto :usage

pushd "%~dp0" || goto :fail
set "REPO_ROOT=%CD%"
set "APPROVED_ROM_SHA=30314d1ce44a8d262ef8adf0ecf2552d9b20b13763686381c57a697bd56039f3"

if not defined SCPU_ROM set "SCPU_ROM=C:\SCPU-ROM\supercpu.dos.2.04.bin"
if not "%~1"=="" set "SCPU_ROM=%~f1"
if not defined JTAG_CABLE set "JTAG_CABLE="
if not "%~2"=="" set "JTAG_CABLE=%~2"

echo.
echo Ultimate SuperCPU 128 - build and load over JTAG
echo ==================================================
echo Repository : %REPO_ROOT%
echo ROM        : %SCPU_ROM%
echo.

call :require_tool quartus_sh
if errorlevel 1 goto :fail
call :require_tool quartus_pgm
if errorlevel 1 goto :fail
call :require_tool nios2-elf-gcc
if errorlevel 1 goto :fail
call :require_tool make
if errorlevel 1 goto :fail
call :require_tool sha256sum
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

echo [1/3] Cleaning and building Nios firmware...
make -C firmware clean
if errorlevel 1 goto :fail
make -C firmware "SCPU_ROM=!SCPU_ROM_MAKE!"
if errorlevel 1 goto :fail

echo [2/3] Cleaning and building the FPGA image and baked power-on loader...
make -C quartus clean
if errorlevel 1 goto :fail
make -C quartus scpu128
if errorlevel 1 goto :fail
call :check_fpga_build
if errorlevel 1 goto :fail

echo [3/3] Programming the volatile SOF over JTAG...
echo.
echo IMPORTANT: This SOF loads its runtime and ROM from APPL in Bank 1.
echo If firmware or the ROM changed, first install the matching updater produced
echo by build-updater.bat. An unmatched APPL may fail validation or run old code.
choice /C YN /N /M "Is a matching APPL already installed in Bank 1? [Y/N] "
if errorlevel 2 goto :cancelled

echo Connected JTAG cables:
quartus_pgm -l
if errorlevel 1 goto :fail
if not defined JTAG_CABLE (
    set "JTAG_CABLE=USB-Blaster [USB-0]"
    set "CABLE_INPUT="
    set /p "CABLE_INPUT=Enter the exact cable name [!JTAG_CABLE!]: "
    if defined CABLE_INPUT set "JTAG_CABLE=!CABLE_INPUT!"
)
echo.
echo Target cable: !JTAG_CABLE!
echo The target must be an original Ultimate II+ with EP4CE22F17C8,
echo not an Ultimate II+L. Power off before inserting hardware, then connect
echo the USB-Blaster and power the computer on.
choice /C YN /N /M "Is the correct target connected and powered? [Y/N] "
if errorlevel 2 goto :cancelled

quartus_pgm -c "!JTAG_CABLE!" -m JTAG -o "p;quartus/output_files/ultimate-scpu128.sof"
if errorlevel 1 goto :fail

echo.
echo JTAG PROGRAMMING COMPLETE.
echo This image is volatile and disappears at power-off. Disconnect the
echo USB-Blaster before testing recovery or returning to the persistent image.
popd
exit /b 0

:check_fpga_build
if not exist "quartus\output_files\ultimate-scpu128.sof" (
    echo ERROR: Quartus produced no SOF.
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

:cancelled
echo Operation cancelled by user. No JTAG programming was performed.
popd
exit /b 2

:fail
echo.
echo BUILD OR JTAG PROGRAMMING FAILED. Review the error above.
popd 2>nul
exit /b 1

:usage
echo Usage: build-jtag.bat [ROM_FILE] [JTAG_CABLE]
echo.
echo Defaults:
echo   ROM_FILE    C:\SCPU-ROM\supercpu.dos.2.04.bin
echo   JTAG_CABLE  prompted after a successful build
echo.
echo Run this from the Intel FPGA Lite 18.1 Nios II Command Shell.
exit /b 0

:script_end
endlocal & exit /b %SCRIPT_RESULT%
