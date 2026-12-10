# Contact Center VoIP & IVR Lab

A small model of an enterprise contact center built from scratch on Linux with open-source tools: a SIP PBX, two softphones, an IVR menu, call recording and packet-level analysis of SIP and RTP traffic.

I built this lab to learn contact center and voice communication technologies hands-on: how calls are set up with SIP, how voice travels over RTP, how IVR menus route callers, and how to troubleshoot real problems with logs and packet captures.

## Architecture

```
 Windows PC                     voip-lab (VM)                     Mobile phone
 MicroSIP softphone   <---->    Ubuntu Server 24.04 LTS   <---->   Zoiper softphone
 Extension 1001                 Asterisk PBX                       Extension 1002
 192.168.1.103                  192.168.1.100, SIP 5060/UDP        192.168.1.104
                                RTP 10000-20000/UDP
```

- **Hypervisor:** VirtualBox, bridged networking (the VM gets its own IP from the LAN via DHCP)
- **OS:** Ubuntu Server 24.04 LTS, managed over SSH
- **PBX:** Asterisk with the PJSIP channel driver
- **Codec:** G.711 (ulaw / alaw), DTMF as RFC 4733 telephone-event

## What is implemented

| Feature | Where |
|---|---|
| Two SIP extensions (1001, 1002) with digest authentication | `asterisk/pjsip.conf` |
| Extension-to-extension calling with a 20 s ring timeout | `asterisk/extensions.conf`, context `[internal]` |
| Call recording of every internal call (MixMonitor, one WAV file per call named `date-time-caller-callee.wav`) | `asterisk/extensions.conf` |
| Prompt recording line (dial 3000 to record your own greeting) | `asterisk/extensions.conf` |
| IVR menu (dial 2000): custom greeting, 1 → extension 1001, 2 → extension 1002, invalid key → "invalid" prompt and menu repeat, no input → goodbye and hang up | `asterisk/extensions.conf`, context `[ivr-main]` |
| Network configuration (DHCP) with netplan | `netplan/01-netcfg.yaml` |
| Host firewall (ufw): default deny incoming, only SSH 22/tcp, SIP 5060/udp and RTP 10000-20000/udp allowed | `ansible/asterisk.yml` |
| Automated installation and configuration with Ansible (packages, Jinja2 template for pjsip.conf, dialplan, firewall, service) | `ansible/` |
| Health check every 5 minutes with cron: restarts Asterisk if it is down, warns above 80% disk usage, logs registered phones | `scripts/healthcheck.sh` |
| Windows PowerShell report: reachability of the VoIP server (ping, SSH port), stopped automatic services, last system errors | `scripts/servis-raporu.ps1` |
| Root cause analysis of a codec misconfiguration incident | [`RCA.md`](RCA.md) |

### IVR call flow

```
Call 2000 -> Goto(ivr-main) -> Answer -> Background(greeting) + WaitExten(5)
   |-- 1        -> Dial(PJSIP/1001)
   |-- 2        -> Dial(PJSIP/1002)
   |-- invalid  -> Playback(pbx-invalid) -> back to menu
   |-- timeout  -> Playback(vm-goodbye)  -> Hangup
```

`Background()` is used instead of `Playback()` so callers can press a key while the greeting is still playing.

## Packet analysis (Wireshark)

Captured with `tcpdump` on the server and analyzed in Wireshark (call to the IVR, key 2 pressed, call routed to 1002).

![SIP call flow](docs/sip-akis.png)

Observations:

- **SIP flow:** INVITE → 401 Unauthorized → ACK → INVITE with credentials → 100 Trying → 200 OK → ACK → RTP → BYE → 200 OK. There is no 180 Ringing on the IVR leg because the PBX answers the call itself.
- **Codec negotiation (SDP):** the softphone offered G.711 alaw, ulaw and telephone-event; the PBX answered with ulaw first, so the call used G.711 ulaw.
- **Signaling and media use different ports:** SIP on 5060, RTP on dynamic ports (4000 on the PC, 17602 on the PBX).
- **RTP timing:** one packet every 20 ms (160 bytes of G.711 = 20 ms of audio), sequence number +1 and timestamp +160 per packet.
- **DTMF:** pressing "2" once produced 9 telephone-event packets while the key was held (~0.18 s) and 3 redundant "end" packets, because RTP runs over UDP and the end event must not be lost.
- **B2BUA:** Asterisk creates a separate SIP dialog for each side of the call (PC ↔ PBX and PBX ↔ phone).
- **Quality:** the PC streams had 0% loss and ~20 ms mean delta. The phone stream had 0.4% loss and one ~1 s gap; the same SSRC was affected on both legs, which showed the problem started on the phone's Wi-Fi link, not in the PBX.

## Troubleshooting log

Real problems I hit while building the lab, in the format symptom → diagnosis → root cause → fix.

