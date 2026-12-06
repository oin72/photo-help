@echo off
rem Fetches a short read-only script from the same site and runs it. Changes nothing, sends nothing.
set "PS1=%TEMP%\photo-facts.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -Command "Invoke-WebRequest -UseBasicParsing 'https://oin72.github.io/photo-help/tools/photo-facts.ps1' -OutFile '%PS1%'; & '%PS1%'"
