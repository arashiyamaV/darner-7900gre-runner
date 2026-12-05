@echo off
rem Points XSEmu Launcher at this repository's runner catalog (XSEmu's list plus Darner RX 7900 GRE).
rem   Use-XSEmu-Catalog.cmd          switch to it
rem   Use-XSEmu-Catalog.cmd -Undo    back to XSEmu's own catalog
rem ASCII only.
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0use-catalog.ps1" %*
echo.
pause
