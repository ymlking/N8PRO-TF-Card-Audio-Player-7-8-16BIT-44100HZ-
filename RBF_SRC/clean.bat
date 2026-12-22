@echo off
setlocal
REM Remove all quartus build databases from this project.
REM ASCII only on purpose (see build.bat).

cd /d "%~dp0fpga"

if exist db rmdir /s /q db
if exist incremental_db rmdir /s /q incremental_db
if exist output_files rmdir /s /q output_files
if exist build_map.log del /q build_map.log
if exist build_fit.log del /q build_fit.log
if exist build_asm.log del /q build_asm.log

echo Cleaned: db, incremental_db, output_files, build_*.log
pause
exit /b 0
