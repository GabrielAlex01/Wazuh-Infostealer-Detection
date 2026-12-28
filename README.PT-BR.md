*Read this in* [*English*](README.md)

# Wazuh Infostealer Detection Lab (Ghost C2)

Laboratório Purple Team focado em detecção comportamental e contenção automatizada de infostealers usando Sysmon e Wazuh. O projeto documenta toda a cadeia de ataque emulada em ambiente controlado e entrega regras comportamentais, alertas estruturados no Telegram com IOCs e isolamento automático de host via Active Response.

> **Aviso de Pesquisa Responsável**: Por boas práticas, o código-fonte do agente emulado, os payloads BadUSB (RP2040) e o servidor C2 foram mantidos em repositório privado. Este repositório público reúne a arquitetura de telemetria, a análise técnica das TTPs, o mapeamento MITRE ATT&CK, as regras do Wazuh, os scripts de Active Response e o script de limpeza.
---

## Arquitetura do Laboratório

```
┌─────────────┐        USB HID        ┌──────────────────┐
│   RP2040    │ ───────────────────►  │  Alvo (Windows)  │
│  (BadUSB)   │   Injeção de teclado  │  Executa agente  │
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
                                      │  Camada Detecção │
                                      └──────────────────┘
```

---

## Detecção e Resposta (Wazuh + Sysmon)

A pasta `detection/` reúne toda a camada defensiva utilizada para identificar o comportamento malicioso e isolar o endpoint comprometido.

### Filosofia de Detecção

As regras foram escritas com abordagem comportamental para identificar a técnica utilizada em vez de depender de nomes de arquivo ou hashes estáticos. Ao monitorar padrões como um interpretador de script abrindo conexão para um IP público ou uma chave de inicialização apontando para uma pasta gravável pelo usuário, a detecção continua válida contra variações da ferramenta e outros infostealers que adotem os mesmos vetores.

### Abordagem em Duas Camadas

**Camada 1 (Indicadores Individuais, níveis 10 a 12):** cada regra monitora um comportamento suspeito específico e envia um alerta imediato para o canal do SOC no Telegram.

| Regra | SID | Comportamento Detectado | MITRE ATT&CK |
|---|---|---|---|
| Persistência suspeita | 100104 | Chave Run executando interpretador a partir de pasta gravável | T1547.001 |
| Cadeia de lançamento | 100103 | Interpretador de script iniciando outro interpretador | T1059.005 / T1059.001 |
| Beacon C2 suspeito | 100102 | Interpretador de script conectando a IP público | T1071.001 |
| File drop de script | 100105 | Script gravado em pasta gravável pelo usuário | T1105 / T1036.005 |

**Camada 2 (Correlação, nível 14):** quando 2 ou mais indicadores da Camada 1 disparam no mesmo agente em uma janela de 5 minutos, a regra `100110` aciona o **isolamento automático do host**.

### Isolamento Automático de Host

Ao disparar a regra `100110`, o Active Response do Wazuh executa a seguinte sequência no endpoint Windows:

1. Chama `stealer-quarantine.cmd`, que executa `stealer-quarantine.ps1` com privilégios do serviço do agente.
2. Altera a política de todos os perfis do Windows Firewall para bloquear todo o tráfego de entrada e saída (`blockinbound,blockoutbound`).
3. Cria exceções específicas para manter a comunicação com o Wazuh Manager (além de DNS e RDP local configurados para o cenário de laboratório).
4. Exibe um popup de alerta de segurança diretamente na área de trabalho do usuário logado usando a API nativa `WTSSendMessage` (atravessando o isolamento da Session 0 do `SYSTEM`), com fallback via VBS e tarefa agendada.
5. Restaura a política padrão do firewall automaticamente após o timeout configurado (padrão de 1 hora).

### Alertas no Telegram com Detalhes de IOC

Cada alerta da Camada 1 aciona a integração `custom-telegram.py`, enviando ao canal do SOC:

