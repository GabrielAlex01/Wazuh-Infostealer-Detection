#!/usr/bin/env python3
# custom-telegram.py
# Wazuh integration: send alerts to Telegram with IOC details
# Integracao Wazuh: envia alertas para Telegram com detalhes de IOC
#
# Usage: called by Wazuh integration framework (not manually)
# Uso: chamado pelo framework de integracao do Wazuh (nao manualmente)
#
# Args: alert_file, api_key (chat_id), hook_url (Telegram API)

import sys
import json
import urllib.request
import urllib.parse

# Read arguments from Wazuh / Ler argumentos do Wazuh
alert_file = sys.argv[1]
chat_id    = sys.argv[2]
hook_url   = sys.argv[3]

# Load alert JSON / Carregar JSON do alerta
with open(alert_file, 'r') as f:
    alert = json.load(f)

# Extract base fields / Extrair campos base
rule_id    = alert.get('rule', {}).get('id', '?')
rule_level = alert.get('rule', {}).get('level', '?')
rule_desc  = alert.get('rule', {}).get('description', '')
agent_name = alert.get('agent', {}).get('name', '?')
agent_ip   = alert.get('agent', {}).get('ip', '?')
timestamp  = alert.get('timestamp', '?')

# Extract MITRE IDs / Extrair IDs MITRE
mitre_ids = alert.get('rule', {}).get('mitre', {}).get('id', [])
mitre_str = ', '.join(mitre_ids) if mitre_ids else 'N/A'

# Extract Sysmon event data (IOC details) / Extrair dados do evento Sysmon (detalhes de IOC)
eventdata = alert.get('data', {}).get('win', {}).get('eventdata', {})

# Build IOC details section / Montar secao de detalhes de IOC
details_lines = []

# Process / Processo
image = eventdata.get('image', '')
if image:
    details_lines.append(f"  Processo: {image}")

# Parent process (launcher chain) / Processo pai (cadeia de lancamento)
parent = eventdata.get('parentImage', '')
if parent:
    details_lines.append(f"  Processo pai: {parent}")

# Registry key (persistence) / Chave de registro (persistencia)
target_object = eventdata.get('targetObject', '')
if target_object:
    details_lines.append(f"  Registro: {target_object}")

# Registry value (persistence) / Valor do registro (persistencia)
reg_details = eventdata.get('details', '')
if reg_details and target_object:
    details_lines.append(f"  Valor: {reg_details}")

# File path (file drop) / Caminho do arquivo (file drop)
target_file = eventdata.get('targetFilename', '')
if target_file:
    details_lines.append(f"  Arquivo: {target_file}")

# Destination IP (C2 beacon) / IP destino (beacon C2)
dest_ip   = eventdata.get('destinationIp', '')
dest_port = eventdata.get('destinationPort', '')
if dest_ip:
    dest_str = f"{dest_ip}:{dest_port}" if dest_port else dest_ip
    details_lines.append(f"  IP destino: {dest_str}")

# Build message / Montar mensagem
msg  = "WAZUH - ALERTA STEALER\n\n"
msg += f"Regra: {rule_id} (nivel {rule_level})\n"
msg += f"Descricao: {rule_desc}\n\n"
msg += f"Agente: {agent_name} ({agent_ip})\n"
msg += f"MITRE: {mitre_str}\n"

if details_lines:
    msg += "\nDetalhes:\n"
    msg += "\n".join(details_lines)
    msg += "\n"

msg += f"\nHora: {timestamp}"

# Send to Telegram / Enviar para Telegram
payload = urllib.parse.urlencode({
    'chat_id': chat_id,
    'text': msg
}).encode('utf-8')

try:
    req = urllib.request.Request(hook_url, data=payload)
    urllib.request.urlopen(req)
except Exception as e:
    # Log error to stderr (Wazuh captures it) / Logar erro no stderr (Wazuh captura)
    print(f"ERROR: {e}", file=sys.stderr)
    sys.exit(1)

sys.exit(0)
