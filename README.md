*Read this in* [*Portuguese (pt-BR)*](README.PT-BR.md)

# Wazuh Infostealer Detection Lab (Ghost C2)

A Purple Team lab focused on behavioral detection and automated containment of infostealers using Sysmon and Wazuh. This project documents the full attack chain emulated in an isolated lab and provides behavioral detection rules, structured Telegram alerts with IOCs, and automated host isolation via Wazuh Active Response.

> **Responsible Research Notice**: Following responsible security practices, the source code for the emulated agent, BadUSB (RP2040) payloads, and C2 server is kept in a private repository. This public repository contains the telemetry architecture, technical analysis of the TTPs, MITRE ATT&CK mapping, Wazuh rules, Active Response scripts, and the cleanup script. All content is provided strictly for educational purposes and authorized lab environments.

---

## Lab Architecture

```
┌─────────────┐        USB HID        ┌──────────────────┐
│   RP2040    │ ───────────────────►  │  Target (Win)    │
│  (BadUSB)   │   Keyboard injection  │  Runs agent      │
└─────────────┘                       └────────┬─────────┘
                                               │ HTTP :8443
                                               ▼
                                      ┌──────────────────┐
                                      │  Ghost C2 Server │
                                      │  (Docker / AWS)  │
                                      │  Dashboard + API │
                                      └────────┬─────────┘
                                               │
                                      ┌────────▼─────────┐
                                      │  Wazuh / Sysmon  │
                                      │  Detection Layer │
                                      └──────────────────┘
```

---

## Detection & Response (Wazuh + Sysmon)

The `detection/` folder contains the complete defensive layer used to identify malicious behavior and isolate the compromised endpoint.

### Detection Philosophy

The rules follow a behavioral approach designed to identify the underlying technique rather than relying on static filenames or file hashes. By monitoring patterns such as a script interpreter connecting to a public IP address or a Registry Run key pointing to a user-writable folder, the detections remain effective against tool variations and other infostealers using the same vectors.

### Two-Layer Approach

**Layer 1 (Individual Indicators, levels 10 to 12):** each rule detects a specific suspicious behavior and sends an immediate alert to the SOC Telegram channel.

| Rule | SID | Detected Behavior | MITRE ATT&CK |
|---|---|---|---|
| Suspicious persistence | 100104 | Run key launching an interpreter from a writable folder | T1547.001 |
| Launcher chain | 100103 | Script interpreter spawning another interpreter | T1059.005 / T1059.001 |
| Suspected C2 beacon | 100102 | Script interpreter connecting to a public IP | T1071.001 |
| Script file drop | 100105 | Script created in a user-writable folder | T1105 / T1036.005 |

**Layer 2 (Correlation, level 14):** when 2 or more Layer 1 indicators fire on the same agent within 5 minutes, rule `100110` triggers **automatic host isolation**.

### Automatic Host Isolation

When rule `100110` fires, Wazuh Active Response executes the following sequence on the Windows endpoint:

1. Invokes `stealer-quarantine.cmd`, which runs `stealer-quarantine.ps1` under the agent service context.
2. Configures all Windows Firewall profiles to block all inbound and outbound traffic (`blockinbound,blockoutbound`).
3. Adds specific exceptions to preserve communication with the Wazuh Manager (along with DNS and local RDP exceptions configured for lab management).
4. Displays a security alert popup directly on the logged-in user's desktop via the native `WTSSendMessage` API (crossing Session 0 isolation from `SYSTEM`), with a VBS and Scheduled Task fallback.
5. Automatically restores the default firewall policy after the configured timeout (default: 1 hour).

### Telegram Alerts with IOC Details

Every Layer 1 alert triggers the `custom-telegram.py` integration, sending the following details to the SOC channel:

* Rule ID, severity level, and description
* Affected agent name and IP address
* MITRE ATT&CK technique IDs
* IOCs extracted from Sysmon: process path, parent process, registry key and value, created file path, and destination IP/port

---

## Repository Structure

```
SEU-REPO-PUBLICO/
├── README.md
├── README.pt-BR.md
├── cleanup/
│   └── cleanup.ps1                  # Cleanup and firewall restoration script
└── detection/
    ├── wazuh_rules.xml              # Behavioral detection rules (local_rules.xml)
    ├── wazuh_ossec.xml              # Additions for ossec.conf (AR + Telegram)
    ├── custom-telegram              # Shell wrapper (uses system Python)
    ├── custom-telegram.py           # Telegram integration with IOC extraction
    └── active-response/
        ├── stealer-quarantine.cmd   # Active Response wrapper
        └── stealer-quarantine.ps1   # Quarantine script (firewall + popup)
```

---

## Prerequisites & Defensive Deployment

### Prerequisites

