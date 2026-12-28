@echo off
REM Wrapper do Active Response / Active Response wrapper
REM Chama o script PowerShell de quarentena / Calls the quarantine PowerShell script
PowerShell -ExecutionPolicy Bypass -File "C:\Program Files (x86)\ossec-agent\active-response\bin\stealer-quarantine.ps1"