* ID da regra, nível de severidade e descrição
* Nome e IP do agente afetado
* IDs das técnicas no MITRE ATT&CK
* IOCs extraídos do Sysmon: processo, processo pai, chave e valor de registro, arquivo criado e IP/porta de destino

---

## Estrutura do Repositório

```
SEU-REPO-PUBLICO/
├── README.md
├── README.pt-BR.md
├── cleanup/
│   └── cleanup.ps1                  # Script de limpeza e restauração de firewall
└── detection/
    ├── wazuh_rules.xml              # Regras comportamentais (local_rules.xml)
    ├── wazuh_ossec.xml              # Blocos para ossec.conf (AR + Telegram)
    ├── custom-telegram              # Wrapper shell (usa Python do sistema)
    ├── custom-telegram.py           # Integração Telegram com extração de IOCs
    └── active-response/
        ├── stealer-quarantine.cmd   # Wrapper do Active Response
        └── stealer-quarantine.ps1   # Script de quarentena (firewall + popup)
```

---

## Pré-requisitos e Deploy da Camada Defensiva

### Pré-requisitos

* Wazuh Manager 4.x em servidor Linux
* Agente Wazuh instalado em host Windows 10/11
* Sysmon v15+ instalado nos endpoints Windows (recomendado com a configuração SwiftOnSecurity)
* Bot e Chat ID do Telegram para recebimento dos alertas

### Passo a Passo de Deploy

1. **Clone o repositório:**
   ```bash
   git clone https://github.com/GabrielAlex01/Wazuh-Infostealer-Detection
   ```
2. **Adicione as regras no Wazuh Manager:** copie o conteúdo de `detection/wazuh_rules.xml` para `/var/ossec/etc/rules/local_rules.xml`.
3. **Configure o Active Response e o Telegram:** adicione os blocos de `detection/wazuh_ossec.xml` ao `/var/ossec/etc/ossec.conf`, substituindo `<BOT_TOKEN>` e `<CHAT_ID>` pelos seus valores.
4. **Instale a integração do Telegram:** copie `detection/custom-telegram` e `detection/custom-telegram.py` para `/var/ossec/integrations/` e ajuste as permissões:
   ```bash
   sudo chmod 750 /var/ossec/integrations/custom-telegram /var/ossec/integrations/custom-telegram.py
   sudo chown root:wazuh /var/ossec/integrations/custom-telegram /var/ossec/integrations/custom-telegram.py
   ```