| Symptom | Diagnosis | Root cause | Fix |
|---|---|---|---|
| One-way audio: phone → PC worked, PC → phone was silent | `rtp set debug on` showed RTP flowing in both directions with a matching codec, which ruled out network, NAT, firewall and codec | Windows input device was set to "Stereo Mix" instead of the microphone, so the softphone sent silent packets | Selected the real microphone in Windows and in the softphone |
| No network after install, `ping` failed with "Temporary failure in name resolution" | `ip a`: interface `enp0s3` was DOWN with no IPv4 address | Offline installation left no netplan config for the interface | Added a netplan file with `dhcp4: true`; fixed a YAML indentation error |
| VM froze during install with "soft lockup – CPU stuck" | VirtualBox showed the Hyper-V (turtle) icon | Hyper-V was active on Windows, so VirtualBox ran on top of it | `bcdedit /set hypervisorlaunchtype off` and reboot |
| Installer stuck for 15+ minutes | Installer log showed large firmware downloads at ~32 kB/s | Installer was downloading updates over a slow mobile connection | Installed offline from the ISO, connected the network afterwards |
| IVR routed the call but the mobile softphone did not ring | The test worked when the phone screen was on | Mobile OS put the softphone to sleep, so INVITE never reached it | Disabled battery optimization for the app; real mobile softphones use push notifications |
| Calls to 1002 failed immediately after a config change | SIP trace: PBX offered only G.729, phone answered 415; Asterisk warned "No path to translate" | Codec list restricted to G.729, no common codec and no G.729 transcoder | Rolled back with Ansible. Full write-up: [RCA.md](RCA.md) |
| After enabling the firewall, calls to 1002 were rejected | `pjsip show contacts`: 1002 missing | Not the firewall: the phone's Wi-Fi was off, so it was not registered | Reconnected Wi-Fi; lesson: check the simple things first |
| `cp /var/spool/asterisk/monitor/*.wav` failed | Directory permissions `drwxr-x---`, owned by `asterisk` | The shell expands `*` before `sudo` runs and could not read the directory | Used the full file name / `sudo sh -c` |

## Automation and monitoring

### Ansible

```bash
cd ansible
# create secrets.yml (not in Git):
#   pass_1001: <password>
#   pass_1002: <password>
ansible-playbook asterisk.yml -K
```

- Passwords are kept out of the repository in `secrets.yml` and injected into `templates/pjsip.conf.j2` (Jinja2). In production this would be Ansible Vault or a secrets manager.
- Handlers restart Asterisk only when `pjsip.conf` changes and reload the dialplan only when `extensions.conf` changes.
- The playbook is idempotent: the first run reported `changed=5`, the second run `changed=0`.

### Health check

```
*/5 * * * * /home/sevinc/scripts/healthcheck.sh     # root crontab
```

Tested by stopping Asterisk on purpose: the script logged `HATA asterisk durmus, yeniden baslatiliyor` and the service was running again (self-healing). Client status alone is not enough for monitoring: a softphone keeps showing "online" until its next re-registration (300 s), even if the PBX is down.

### PowerShell

The report showed several "automatic" Windows services as stopped (updaters, trigger-start services). These are expected, which is a good example of false positives: monitoring needs tuning so real problems are not lost in noise.

## How to reproduce

```bash
sudo apt update
sudo apt install -y asterisk asterisk-core-sounds-en-gsm
sudo cp asterisk/pjsip.conf asterisk/extensions.conf /etc/asterisk/
# set real passwords in /etc/asterisk/pjsip.conf (CHANGE_ME)
sudo mkdir -p /usr/share/asterisk/sounds/custom
sudo chown asterisk:asterisk /usr/share/asterisk/sounds/custom
sudo systemctl restart asterisk
sudo asterisk -rx "pjsip show endpoints"
```

Register two softphones as 1001 and 1002, dial 3000 to record a greeting, then dial 2000 to test the IVR.

Useful commands:

```bash
sudo asterisk -rx "pjsip show contacts"     # registered phones
sudo asterisk -rvvv                         # live console
pjsip set logger on                         # SIP messages
rtp set debug on                            # RTP packets
dialplan reload                             # reload dialplan without dropping calls
sudo tcpdump -i enp0s3 -w call.pcap udp port 5060 or udp portrange 10000-20000
```

## What I learned

- SIP handles signaling only; audio travels separately over RTP, so "call connects but no audio" is almost always an RTP, NAT, firewall or endpoint issue.
- Separating network problems from endpoint problems with RTP debugging and packet captures before changing anything.
- Linux server basics: systemd services, permissions and ownership, netplan, SSH/SCP, reading logs.
- Designing an IVR: menus that accept input during prompts, invalid-input and timeout handling.
- Call recordings contain personal data, so access must be restricted (the recording directory is readable only by the `asterisk` user).
- Infrastructure as code: one idempotent playbook replaces many manual steps, and a bad change can be rolled back with one command.
- Monitoring from the server side, self-healing, and tuning alerts to avoid false positives.
- Writing a root cause analysis with timeline, evidence, root cause and prevention.

## Next steps

- Deploy a containerized service on OpenShift
- Restrict firewall rules to trusted source networks
- Use Ansible Vault for secrets
