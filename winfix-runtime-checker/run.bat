@echo off
chcp 65001 >nul
title WinFix 运行库体检工具 v1.1
cd /d "%~dp0"

echo.
echo   ============================================
echo      WinFix 运行库体检工具 v1.1
echo      正在请求管理员权限...
echo   ============================================
echo.

net session >nul 2>&1
if %errorLevel% == 0 (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0WinFix.ps1"
) else (
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath 'powershell' -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','\"%~dp0WinFix.ps1\"' -Verb RunAs"
)

echo.
echo   体检完成，报告在桌面。
echo   按任意键关闭窗口...
pause >nul
