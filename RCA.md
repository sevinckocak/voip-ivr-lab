# Root Cause Analysis: Calls to extension 1002 failing after a configuration change

| | |
|---|---|
| **Date** | 11 December 2026 |
| **Severity** | High: all calls to extension 1002 failed |
| **Duration** | ~4 minutes (01:44 – 01:48) |
| **Status** | Resolved |

> This incident was reproduced intentionally in my lab to practice change management and troubleshooting. The timeline, logs and fix are real.

## Summary

A configuration change deployed with Ansible restricted extension 1002 to the G.729 codec. The softphone on 1002 does not support G.729 and Asterisk has no G.729 transcoder, so every call to 1002 was rejected. The change was rolled back with the same Ansible playbook and calls were restored.

## Impact

- Every call to extension 1002 failed immediately. The caller saw the call fail; the callee's phone rejected the call.
- Other extensions and the IVR were not affected (calls to 1001 still worked).

## Timeline

| Time | Event |
|---|---|
| 01:44 | Template `pjsip.conf.j2` changed (`allow=g729` for 1002) and deployed with `ansible-playbook` (changed=2, Asterisk restarted) |
| 01:45 | Symptom reported: "Calling 1002 from 1001, the call fails and closes by itself" |
| 01:45 | Checked registrations with `pjsip show contacts`: both phones registered, so network and registration were ruled out |
| 01:45:46 | Reproduced the call with `pjsip set logger on` and `asterisk -rvvv` |
| 01:46 | Root cause identified from SIP messages and Asterisk warnings |
| 01:48 | Change rolled back (`allow=ulaw,alaw`) and redeployed with Ansible (changed=2) |
| 01:48 | Test call 1001 → 1002 successful, two-way audio confirmed |

## Detection and diagnosis

1. **Was the callee reachable?** `pjsip show contacts` showed 1002 registered. The call did reach the phone, so this was not a Wi-Fi or registration problem (unlike an earlier incident).
2. **What did the PBX say?** The Asterisk console showed:
   ```
   WARNING: channel.c: ast_channel_make_compatible_helper:
   No path to translate from PJSIP/1002-00000005 to PJSIP/1001-00000004
   ```
3. **What did the SIP messages show?**
   - Caller (MicroSIP) offered PCMA, PCMU and telephone-event in its SDP.
   - The PBX sent the callee an INVITE offering **only G.729** (`m=audio ... RTP/AVP 18`, `a=rtpmap:18 G729/8000`).
   - The callee (Zoiper) answered **`415 Unsupported Media Type`**.
   - The PBX answered the caller with **`603 Decline`**.
   - The PBX's CANCEL to the callee got `481 Call/Transaction Does Not Exist`, because the callee had already rejected the INVITE.

## Root cause

The codec list of endpoint 1002 was changed from `ulaw,alaw` to `g729`:

1. **No common codec with the phone:** the softphone does not support G.729, so it rejected the INVITE with 415.
2. **No transcoding path in the PBX:** the caller uses G.711 and the callee was limited to G.729. Asterisk would need to transcode between them, but no G.729 codec module is installed (G.729 requires a separate module), so the PBX could not bridge the call ("No path to translate").

The change was deployed without checking which codecs the endpoint supports and without a test call after the deployment.

## Resolution

Reverted the template to `allow=ulaw,alaw` and ran the same Ansible playbook. The handler restarted Asterisk, phones re-registered and a test call 1001 → 1002 worked with two-way audio.

## Prevention

| Action | Why |
|---|---|
| Before changing codecs, check what every affected endpoint supports | A codec change must match the devices on both sides |
| Run a test call after every deployment that touches `pjsip.conf` (add it to the change checklist) | The problem would have been caught before any user noticed |
| Keep all configuration in Git and deploy only through Ansible | The rollback was a one-line change and a single command |
| Deploy to a test environment first, then production in a maintenance window | Changes that restart Asterisk drop active calls |
| Monitor call failure codes (403, 415, 488, 603) and "No path to translate" warnings | Detect failing calls automatically instead of waiting for complaints |

## Lessons learned

- "The call fails" can mean many things; checking registration first and then reading the SIP flow narrowed it down in minutes.
- SDP shows exactly which codecs each side offers; 415/488 responses and translation warnings point to codec problems.
- Infrastructure as code makes both the mistake and the fix fast; the safety net is testing, not avoiding change.