5. **Configure e instale o script de quarentena no agente Windows:** antes de copiar, edite `detection/active-response/stealer-quarantine.ps1` e ajuste `$WAZUH_MANAGER` (IP do seu Wazuh Manager) e `$LOCAL_NET` (sua sub-rede local). Em seguida, copie `stealer-quarantine.cmd` e `stealer-quarantine.ps1` para `C:\Program Files (x86)\ossec-agent\active-response\bin\`.
6. **Reinicie o Wazuh Manager:**
   ```bash
   sudo systemctl restart wazuh-manager
   ```

### Limitações Conhecidas e Tuning para Produção

* **Exceções de firewall na quarentena:** as regras de liberação de DNS (UDP 53) e RDP na sub-rede local foram mantidas no script apenas para facilitar o gerenciamento do laboratório. Em ambiente de produção, recomenda-se remover a exceção de DNS (para mitigar exfiltração via DNS tunneling) e restringir o RDP a um único endereço de jump host administrativo.
* **Falsos positivos em estações de desenvolvimento:** as regras `100102` (interpretador conectando a IP público) e `100105` (script criado em pastas graváveis) podem disparar com frequência em máquinas de desenvolvedores durante o uso de gerenciadores de pacotes (`pip`, `npm`) ou scripts legítimos. Para produção, aplique allowlists por caminho assinado ou escopo de agentes.
* **Comportamento da correlação (`100110`):** a regra usa `frequency="2"` sobre o grupo `stealer_c2`, o que significa que dois disparos da mesma regra em 5 minutos já acionam a quarentena. Em ambientes reais, vale combinar condições distintas ou elevar o limiar antes de automatizar o bloqueio de rede.

---

## Análise Técnica da Cadeia de Ataque Emulada

Para validar a telemetria do Sysmon e as regras do Wazuh em um cenário realista, foi emulado em laboratório isolado um protótipo de infostealer controlado por servidor C2 próprio (hospedado em container Docker em instância EC2 temporária na AWS com IP rotativo). Abaixo está o detalhamento técnico das técnicas simuladas.

### C2 via HTTP e Contexto de Execução

A arquitetura de comando e controle utiliza requisições HTTP periódicas (beaconing) em vez de um reverse shell TCP contínuo. O agente envia heartbeats via HTTP POST com identificador do dispositivo e nível de privilégio, recolhendo comandos enfileirados no painel no beacon seguinte.

A execução de comandos herda o contexto de segurança do processo do agente. Pertencer ao grupo Administradores e possuir um token de processo elevado são propriedades distintas no Windows, de modo que privilégios administrativos só ficam disponíveis quando ocorre elevação explícita. O agente utiliza `GetConsoleWindow` e `ShowWindow` (`SW_HIDE`) para ocultar a janela do console, truques de user-mode que permanecem totalmente visíveis para telemetria de endpoint e inspeção de processos.

### Keylogger via API do Windows

O componente de captura de teclas utiliza funções nativas do Windows via `ctypes`, aplicando detecção de borda (verificação do bit `0x8000`) para evitar registros duplicados e coletando o título da janela ativa para contextualizar o evento:

| API Windows | Finalidade |
|---|---|
| `GetAsyncKeyState()` | Obtém o estado atual de uma tecla virtual |
| `GetForegroundWindow()` | Identifica a janela em foco no momento |
| `GetWindowTextW()` | Obtém o título da janela ativa |
| `OpenInputDesktop()` | Detecta transições de sessão bloqueada e desbloqueada |

### Transferência de Arquivos (Exfiltração)

```
Arquivo local (binário)
  → Codificação Base64 + metadados (nome, device ID, tamanho)
    → HTTP POST (JSON) para o servidor Flask
      → Armazenamento separado de binário (.bin) e metadados (.meta.json)
