@echo off
setlocal
set "SCRIPT_DIR=%~dp0"
if "%BASEBOX_BUILD%"=="" set "BASEBOX_BUILD={{BASEBOX_BUILD}}"

set "ARCH=%PROCESSOR_ARCHITECTURE%"
if defined PROCESSOR_ARCHITEW6432 set "ARCH=%PROCESSOR_ARCHITEW6432%"

set "BASEBOX_BIN_DIR=binnt64"
if /I "%ARCH%"=="x86" set "BASEBOX_BIN_DIR=binnt"
if /I "%ARCH%"=="AMD64" set "BASEBOX_BIN_DIR=binnt64"
if /I "%ARCH%"=="IA64" set "BASEBOX_BIN_DIR=binnt64"
if /I "%ARCH%"=="ARM64" set "BASEBOX_BIN_DIR=binnt64"

for %%I in ("%SCRIPT_DIR%..") do set "ENSEMBLE_DIR=%%~fI"
for %%I in ("%ENSEMBLE_DIR%") do set "LAUNCH_DIR_NAME=%%~nxI"
set "BASEBOX_EXEC=%ENSEMBLE_DIR%\BASEBOX\%BASEBOX_BUILD%\%BASEBOX_BIN_DIR%\geosrun.exe"
set "BASE_CONFIG_FILE=%ENSEMBLE_DIR%\basebox.conf"
set "LAUNCH_TEMPLATE_CONFIG_FILE=%ENSEMBLE_DIR%\BASEBOX\basebox.launch.templ.conf"
set "LAUNCH_CONFIG_FILE=%ENSEMBLE_DIR%\BASEBOX\basebox.launch.conf"
set "LOG_FILE=%ENSEMBLE_DIR%\ensemble.log"
>> "%LOG_FILE%" echo [%DATE% %TIME%] start: %~nx0 %*
>> "%LOG_FILE%" echo basebox: "%BASEBOX_EXEC%"

if "%LAUNCH_DIR_NAME%"=="" (
    >> "%LOG_FILE%" echo error: could not resolve launcher directory name from "%ENSEMBLE_DIR%"
    echo Error: Could not resolve launcher directory name from "%ENSEMBLE_DIR%".
    exit /b 1
)

if not exist "%BASE_CONFIG_FILE%" (
    >> "%LOG_FILE%" echo error: missing static config "%BASE_CONFIG_FILE%"
    echo Error: Missing static config at "%BASE_CONFIG_FILE%".
    exit /b 1
)

if not exist "%LAUNCH_TEMPLATE_CONFIG_FILE%" (
    >> "%LOG_FILE%" echo error: missing launch template config "%LAUNCH_TEMPLATE_CONFIG_FILE%"
    echo Error: Missing launch template config at "%LAUNCH_TEMPLATE_CONFIG_FILE%".
    exit /b 1
)

findstr /C:"{{LAUNCH_DIR_NAME}}" "%LAUNCH_TEMPLATE_CONFIG_FILE%" >nul
if errorlevel 1 (
    >> "%LOG_FILE%" echo error: placeholder {{LAUNCH_DIR_NAME}} not found in launch template "%LAUNCH_TEMPLATE_CONFIG_FILE%"
    echo Error: Missing {{LAUNCH_DIR_NAME}} placeholder in launch template "%LAUNCH_TEMPLATE_CONFIG_FILE%".
    exit /b 1
)

