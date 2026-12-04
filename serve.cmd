@echo off
rem serve start ^| status ^| stop  (options as in serve.ps1). Needs PowerShell 7: winget install Microsoft.PowerShell
where pwsh >nul 2>nul || (echo serve.cmd needs PowerShell 7: winget install Microsoft.PowerShell& exit /b 1)
pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0serve.ps1" %*
