@echo off
rem One file to download. Fetches the read-only check script from the same site and runs it. Changes nothing.
set "PS1=%TEMP%\check-software.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "Invoke-WebRequest -UseBasicParsing 'https://oin72.github.io/photo-help/tools/check-software.ps1' -OutFile '%PS1%'; & '%PS1%'"
