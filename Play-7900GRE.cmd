@echo off
rem Darner runner for the AMD Radeon RX 7900 GRE. Double click: checks this PC, then plays.
rem   Play-7900GRE.cmd                      check, then play (asks once for game_scarlett_master.exe)
rem   Play-7900GRE.cmd -Check               only the checks and the command
rem   Play-7900GRE.cmd -Preset quality      quality (default), balanced, performance, safe
rem   Play-7900GRE.cmd -Rung fast           try the fast device-loss guard again
rem   Play-7900GRE.cmd -Summary             what the newest run's log says
rem   Play-7900GRE.cmd -Compare             fps by preset, guard and cores over all runs
rem ASCII only.
setlocal
set "PS1=%~dp0gre-runner.ps1"
if not exist "%PS1%" (
  echo Not found: %PS1%
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" %*
echo.
pause
