# Ghost C2 - Full Cleanup / Limpeza Completa
# Removes all stealer traces and quarantine rules
# Remove todos os rastros do stealer e regras de quarentena
# Run with / Execute com: powershell -EP Bypass -File cleanup.ps1

Write-Host ""
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  Ghost C2 - Full Cleanup" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host ""

$errors = 0
$cleaned = 0

# 1. Kill stealer processes / Matar processos do stealer
Write-Host "[1/7] Killing stealer processes..." -ForegroundColor Yellow

$procs = Get-Process -Name "python","python3","pythonw","wscript" -ErrorAction SilentlyContinue
foreach ($p in $procs) {
    try {
        $cmdline = (Get-CimInstance Win32_Process -Filter "ProcessId=$($p.Id)" -ErrorAction SilentlyContinue).CommandLine
        if ($cmdline -match "s\.py|svchost\.py|msedgeupdate\.py|msedgeupdate\.vbs|SystemService|MicrosoftEdgeUpdate|ghost") {
            Stop-Process -Id $p.Id -Force -ErrorAction Stop
            Write-Host "       PID $($p.Id) killed" -ForegroundColor Green
            $cleaned++
        }
    } catch {
        Write-Host "       Error killing PID $($p.Id): $_" -ForegroundColor Red
        $errors++
    }
}

# Fallback: taskkill for remaining stealer processes
# Fallback: taskkill para processos remanescentes
try {
    $wmiProcs = Get-CimInstance Win32_Process -Filter "Name='python.exe' OR Name='pythonw.exe' OR Name='wscript.exe'" -ErrorAction SilentlyContinue
    foreach ($wp in $wmiProcs) {
        if ($wp.CommandLine -match "s\.py|svchost\.py|msedgeupdate\.py|msedgeupdate\.vbs|SystemService|MicrosoftEdgeUpdate|phantom") {
            taskkill /PID $wp.ProcessId /F 2>$null
            Write-Host "       PID $($wp.ProcessId) killed (taskkill)" -ForegroundColor Green
            $cleaned++
        }
    }
} catch {}

Write-Host "       OK" -ForegroundColor Green

# 2. Remove installed files / Remover arquivos instalados
Write-Host "[2/7] Removing stealer files..." -ForegroundColor Yellow

# Install directories (v5 and v6) / Diretorios de instalacao (v5 e v6)
$installDirs = @(
    (Join-Path $env:APPDATA "Microsoft\Windows\SystemService"),
    (Join-Path $env:APPDATA "Microsoft\Edge\Update")
)

foreach ($installDir in $installDirs) {
    if (Test-Path $installDir) {
        try {
            # Remove Hidden+System attributes first / Remove atributos ocultos primeiro
            Get-ChildItem $installDir -Force -Recurse | ForEach-Object {
                $_.Attributes = 'Normal'
            }
            Remove-Item $installDir -Recurse -Force -ErrorAction Stop
            Write-Host "       Removed: $installDir" -ForegroundColor Green
            $cleaned++
        } catch {
            Write-Host "       Error removing $installDir : $_" -ForegroundColor Red
            $errors++
        }
    } else {
        Write-Host "       $installDir not found (OK)" -ForegroundColor DarkGray
    }
}

# Old location: TEMP / Local antigo: TEMP
$tempFiles = @("s.py", "svc_host.bat", "svchost.py", "msedgeupdate.py", "msedgeupdate.vbs")
foreach ($f in $tempFiles) {
    $path = Join-Path $env:TEMP $f
    if (Test-Path $path) {
        try {
            Remove-Item $path -Force -ErrorAction Stop
            Write-Host "       Removed: $path" -ForegroundColor Green
            $cleaned++
        } catch {
            Write-Host "       Error removing $path : $_" -ForegroundColor Red
            $errors++
        }
    }
}

# Clean Chrome temp DB copies / Limpar copias temporarias de DB do Chrome
Get-ChildItem $env:TEMP -Filter "ck_*.db" -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
Get-ChildItem $env:TEMP -Filter "lg_*.db" -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
Get-ChildItem $env:TEMP -Filter "hs_*.db" -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue

Write-Host "       OK" -ForegroundColor Green

# 3. Remove registry keys / Remover chaves do registro
Write-Host "[3/7] Removing registry Run keys..." -ForegroundColor Yellow

$regPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
$regNames = @("WindowsSystemService", "WindowsUpdate", "WindowsDefenderUpdate", "MicrosoftEdgeUpdate")

foreach ($name in $regNames) {
    try {
        $val = Get-ItemProperty -Path $regPath -Name $name -ErrorAction SilentlyContinue
        if ($val) {
            Remove-ItemProperty -Path $regPath -Name $name -Force -ErrorAction Stop
            Write-Host "       Removed: $name" -ForegroundColor Green
            $cleaned++
        }
    } catch {
        reg delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v $name /f 2>$null
    }
}

Write-Host "       OK" -ForegroundColor Green

# 4. Remove scheduled tasks / Remover tarefas agendadas
Write-Host "[4/7] Removing scheduled tasks..." -ForegroundColor Yellow

$taskNames = @("WindowsSystemService", "WindowsDefenderUpdate", "MicrosoftEdgeUpdateTaskUA", "WazuhSecurityAlert")

foreach ($task in $taskNames) {
    try {
        $exists = schtasks /query /tn $task 2>$null
        if ($LASTEXITCODE -eq 0) {
            schtasks /delete /tn $task /f 2>$null
            Write-Host "       Removed: $task" -ForegroundColor Green
            $cleaned++
        }
    } catch {}
}

Write-Host "       OK" -ForegroundColor Green

