# stealer-quarantine.ps1
# Wazuh Active Response: host isolation / isolamento de host
#
# Popup: WTSSendMessage (wtsapi32.dll) — native Windows API
#        Works from Session 0 (SYSTEM) to the user's desktop
#        Funciona de Session 0 (SYSTEM) para o desktop do usuario
#
# Fallback: VBS + Scheduled Task (InteractiveToken)

# ===== Configuration / Configuracao =====
$WAZUH_MANAGER = "WAZUH_IP" # Replace with the IP of your Wazuh Manager / Substitua pelo IP do seu Wazuh Manager
$LOCAL_NET      = "192.168.0.0/24" # Adjust for your local subnet / Ajuste para a sua sub-rede local
$LOG_FILE       = "C:\Windows\Temp\wazuh_quarantine.log"

# ===== Log function / Funcao de log =====
function Write-Log {
    param([string]$Message)
    $ts = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    try {
        "$ts | $Message" | Out-File -Append -FilePath $LOG_FILE -Encoding UTF8
    } catch { }
}

# ===== Popup function / Funcao de popup =====
function Show-AlertPopup {

    # --- Method 1: WTSSendMessage (native API, Session 0 -> user) ---
    # --- Metodo 1: WTSSendMessage (API nativa, Session 0 -> usuario) ---
    try {
        $wts_sig = '[DllImport("wtsapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] public static extern bool WTSSendMessage(IntPtr hServer, int SessionId, string pTitle, int TitleLength, string pMessage, int MessageLength, int Style, int Timeout, out int pResponse, bool bWait); [DllImport("kernel32.dll")] public static extern int WTSGetActiveConsoleSessionId();'
        Add-Type -MemberDefinition $wts_sig -Name 'WTS' -Namespace 'Win32' -ErrorAction Stop
        Write-Log "POPUP: WTSSendMessage loaded via P/Invoke"

        $sid = [Win32.WTS]::WTSGetActiveConsoleSessionId()
        Write-Log "POPUP: Console session ID = $sid"

        if ($sid -ge 0) {
            $nl = [char]13 + [char]10
            $popTitle = "ISOLAMENTO DE SEGURANCA"
            $popMsg   = "ALERTA DE SEGURANCA" + $nl + $nl
            $popMsg  += "Atividade suspeita detectada nesta maquina." + $nl
            $popMsg  += "Sua conexao de rede foi ISOLADA." + $nl + $nl
            $popMsg  += "ENTRE EM CONTATO COM O TIME DE T.I. IMEDIATAMENTE." + $nl
            $popMsg  += "Nao desligue o computador."

            $response = 0
            # Style 0x40010 = MB_ICONERROR | MB_TOPMOST
            $result = [Win32.WTS]::WTSSendMessage(
                [IntPtr]::Zero, $sid,
                $popTitle, $popTitle.Length * 2,
                $popMsg, $popMsg.Length * 2,
                0x40010, 0,
                [ref]$response, $false
            )

            if ($result) {
                Write-Log "POPUP: WTSSendMessage OK (session $sid)"
                return $true
            } else {
                $err = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()
                Write-Log "POPUP: WTSSendMessage FAILED (Win32 error $err)"
            }
        } else {
            Write-Log "POPUP: No active console session (sid=$sid)"
        }
    } catch {
        Write-Log "POPUP: WTSSendMessage EXCEPTION - $_"
    }

    # --- Method 2 (fallback): VBS + Scheduled Task ---
    # --- Metodo 2 (fallback): VBS + Tarefa Agendada ---
    Write-Log "POPUP: Trying fallback VBS + Scheduled Task"
    try {
        $user = (Get-CimInstance Win32_ComputerSystem).UserName
        Write-Log "POPUP: Logged user = $user"

        if ($user) {
            $vbsPath = "C:\Windows\Temp\wazuh_alert.vbs"
            $vbsCode = "MsgBox ""ALERTA DE SEGURANCA"" & vbCrLf & vbCrLf & ""Atividade suspeita detectada nesta maquina."" & vbCrLf & ""Sua conexao foi ISOLADA."" & vbCrLf & vbCrLf & ""ENTRE EM CONTATO COM O TIME DE T.I. IMEDIATAMENTE."" & vbCrLf & ""Nao desligue o computador."", vbCritical + vbSystemModal, ""ISOLAMENTO DE SEGURANCA"""
            Set-Content -Path $vbsPath -Value $vbsCode -Encoding ASCII
            Write-Log "POPUP: VBS created at $vbsPath"

            $taskName = "WazuhSecurityAlert"
            # schtasks.exe is more reliable than PowerShell cmdlets on some editions
            # schtasks.exe e mais confiavel que cmdlets em algumas edicoes do Windows
            $schtResult = schtasks /Create /TN $taskName /SC ONCE /ST 00:00 /TR "wscript.exe `"$vbsPath`"" /RU $user /IT /F 2>&1
            Write-Log "POPUP: schtasks /Create = $schtResult"
            $schtRun = schtasks /Run /TN $taskName 2>&1
            Write-Log "POPUP: schtasks /Run = $schtRun"
            Start-Sleep -Seconds 2
            schtasks /Delete /TN $taskName /F 2>&1 | Out-Null
            Write-Log "POPUP: Task removed (popup stays open)"
            return $true
        } else {
            Write-Log "POPUP: No logged user detected"
        }
    } catch {
        Write-Log "POPUP: Fallback FAILED - $_"
    }

    return $false
}

# ===== Main / Principal =====
Write-Log "========================================"
Write-Log "SCRIPT STARTED (PID $PID)"
Write-Log "Running as: $([System.Security.Principal.WindowsIdentity]::GetCurrent().Name)"

# Read Wazuh input (ReadLine, not ReadToEnd — avoids stdin hang)
# Ler input do Wazuh (ReadLine, nao ReadToEnd — evita travar stdin)
try {
    $input_raw = [Console]::In.ReadLine()
    Write-Log "Input received: $($input_raw.Length) chars"
} catch {
    Write-Log "FATAL: Failed to read stdin - $_"
    exit 1
}

if ([string]::IsNullOrWhiteSpace($input_raw)) {
    Write-Log "FATAL: stdin is empty"
    exit 1
}

# Parse JSON / Interpretar JSON
try {
    $ar = $input_raw | ConvertFrom-Json
} catch {
    Write-Log "FATAL: Invalid JSON - $_"
    exit 1
}

$ar_action  = $ar.command
$rule_id    = $ar.parameters.alert.rule.id
$agent_name = $env:COMPUTERNAME

Write-Log "Action=$ar_action | Rule=$rule_id | Host=$agent_name"

# ===== ADD: activate quarantine / ativar quarentena =====
if ($ar_action -eq "add") {

    Write-Log "=== QUARANTINE ACTIVATED ==="

    # Block all traffic / Bloquear todo trafego
    try {
        netsh advfirewall set allprofiles firewallpolicy blockinbound,blockoutbound 2>&1 | Out-Null
        Write-Log "FIREWALL: Full block ON"
    } catch { Write-Log "FIREWALL ERROR: $_" }

    # Allow Wazuh manager / Permitir manager do Wazuh
    try {
        netsh advfirewall firewall add rule name="WAZUH_QUARANTINE_MGR_OUT" dir=out action=allow remoteip=$WAZUH_MANAGER 2>&1 | Out-Null
        netsh advfirewall firewall add rule name="WAZUH_QUARANTINE_MGR_IN"  dir=in  action=allow remoteip=$WAZUH_MANAGER 2>&1 | Out-Null
        Write-Log "FIREWALL: Wazuh exception ($WAZUH_MANAGER)"
    } catch { Write-Log "FIREWALL ERROR Wazuh: $_" }

    # Allow DNS / Permitir DNS
    try {
        netsh advfirewall firewall add rule name="WAZUH_QUARANTINE_DNS" dir=out action=allow protocol=UDP remoteport=53 2>&1 | Out-Null
        Write-Log "FIREWALL: DNS exception"
    } catch { Write-Log "FIREWALL ERROR DNS: $_" }

    # Allow RDP from local network / Permitir RDP da rede local
    try {
        netsh advfirewall firewall add rule name="WAZUH_QUARANTINE_RDP" dir=in action=allow protocol=TCP localport=3389 remoteip=$LOCAL_NET 2>&1 | Out-Null
        Write-Log "FIREWALL: RDP exception ($LOCAL_NET)"
    } catch { Write-Log "FIREWALL ERROR RDP: $_" }

    # Show popup to user / Exibir popup para o usuario
    $popup_ok = Show-AlertPopup
    if ($popup_ok) { Write-Log "POPUP: Displayed successfully" }
    else           { Write-Log "POPUP: WARNING - No method worked" }

    Write-Log "=== QUARANTINE COMPLETE ==="
}

# ===== DELETE: remove quarantine / remover quarentena =====
elseif ($ar_action -eq "delete") {

    Write-Log "=== REMOVING QUARANTINE ==="

    # Restore default policy / Restaurar politica padrao
    netsh advfirewall set allprofiles firewallpolicy blockinbound,allowoutbound 2>&1 | Out-Null
    netsh advfirewall firewall delete rule name="WAZUH_QUARANTINE_MGR_OUT" 2>$null
    netsh advfirewall firewall delete rule name="WAZUH_QUARANTINE_MGR_IN"  2>$null
    netsh advfirewall firewall delete rule name="WAZUH_QUARANTINE_DNS"     2>$null
    netsh advfirewall firewall delete rule name="WAZUH_QUARANTINE_RDP"     2>$null

    Write-Log "FIREWALL: Default policy restored (blockinbound,allowoutbound)"
    Write-Log "=== QUARANTINE REMOVED ==="
}

else { Write-Log "UNKNOWN ACTION: $ar_action" }

Write-Log "SCRIPT FINISHED"
