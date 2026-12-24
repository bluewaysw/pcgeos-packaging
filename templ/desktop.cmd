@echo off
rem Ensemble in one window that holds the whole GEOS desktop (single mode).
rem ensemble.cmd gives each GEOS window a window of its own.
setlocal
set "GEOS_HOST=single"
call "%~dp0ensemble.cmd" %*
exit /b %ERRORLEVEL%