# 5. Remove Defender exclusions / Remover exclusoes do Defender
Write-Host "[5/7] Removing Defender exclusions..." -ForegroundColor Yellow

try {
    $exclusions = (Get-MpPreference -ErrorAction SilentlyContinue).ExclusionPath
    if ($exclusions) {
        foreach ($exc in $exclusions) {
            if ($exc -match "SystemService|Edge\\Update|ghost") {
                Remove-MpPreference -ExclusionPath $exc -ErrorAction SilentlyContinue
                Write-Host "       Exclusion removed: $exc" -ForegroundColor Green
                $cleaned++
            }
        }
    }
} catch {
    Write-Host "       Cannot check exclusions (needs admin)" -ForegroundColor DarkGray
}

try {
    $procExclusions = (Get-MpPreference -ErrorAction SilentlyContinue).ExclusionProcess
    if ($procExclusions) {
        foreach ($exc in $procExclusions) {
            if ($exc -match "python") {
                Remove-MpPreference -ExclusionProcess $exc -ErrorAction SilentlyContinue
                Write-Host "       Process exclusion removed: $exc" -ForegroundColor Green
                $cleaned++
            }
        }
    }
} catch {}

Write-Host "       OK" -ForegroundColor Green

# 6. Restore firewall (undo Wazuh quarantine) / Restaurar firewall (desfazer quarentena Wazuh)
Write-Host "[6/7] Restoring firewall (removing quarantine rules)..." -ForegroundColor Yellow

try {
    # Restore default policy / Restaurar politica padrao
    netsh advfirewall set allprofiles firewallpolicy blockinbound,allowoutbound 2>&1 | Out-Null
    Write-Host "       Policy restored: blockinbound,allowoutbound" -ForegroundColor Green

    # Remove quarantine rules / Remover regras de quarentena
    $rules = @("WAZUH_QUARANTINE_MGR_OUT", "WAZUH_QUARANTINE_MGR_IN", "WAZUH_QUARANTINE_DNS", "WAZUH_QUARANTINE_RDP")
    foreach ($rule in $rules) {
        netsh advfirewall firewall delete rule name=$rule 2>$null
    }
    Write-Host "       Quarantine rules removed" -ForegroundColor Green
    $cleaned++
} catch {
    Write-Host "       Error restoring firewall: $_" -ForegroundColor Red
    $errors++
}

Write-Host "       OK" -ForegroundColor Green

# 7. Clean traces / Limpar rastros
Write-Host "[7/7] Cleaning traces..." -ForegroundColor Yellow

# Clean PowerShell history / Limpar historico do PowerShell
$psHistoryPath = Join-Path $env:APPDATA "Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt"
if (Test-Path $psHistoryPath) {
    try {
        $lines = Get-Content $psHistoryPath -ErrorAction SilentlyContinue
        $filtered = $lines | Where-Object { $_ -notmatch "s\.py|svchost|msedgeupdate|ghost|SystemService|MicrosoftEdgeUpdate|stealer|RECEIVER" }
        $filtered | Set-Content $psHistoryPath -ErrorAction SilentlyContinue
        Write-Host "       PS history cleaned" -ForegroundColor Green
        $cleaned++
    } catch {}
}

# Clean prefetch (needs admin) / Limpar prefetch (precisa admin)
try {
    $prefetchDir = "$env:SystemRoot\Prefetch"
    Get-ChildItem $prefetchDir -Filter "*PYTHON*" -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    Get-ChildItem $prefetchDir -Filter "*SVCHOST.PY*" -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    Get-ChildItem $prefetchDir -Filter "*MSEDGEUPDATE*" -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
} catch {}

# Clean recent files / Limpar arquivos recentes
try {
    $recentDir = Join-Path $env:APPDATA "Microsoft\Windows\Recent"
    Get-ChildItem $recentDir -Filter "*s.py*" -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    Get-ChildItem $recentDir -Filter "*svchost*" -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    Get-ChildItem $recentDir -Filter "*msedgeupdate*" -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
} catch {}

# Clean quarantine log / Limpar log de quarentena
$quarantineLog = "C:\Windows\Temp\wazuh_quarantine.log"
if (Test-Path $quarantineLog) {
    Remove-Item $quarantineLog -Force -ErrorAction SilentlyContinue
    Write-Host "       Quarantine log removed" -ForegroundColor Green
}

# Clean VBS temp file / Limpar VBS temporario
$vbsTemp = "C:\Windows\Temp\wazuh_alert.vbs"
if (Test-Path $vbsTemp) {
    Remove-Item $vbsTemp -Force -ErrorAction SilentlyContinue
    Write-Host "       VBS temp removed" -ForegroundColor Green
}

Write-Host "       OK" -ForegroundColor Green

# ----------------------------------------------------------------
#  Result / Resultado
# ----------------------------------------------------------------
Write-Host ""
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  Cleanup complete!" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  Items cleaned:  $cleaned" -ForegroundColor Green
if ($errors -gt 0) {
    Write-Host "  Errors:          $errors" -ForegroundColor Red
    Write-Host ""
    Write-Host "  Some items need admin privileges." -ForegroundColor Yellow
    Write-Host "  Run again as Administrator if needed." -ForegroundColor Yellow
}
Write-Host ""
Write-Host "  Stealer directory:" -ForegroundColor Cyan
Write-Host "    $(Join-Path $env:APPDATA 'Microsoft\Edge\Update')" -ForegroundColor White
Write-Host ""
Write-Host "  Recommendation: restart the computer." -ForegroundColor Yellow
Write-Host ""

Read-Host "Press Enter to exit / Pressione Enter para sair"
