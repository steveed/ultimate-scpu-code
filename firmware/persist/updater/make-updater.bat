@echo off
setlocal EnableExtensions

set "SCRIPT_DIR=%~dp0"
set "ROM_FILE=%~1"
set "OUTPUT_FILE=%~2"
set "TEMPLATE_FILE=%~3"
set "WAIT_AT_END=0"

if not defined ROM_FILE (
    set "ROM_FILE=%SCRIPT_DIR%supercpu.dos.2.04.bin"
    set "WAIT_AT_END=1"
)
if not defined OUTPUT_FILE set "OUTPUT_FILE=%SCRIPT_DIR%ultimate-scpu128.u2p"
if not defined TEMPLATE_FILE set "TEMPLATE_FILE=%SCRIPT_DIR%ultimate-scpu128-template.bin"

echo.
echo Ultimate SuperCPU 128 updater creator
echo =====================================
echo ROM      : %ROM_FILE%
echo Template : %TEMPLATE_FILE%
echo Output   : %OUTPUT_FILE%
echo.

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%make-updater.ps1" -RomPath "%ROM_FILE%" -TemplatePath "%TEMPLATE_FILE%" -OutputPath "%OUTPUT_FILE%"
set "RESULT=%ERRORLEVEL%"

if not "%RESULT%"=="0" (
    echo.
    echo FAILED. No usable updater was produced.
) else (
    echo.
    echo SUCCESS. Copy ultimate-scpu128.u2p to your USB stick.
)

if "%WAIT_AT_END%"=="1" (
    echo.
    pause
)
exit /b %RESULT%
