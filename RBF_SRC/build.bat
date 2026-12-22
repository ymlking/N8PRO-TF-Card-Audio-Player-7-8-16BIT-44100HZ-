@echo off
setlocal

REM ------------------------------------------------------------------
REM  EverDrive N8 Pro - MMC5 (mapper 005) with ExGrafix fix
REM  Device : Cyclone IV E  EP4CE6F17C8
REM  Tool   : Quartus Prime Lite 21.1  (Cyclone IV was dropped in 22.1+)
REM
REM  Layout (same as the n8provrc7 project):
REM      fpga/src/     this mapper's sources
REM      fpga/base_sv/ krikzz common layer, unmodified
REM      release/      top.rbf + NOTICE.md, ready to copy to the SD card
REM
REM  ASCII only on purpose: CMD reads batch files with the OEM code page
REM  (GBK on Chinese Windows), so non-ascii text gets mangled and can even
REM  be executed as a command. Keep every comment here in English.
REM ------------------------------------------------------------------

set PROJ=top
cd /d "%~dp0fpga"

REM ---------- locate the quartus toolchain ----------
set QBIN=
if defined QUARTUS_BIN if exist "%QUARTUS_BIN%\quartus_map.exe" set QBIN=%QUARTUS_BIN%
if not defined QBIN if defined QUARTUS_ROOTDIR if exist "%QUARTUS_ROOTDIR%\bin64\quartus_map.exe" set QBIN=%QUARTUS_ROOTDIR%\bin64

if not defined QBIN (
  for %%V in (21.1 20.1 19.1 18.1 17.1) do (
    if not defined QBIN if exist "C:\intelFPGA_lite\%%V\quartus\bin64\quartus_map.exe" set QBIN=C:\intelFPGA_lite\%%V\quartus\bin64
  )
)
if not defined QBIN (
  for %%V in (21.1 20.1 19.1 18.1 17.1) do (
    if not defined QBIN if exist "C:\intelFPGA\%%V\quartus\bin64\quartus_map.exe" set QBIN=C:\intelFPGA\%%V\quartus\bin64
  )
)
if not defined QBIN (
  echo [ERROR] quartus_map.exe not found.
  echo         Point QUARTUS_BIN at the quartus bin64 directory, for example:
  echo           set QUARTUS_BIN=C:\intelFPGA_lite\21.1\quartus\bin64
  echo         and run build.bat again from that shell.
  pause
  exit /b 1
)

echo Using Quartus : %QBIN%
echo Project      : %PROJ%   Device: EP4CE6F17C8
echo Folder       : %CD%
echo.

REM ---------- always start from a clean database ----------
REM quartus reuses db/ aggressively; a stale db can produce yesterday's
REM bitstream and look like "my change did nothing"
if exist db rmdir /s /q db
if exist incremental_db rmdir /s /q incremental_db

REM ---------- 1/4 analysis and synthesis ----------
echo [1/4] Analysis and synthesis ...
"%QBIN%\quartus_map.exe" %PROJ% > build_map.log 2>&1
call :chk map
if errorlevel 1 goto :fail

REM ---------- 2/4 fitter ----------
echo [2/4] Fitter ...
"%QBIN%\quartus_fit.exe" %PROJ% > build_fit.log 2>&1
call :chk fit
if errorlevel 1 goto :fail

REM ---------- 3/4 assembler ----------
REM NOTE: unlike map/fit, quartus_asm writes NO top.asm.summary in 21.1.
REM       The only proof it ran is a fresh top.rbf, so delete the stale one
REM       first - otherwise a leftover .rbf looks exactly like success.
echo [3/4] Assembler ...
if exist output_files\%PROJ%.rbf del /q output_files\%PROJ%.rbf
"%QBIN%\quartus_asm.exe" %PROJ% > build_asm.log 2>&1
if not exist output_files\%PROJ%.rbf (
  echo   [ERROR] no %PROJ%.rbf produced by the assembler
  findstr /i "error" build_asm.log
  goto :fail
)

REM ---------- 4/4 timing analysis ----------
REM NOTE: quartus_sta rejects --read_settings_files (Error 23024); pass the
REM       project name only.
echo [4/4] Timing analysis ...
"%QBIN%\quartus_sta.exe" %PROJ% -c top > build_sta.log 2>&1
if exist output_files\%PROJ%.sta.summary call :timing
echo.

REM ---------- report ----------
echo ================= FIT SUMMARY ================
if exist output_files\%PROJ%.fit.summary type output_files\%PROJ%.fit.summary
echo.

for %%F in (output_files\%PROJ%.rbf) do echo Built: output_files\%PROJ%.rbf  (%%~zF bytes)