* Wazuh Manager 4.x on a Linux server
* Wazuh Agent installed on a Windows 10/11 host
* Sysmon v15+ installed on Windows endpoints (SwiftOnSecurity config recommended)
* Telegram Bot token and Chat ID for receiving alerts

### Deployment Steps

1. **Clone the repository:**
   ```bash
   git clone https://github.com/GabrielAlex01/Wazuh-Infostealer-Detection
   ```
2. **Add the detection rules to the Wazuh Manager:** copy the contents of `detection/wazuh_rules.xml` into `/var/ossec/etc/rules/local_rules.xml`.
3. **Configure Active Response and Telegram:** add the blocks from `detection/wazuh_ossec.xml` to `/var/ossec/etc/ossec.conf`, replacing `<BOT_TOKEN>` and `<CHAT_ID>` with your values.
4. **Install the Telegram integration:** copy `detection/custom-telegram` and `detection/custom-telegram.py` to `/var/ossec/integrations/` and set permissions:
   ```bash
   sudo chmod 750 /var/ossec/integrations/custom-telegram /var/ossec/integrations/custom-telegram.py
   sudo chown root:wazuh /var/ossec/integrations/custom-telegram /var/ossec/integrations/custom-telegram.py
   ```
5. **Configure and deploy the quarantine script on the Windows agent:** before copying, edit `detection/active-response/stealer-quarantine.ps1` and set `$WAZUH_MANAGER` (your Wazuh Manager IP) and `$LOCAL_NET` (your local subnet). Then copy `stealer-quarantine.cmd` and `stealer-quarantine.ps1` to `C:\Program Files (x86)\ossec-agent\active-response\bin\`.
6. **Restart the Wazuh Manager:**
   ```bash
   sudo systemctl restart wazuh-manager
   ```

### Known Limitations & Production Tuning

* **Firewall exceptions during quarantine:** outbound DNS (UDP 53) and local-subnet RDP exceptions were kept in the script strictly for lab convenience. In production environments, remove the DNS exception (to prevent DNS tunneling exfiltration) and restrict RDP to a single administrative jump host.
* **False positives on developer workstations:** rules `100102` (interpreter connecting to a public IP) and `100105` (script written to a writable directory) can fire frequently on developer machines running package managers (`pip`, `npm`) or legitimate scripts. In production, apply path allowlists or scope rules to specific agent groups.
* **Correlation behavior (`100110`):** the rule uses `frequency="2"` across the `stealer_c2` group, meaning two triggers of the same rule within 5 minutes will initiate isolation. For real-world deployments, consider requiring distinct rule matches or raising the threshold before triggering automated containment.

---

## Technical Analysis of the Emulated Attack Chain

To validate Sysmon telemetry and Wazuh rules under realistic conditions, a functional infostealer prototype was emulated in an isolated lab communicating with a dedicated C2 receiver (hosted in a hardened Docker container on a temporary AWS EC2 instance with a rotating public IP). Below is the technical breakdown of the simulated techniques.

### HTTP-Based C2 & Execution Context

The command-and-control architecture uses periodic HTTP requests (beaconing) instead of a persistent raw TCP reverse shell. The agent sends regular HTTP POST heartbeats carrying its device ID and privilege level, retrieving queued tasks from the server on subsequent beacons.

Command execution inherits the security context of the agent process. Membership in the Administrators group and having an elevated process token are separate Windows security properties, meaning elevated actions only succeed when the process itself is elevated. Console visibility management (`GetConsoleWindow` + `ShowWindow` with `SW_HIDE`) runs purely in user mode and remains observable through endpoint telemetry and process monitoring.

### Windows API Keylogger

The keylogging module interacts with native Windows APIs through Python's `ctypes`, using edge detection (checking the `0x8000` high-order bit) to avoid duplicate keystrokes while logging active window titles for context:

| Windows API | Purpose |
|---|---|
| `GetAsyncKeyState()` | Retrieves the current state of a virtual key |
| `GetForegroundWindow()` | Identifies the currently active window |
| `GetWindowTextW()` | Retrieves the active window title |
| `OpenInputDesktop()` | Detects locked and unlocked session transitions |

### File Transfer (Exfiltration)

```
Local file (binary)
  → Base64 encoding + metadata (filename, device ID, size)
    → HTTP POST (JSON) to Flask receiver
      → Separate storage of binary (.bin) and metadata (.meta.json)
