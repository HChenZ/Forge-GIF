@echo off
setlocal
set "PS1=%~dp0forgegif.ps1"

if not exist "%PS1%" (
    echo [ERROR] forgegif.ps1 not found.
    pause
    exit /b 1
)

rem 双击：弹窗选文件
if "%~1"=="" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%"
    goto end
)

rem 拖拽：支持一次拖多个视频，逐个转换
:next
if "%~1"=="" goto end
echo.
echo === %~nx1 ===
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -InputFile "%~1"
shift
goto next

:end
echo.
pause