REM ---------- md5 check against the verified bitstream ----------
REM Written as "certutil | findstr > file" plus "set /p", NOT as
REM   for /f ... in ('certutil ... ^| findstr ...')
REM The for /f form needs double-escaped pipes and intermittently dies with the
REM   cryptic CMD error "At this point there should be no ."
REM on this machine. The redirect form has no such parsing hazard.
set EXPECT=0a18efdd01d3e2b3d7e8b4b8396c098d
set HASH=
certutil -hashfile "output_files\%PROJ%.rbf" MD5 2>nul | findstr /r "^[0-9a-f][0-9a-f]*$" > md5.tmp
if exist md5.tmp set /p HASH=<md5.tmp
if exist md5.tmp del /q md5.tmp
REM NOTE: no unbalanced parentheses inside these echo lines. Inside an if (...)
REM       block CMD counts parens, and a stray "(" in the text makes it think
REM       the block ended - the error it prints is the unhelpful
REM       "At this point there should be no ."
if defined HASH (
  echo md5      : %HASH%
  if /i "%HASH%"=="%EXPECT%" (
    echo            MATCH - bitwise identical to the hw-verified build
  ) else (
    echo            MISMATCH
    echo   expected : %EXPECT%
    echo   NOTE: if you changed no source this is suspicious, check that db/
    echo         really got cleaned. If you did change sources, re-verify on
    echo         real hardware before trusting the result.
  )
) else (
  echo md5      : certutil unavailable - md5 not checked
)
echo.

REM ---------- publish to release/ ----------
if not exist "%~dp0release" mkdir "%~dp0release"
copy /y output_files\%PROJ%.rbf "%~dp0release\top.rbf" >nul
copy /y "%~dp0NOTICE.md" "%~dp0release\NOTICE.md" >nul
echo Copied to release\top.rbf  (plus NOTICE.md)
echo Deploy: put top.rbf next to the ROM, in a folder that holds that ROM only.
echo         Firmware 2.15+ picks it up automatically.
echo.
pause
exit /b 0

REM ==================================================================
REM :chk - why success is judged this way
REM
REM Never trust quartus' exit code: depending on the shell it reports a bogus
REM 127 even on a perfectly good run (and sometimes 0 on a failed one). The
REM only reliable marker is "<Stage> Status : Successful" inside
REM output_files/<proj>.<stage>.summary.
REM
REM Also never pipe quartus stdout into something that can close early
REM ("| tail" in bash, "| head", ...): it gets SIGPIPE'd mid-run and the log
REM ends abruptly with no error at all, which looks exactly like a source bug.
REM Redirect to a log file and read it afterwards.
REM ==================================================================
:chk
if not exist "output_files\%PROJ%.%1.summary" (
  echo   [ERROR] missing output_files\%PROJ%.%1.summary
  if exist build_%1.log findstr /i "error" build_%1.log
  exit /b 1
)
findstr /i /c:"Successful" "output_files\%PROJ%.%1.summary" >nul
if errorlevel 1 (
  echo   [ERROR] %1 did not report Successful
  type "output_files\%PROJ%.%1.summary"
  if exist build_%1.log findstr /i "error" build_%1.log
  exit /b 1
)
exit /b 0

REM ==================================================================
REM :timing - print the slow-corner Setup/Hold rows of top.sta.summary
REM
REM The summary is a repeating 4-line block:
REM     <blank>
REM     Type  : Slow 1200mV 85C Model Setup 'm2'
REM     Slack : 1.806
REM     TNS   : 0.000
REM Remember each "Type  :" line and echo it with the "Slack :" that follows,
REM keeping only the 85C Setup/Hold rows. Variables set inside the for loop
REM need delayed expansion.
REM ==================================================================
:timing
setlocal EnableDelayedExpansion
echo ================ TIMING (slow 85C corner) ================
set TY=
for /f "usebackq delims=" %%L in ("output_files\%PROJ%.sta.summary") do (
  set "LINE=%%L"
  if "!LINE:~0,8!"=="Type  : " set "TY=!LINE:~8!"
  if "!LINE:~0,8!"=="Slack : " if defined TY (
    set "C1=!TY!"
    if not "!C1:85C=!"=="!C1!" (
      set "C2=!TY!"
      if not "!C2:Setup=!"=="!C2!" echo   !TY!  slack=!LINE:~8!
      if not "!C2:Hold=!"=="!C2!"  echo   !TY!  slack=!LINE:~8!
    )
    set TY=
  )
)
endlocal
exit /b 0

:fail
echo.
echo [FAILED] see build_*.log and output_files\*.rpt for details
pause
exit /b 1