```

> **Technical note:** Base64 provides data representation compatibility for transporting binary files inside JSON and offers zero encryption or confidentiality in transit.

### Persistence: Registry Run Key + VBS Launcher

The agent writes two files to `%APPDATA%\Microsoft\Edge\Update\` (`msedgeupdate.py` and `msedgeupdate.vbs`) and creates a value under `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` named `MicrosoftEdgeUpdate` pointing to `wscript.exe "%APPDATA%\Microsoft\Edge\Update\msedgeupdate.vbs"`.

Modifying the `HKCU` hive requires no administrative privileges, and the VBS launcher prevents a terminal window from flashing on user logon. Sysmon Event ID 13 captures this registry modification and triggers rule `100104` based on the combination of a Run key launching an interpreter from a user-writable directory.

### Concealment & Signature-Based Antivirus Limitations

In addition to filename and path masquerading (MITRE T1036.005), files are assigned **Hidden** and **System** attributes (`0x06`) via `SetFileAttributesW` in `kernel32.dll` (MITRE T1564.001), hiding them from default Windows Explorer views.

Because the emulated agent runs as a Python script relying on legitimate interpreters (`python.exe`, `wscript.exe`) and standard Windows APIs without hooks or known compiled malware signatures, signature-focused antivirus tools frequently fail to flag it. Behavioral telemetry through Sysmon combined with Wazuh correlation closes this visibility gap.

### Lab Server Hardening (Docker)

While the C2 server code remains private, the AWS lab receiver was deployed inside a Docker container applying DevSecOps hardening controls:

* `read_only: true` (read-only root filesystem)
* `no-new-privileges` (prevents privilege escalation inside the container)
* `cap_drop: ALL` (drops all Linux capabilities)
* `mem_limit: 128m` and `pids_limit: 30` (strict resource caps)
* Minimal `python:3.11-alpine` image without interactive shell, SSH, wget, or netcat, protected by separate authentication keys (`API_KEY` and `DASHBOARD_KEY`), configurable rate limiting, and IDOR ownership validation on file endpoints.

---

## MITRE ATT&CK Mapping

| Technique | ID | Lab Context |
|---|---|---|
| Replication Through Removable Media | T1091 | Physical payload delivery via BadUSB (RP2040) |
| Command and Scripting Interpreter: PowerShell | T1059.001 | Initial execution and shell commands |
| Command and Scripting Interpreter: Windows Command Shell | T1059.003 | Auxiliary command execution via cmd |
| Command and Scripting Interpreter: Visual Basic | T1059.005 | VBS launcher for silent persistence |
| Command and Scripting Interpreter: Python | T1059.006 | Agent execution via Python interpreter |
| Boot or Logon Autostart Execution: Registry Run Keys | T1547.001 | Persistence under `HKCU\...\Run` |
| Abuse Elevation Control Mechanism: Bypass UAC | T1548.002 | Elevation in the administrative lab scenario |
| Credentials from Password Stores: Browsers | T1555.003 | Emulated browser credential collection |
| Unsecured Credentials: WiFi Passwords | T1552.001 | Emulated Wi-Fi profile extraction |
| Exfiltration Over C2 Channel | T1041 | File and telemetry transfer over HTTP |
| Application Layer Protocol: HTTP | T1071.001 | Periodic HTTP beaconing |
| Masquerading: Match Legitimate Name or Location | T1036.005 | Files mimicking Microsoft Edge updates |
| Hide Artifacts: Hidden Files and Directories | T1564.001 | Hidden + System attributes via `kernel32.dll` |
| Hide Artifacts: Hidden Window | T1564.003 | Hidden console window execution |
| Input Capture: Keylogging | T1056.001 | Keystroke capture via `GetAsyncKeyState` |
| Ingress Tool Transfer | T1105 | Script files written to user-writable folders |

---

## Cleanup & Restoration

To remove test artifacts and manually restore the default Windows Firewall policy after host isolation, run `cleanup/cleanup.ps1` as Administrator:

```powershell
powershell -ExecutionPolicy Bypass -File cleanup\cleanup.ps1
```

The script terminates lab processes, removes files from test paths, cleans up Registry persistence keys, removes temporary test exclusions, and restores the Wazuh quarantine firewall rules.

---

## Troubleshooting

| Problem | Solution |
|---|---|
| Wazuh rules do not trigger | Confirm Sysmon is running on the Windows endpoint and that the agent `ossec.conf` monitors the `Microsoft-Windows-Sysmon/Operational` event channel |
| Alerts are not delivered to Telegram | Verify permissions (`chmod 750` and `chown root:wazuh`) on `/var/ossec/integrations/custom-telegram*` and inspect `/var/ossec/logs/integrations.log` |
| Agent loses manager connectivity after isolation | Ensure `$WAZUH_MANAGER` in `stealer-quarantine.ps1` matches your exact Wazuh Manager IP address |
| Popup does not appear on the user's screen | Check the detailed log at `C:\Windows\Temp\wazuh_quarantine.log` to inspect the `WTSSendMessage` return code or VBS fallback output |

---

## License

This project is provided strictly for educational and authorized security testing purposes.

## Author

**Gabriel Alex** | [github.com/GabrielAlex01](https://github.com/GabrielAlex01)