```

> **Nota técnica:** Base64 serve apenas para representação de dados binários dentro de JSON e não oferece confidencialidade ou criptografia no transporte.

### Persistência: Registry Run Key + Launcher VBS

O agente cria dois arquivos em `%APPDATA%\Microsoft\Edge\Update\` (`msedgeupdate.py` e `msedgeupdate.vbs`) e adiciona uma entrada em `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` chamada `MicrosoftEdgeUpdate` apontando para `wscript.exe "%APPDATA%\Microsoft\Edge\Update\msedgeupdate.vbs"`.

A hive `HKCU` não exige privilégios administrativos para escrita, e o launcher VBS evita a abertura visível de um terminal a cada logon. O Sysmon Event ID 13 captura essa alteração no registro e aciona a regra `100104` pela combinação de chave Run com interpretador em pasta gravável.

### Ocultação e Limitações de Antivírus por Assinatura

Além do mascaramento de nome e caminho (MITRE T1036.005), os arquivos recebem atributos **Hidden** e **System** (`0x06`) via `SetFileAttributesW` da `kernel32.dll` (MITRE T1564.001), ficando ocultos nas visualizações padrão do Windows Explorer.

Como o protótipo é executado como script Python usando interpretadores legítimos (`python.exe`, `wscript.exe`) e APIs nativas sem hooks ou binários compilados conhecidos, antivírus baseados principalmente em assinatura tendem a não gerar alertas. É exatamente nesse espaço que a telemetria comportamental com Sysmon e a correlação no Wazuh passam a fazer diferença.

### Hardening do Servidor de Laboratório (Docker)

Embora o código do servidor C2 permaneça privado, o ambiente de testes na AWS foi implantado em container Docker seguindo práticas de hardening:

* `read_only: true` (sistema de arquivos somente leitura)
* `no-new-privileges` (bloqueio de escalação de privilégios no container)
* `cap_drop: ALL` (remoção de todas as capabilities Linux)
* `mem_limit: 128m` e `pids_limit: 30` (limitação estrita de recursos)
* Imagem `python:3.11-alpine` sem shell interativo, SSH, wget ou netcat, com autenticação por chaves separadas (`API_KEY` e `DASHBOARD_KEY`), rate limiting configurável e validação contra IDOR nos endpoints de arquivos.

---

## Mapeamento MITRE ATT&CK

| Técnica | ID | Descrição no Laboratório |
|---|---|---|
| Replicação via Mídia Removível | T1091 | Entrega física do payload via BadUSB (RP2040) |
| Interpretador de Comandos: PowerShell | T1059.001 | Execução inicial e comandos de shell |
| Interpretador de Comandos: Windows Command Shell | T1059.003 | Execução auxiliar via cmd |
| Interpretador de Comandos: Visual Basic | T1059.005 | Launcher VBS para persistência silenciosa |
| Interpretador de Comandos: Python | T1059.006 | Execução do agente em Python |
| Autostart na Inicialização: Registry Run Keys | T1547.001 | Persistência em `HKCU\...\Run` |
| Abuso de Controle de Elevação: Bypass UAC | T1548.002 | Elevação no cenário administrativo de laboratório |
| Credenciais de Armazenamento: Navegadores | T1555.003 | Emulação de coleta de credenciais salvas |
| Credenciais Não Protegidas: Senhas Wi-Fi | T1552.001 | Emulação de extração de perfis Wi-Fi |
| Exfiltração pelo Canal C2 | T1041 | Envio de arquivos e telemetria via HTTP |
| Protocolo de Camada de Aplicações: HTTP | T1071.001 | Beaconing periódico via HTTP |
| Masquerading: Nome ou Local Legítimo | T1036.005 | Arquivos simulando atualização do Microsoft Edge |
| Ocultar Artefatos: Arquivos e Diretórios Ocultos | T1564.001 | Atributos Hidden + System via `kernel32.dll` |
| Ocultar Artefatos: Janela Oculta | T1564.003 | Ocultação da janela do console |
| Captura de Input: Keylogging | T1056.001 | Captura de teclas via `GetAsyncKeyState` |
| Transferência de Ferramenta | T1105 | Gravação de scripts em pasta gravável pelo usuário |

---

## Limpeza e Restauração

Para remover os artefatos de teste e restaurar manualmente a política padrão do Windows Firewall caso o host tenha sido isolado, execute `cleanup/cleanup.ps1` como Administrador:

```powershell
powershell -ExecutionPolicy Bypass -File cleanup\cleanup.ps1
```

O script encerra processos do laboratório, remove arquivos criados nos caminhos de teste, limpa chaves de persistência no registro, remove exclusões temporárias de teste e restaura as regras de quarentena do Wazuh no firewall.

---

## Solução de Problemas

| Problema | Solução |
|---|---|
| Regras do Wazuh não disparam | Verifique se o Sysmon está ativo no endpoint Windows e se o `ossec.conf` do agente coleta o canal `Microsoft-Windows-Sysmon/Operational` |
| Alertas não chegam no Telegram | Confirme as permissões (`chmod 750` e `chown root:wazuh`) em `/var/ossec/integrations/custom-telegram*` e cheque os logs em `/var/ossec/logs/integrations.log` |
| Agente perde comunicação com o manager após isolamento | Confira se o valor de `$WAZUH_MANAGER` em `stealer-quarantine.ps1` corresponde exatamente ao IP do seu Wazuh Manager |
| Popup não aparece na tela do usuário | Verifique o log detalhado em `C:\Windows\Temp\wazuh_quarantine.log` para checar o retorno da chamada `WTSSendMessage` ou do fallback VBS |

---

## Licença

Este projeto é fornecido exclusivamente para fins educacionais e testes de segurança autorizados.

## Autor

**Gabriel Alex** | [github.com/GabrielAlex01](https://github.com/GabrielAlex01)