set "TEMP_CONFIG_FILE=%LAUNCH_CONFIG_FILE%.tmp"
setlocal EnableDelayedExpansion
> "%TEMP_CONFIG_FILE%" (
    for /f "usebackq delims=" %%L in ("%LAUNCH_TEMPLATE_CONFIG_FILE%") do (
        set "LINE=%%L"
        set "LINE=!LINE:{{LAUNCH_DIR_NAME}}=%LAUNCH_DIR_NAME%!"
        echo(!LINE!
    )
)
endlocal

if not exist "%TEMP_CONFIG_FILE%" (
    >> "%LOG_FILE%" echo error: failed to generate launch config "%LAUNCH_CONFIG_FILE%" from template "%LAUNCH_TEMPLATE_CONFIG_FILE%"
    echo Error: Could not generate launch config at "%LAUNCH_CONFIG_FILE%".
    exit /b 1
)

findstr /C:"{{LAUNCH_DIR_NAME}}" "%TEMP_CONFIG_FILE%" >nul
if not errorlevel 1 (
    del /q "%TEMP_CONFIG_FILE%" >nul 2>&1
    >> "%LOG_FILE%" echo error: unresolved placeholder remained in generated config "%TEMP_CONFIG_FILE%"
    echo Error: Generated launch config still contains {{LAUNCH_DIR_NAME}} in "%LAUNCH_CONFIG_FILE%".
    exit /b 1
)

move /Y "%TEMP_CONFIG_FILE%" "%LAUNCH_CONFIG_FILE%" >nul
if errorlevel 1 (
    del /q "%TEMP_CONFIG_FILE%" >nul 2>&1
    >> "%LOG_FILE%" echo error: failed to write launch config "%LAUNCH_CONFIG_FILE%"
    echo Error: Could not write launch config at "%LAUNCH_CONFIG_FILE%".
    exit /b 1
)

>> "%LOG_FILE%" echo config: generated "%LAUNCH_CONFIG_FILE%" from template "%LAUNCH_TEMPLATE_CONFIG_FILE%" (launch dir: "%LAUNCH_DIR_NAME%")

if not exist "%BASEBOX_EXEC%" (
    >> "%LOG_FILE%" echo error: missing executable "%BASEBOX_EXEC%"
    echo Error: Expected Basebox executable not found at "%BASEBOX_EXEC%".
    exit /b 1
)

call :geos_setup
if errorlevel 1 exit /b 1

>> "%LOG_FILE%" echo launch: request submitted
set GEOS_SYSTEM_ROOT=%ENSEMBLE_DIR%
set GEOS_VIDEO=soft
set "GEOS_ARGS=ui.dll SYSTEM\SYSAPPL\MANAGER.GEO SYSTEM\SYSAPPL\FIRSTRUN.GEO"
rem desktop.cmd: no program, GEOS takes its default launcher and last state
if "%ENSEMBLE_DESKTOP%"=="1" set "GEOS_ARGS=ui.dll"
start "" /D "%ENSEMBLE_DIR%" "%BASEBOX_EXEC%" %GEOS_ARGS%

if errorlevel 1 (
    >> "%LOG_FILE%" echo error: failed to start basebox
    echo Error: Could not start Basebox.
    exit /b 1
)

>> "%LOG_FILE%" echo launcher: exiting after detached launch
exit /b 0

rem ---------------------------------------------------------------------------
rem The GEOS setup.  NCORE has no DOS that could run SETUP.BAT, so this does
rem what GSETUP (GSETUP.BAT and GSETUP.EXE of the version) does by default:
rem  - no GEOS.INI/GEOSEC.INI: "install" (the user's folders and files,
rem    GINST.BAT), then "activate"
rem  - update.txt, or no GFS.INI: "activate" only (GACT.BAT, GFS.INI)
rem  - else nothing
rem ---------------------------------------------------------------------------
:geos_setup
rem "call freegeos\bld1743\gsetup" in SETUP.BAT: the version to use
set "SETUP_VERSION="
set "SETUP_BAT=%ENSEMBLE_DIR%\SETUP.BAT"
if exist "%SETUP_BAT%" for /f "usebackq tokens=1-4 delims=\ " %%A in ("%SETUP_BAT%") do (
    if /I "%%A %%B %%D"=="call freegeos gsetup" set "SETUP_VERSION=%%C"
)
if not defined SETUP_VERSION (
    >> "%LOG_FILE%" echo setup: skipped, no version in "%SETUP_BAT%"
    exit /b 0
)

set "SETUP_MODE="
if not exist "%ENSEMBLE_DIR%\GEOS.INI" if not exist "%ENSEMBLE_DIR%\GEOSEC.INI" set "SETUP_MODE=install"
if not defined SETUP_MODE if exist "%ENSEMBLE_DIR%\update.txt" set "SETUP_MODE=update"
if not defined SETUP_MODE if not exist "%ENSEMBLE_DIR%\GFS.INI" set "SETUP_MODE=activate"
if not defined SETUP_MODE (
    >> "%LOG_FILE%" echo setup: nothing to do
    exit /b 0
)

set "SETUP_DIST_DIR=%ENSEMBLE_DIR%\FREEGEOS\%SETUP_VERSION%"
rem the name as it is on the disk
for %%I in ("%SETUP_DIST_DIR%") do set "SETUP_VERSION=%%~nxI"
>> "%LOG_FILE%" echo setup: %SETUP_MODE%, version %SETUP_VERSION%

set "SETUP_NEED=%SETUP_DIST_DIR%\GACT.BAT"
if not exist "%SETUP_NEED%" goto setup_missing
set "SETUP_NEED=%SETUP_DIST_DIR%\SETUP\ACTIVATE"
if not exist "%SETUP_NEED%\" goto setup_missing
if /I not "%SETUP_MODE%"=="install" goto setup_activate

rem GINST.BAT: the user's folders and files.  GEOS.INI comes last, as the sign
rem that all is there.
set "SETUP_FROM=%SETUP_DIST_DIR%\SETUP\INSTALL"
set "SETUP_NEED=%SETUP_FROM%\GEOS.INI"
if not exist "%SETUP_NEED%" if not exist "%SETUP_FROM%\GEOSEC.INI" goto setup_missing
echo Installing GEOS %SETUP_VERSION% ...
set "SETUP_NEED=%ENSEMBLE_DIR%"
robocopy "%SETUP_FROM%" "%ENSEMBLE_DIR%" /E /XF GEOS.INI GEOSEC.INI /A-:R /R:2 /W:1 /NP /NFL /NDL /NJH /NJS >> "%LOG_FILE%" 2>&1
if errorlevel 8 goto setup_nowrite
if exist "%SETUP_FROM%\GEOS.INI" copy /Y "%SETUP_FROM%\GEOS.INI" "%ENSEMBLE_DIR%\GEOS.INI" >nul || goto setup_nowrite
if exist "%SETUP_FROM%\GEOSEC.INI" copy /Y "%SETUP_FROM%\GEOSEC.INI" "%ENSEMBLE_DIR%\GEOSEC.INI" >nul || goto setup_nowrite

rem GACT.BAT: the files of the version in the main folder, then GFS.INI.
:setup_activate
echo Activating GEOS %SETUP_VERSION% ...
set "SETUP_NEED=%ENSEMBLE_DIR%"
robocopy "%SETUP_DIST_DIR%\SETUP\ACTIVATE" "%ENSEMBLE_DIR%" /IS /IT /A-:R /R:2 /W:1 /NP /NFL /NDL /NJH /NJS >> "%LOG_FILE%" 2>&1
if errorlevel 8 goto setup_nowrite

rem GSETUP.EXE /WRITEGFS: GFS.INI names the image and the INI file of the
rem version: NET.INI, or NETEC.INI in an error checking version.
set "SETUP_NET_INI="
for /f "usebackq tokens=2,3" %%A in ("%SETUP_DIST_DIR%\GACT.BAT") do if /I "%%A"=="/WRITEGFS" set "SETUP_NET_INI=%%B"
set "SETUP_NEED=/WRITEGFS in %SETUP_DIST_DIR%\GACT.BAT"
if not defined SETUP_NET_INI goto setup_missing
set "SETUP_NEED=%SETUP_DIST_DIR%\BOOT\GFS.IMG"
if not exist "%SETUP_NEED%" goto setup_missing
set "SETUP_NEED=%SETUP_DIST_DIR%\BOOT\%SETUP_NET_INI%"
if not exist "%SETUP_NEED%" goto setup_missing
rem read-only as a hint to the user, as GSETUP has it
attrib +R "%SETUP_NEED%" >nul 2>&1

set "SETUP_BOOT=FREEGEOS\%SETUP_VERSION%\BOOT"
set "SETUP_NEED=%ENSEMBLE_DIR%\GFS.INI"
> "%ENSEMBLE_DIR%\setup.tmp" (
    echo ; Do not change this file by hand.
    echo ; An update will overwrite changes.
    echo(
    echo [system]
    echo fs = MEGAFILE.GEO
    echo(
    echo [paths]
    echo top = %SETUP_BOOT% GFS:\FG
    echo ini = %SETUP_BOOT%\%SETUP_NET_INI%
    echo(
    echo [gfs]
    echo file = %SETUP_BOOT%\GFS.IMG
    echo drive = GFS
    echo bootstrapPath = %SETUP_BOOT%
    echo cacheFile = none
)
if not exist "%ENSEMBLE_DIR%\setup.tmp" goto setup_nowrite
if exist "%SETUP_NEED%" attrib -R "%SETUP_NEED%" >nul 2>&1
move /Y "%ENSEMBLE_DIR%\setup.tmp" "%SETUP_NEED%" >nul
if errorlevel 1 goto setup_nowrite
attrib +R "%SETUP_NEED%" >nul 2>&1

set "SETUP_NEED=%ENSEMBLE_DIR%\update.txt"
if exist "%SETUP_NEED%" del /F /Q "%SETUP_NEED%" >nul 2>&1
if exist "%SETUP_NEED%" goto setup_nowrite
>> "%LOG_FILE%" echo setup: complete
echo GEOS setup complete.
exit /b 0

:setup_missing
>> "%LOG_FILE%" echo setup: error: missing "%SETUP_NEED%"
echo Error: GEOS setup: missing "%SETUP_NEED%".
exit /b 1

:setup_nowrite
>> "%LOG_FILE%" echo setup: error: cannot write "%SETUP_NEED%"
echo Error: GEOS setup: cannot write "%SETUP_NEED%".
exit /b 1
