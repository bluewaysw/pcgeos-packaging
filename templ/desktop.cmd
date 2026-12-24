@echo off
rem Ensemble in one window that holds the whole GEOS desktop (single mode).
rem GEOS starts its default launcher and restores the last state; ensemble.cmd
rem starts GeoManager and gives each GEOS window a window of its own.
setlocal
set "GEOS_HOST=single"
set "ENSEMBLE_DESKTOP=1"
call "%~dp0ensemble.cmd" %*
exit /b %ERRORLEVEL%
