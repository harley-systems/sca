**What it does:**
- Picks the YubiKey as `fido2_init` does: `ykman list --serials`, and `--device SERIAL` when more than one is attached. A key without a serial (Security Key series) is used when it is the only one plugged in
- Reads `ykman fido info` first. With no FIDO2 PIN set, a blocked PIN, one that needs the key unplugged after 3 wrong tries, or one try left, it stops before any PIN is asked for or tried
- Needs ykman 5 or newer: only its `ykman fido credentials list --csv` shows the full credential IDs. With ykman 4 it stops and says so
- Asks for the FIDO2 PIN, or reads it from `--pin-file`, and gives it to ykman on its stdin, never on its command line. It is not logged, printed or stored. A wrong PIN is reported with the tries left
- `list`: one line per credential, with its short ID, relying party (RP ID) and user name, and for an `ssh:NAME` credential the `~/.ssh/id_ecdsa_sk_rk_NAME` or `~/.ssh/id_ed25519_sk_rk_NAME` file when one exists (matched by name). Then how many more credentials fit on the key, when `ykman fido info` says
- `delete`: the ID start must match exactly one credential (an ambiguous one lists its matches). It shows the credential, says what stops working, and asks `delete it? [y/N]` unless `-f` is given; without a terminal `-f` is required. Then it runs `ykman fido credentials delete --force <full ID>`
- Names, user names and RP IDs come from websites: control characters are removed before they are printed. sca never deletes a file in `~/.ssh`

**Example:**
```bash
sca security_key fido2_credentials list
#   2 passkey(s) and resident SSH key(s) on the YubiKey 12345678:
#
#     3f2a91c0  ssh:sca     openssh
#               key file: /home/me/.ssh/id_ed25519_sk_rk_sca (matched by name)
#     a71b0e44  github.com  me (Me Example)
#   room for 98 more on the key.
sca security_key fido2_credentials delete a71b0e44   # shows it, then asks
```

Unattended, with the PIN in a file:
```bash
sca security_key fido2_credentials list --device 12345678 --pin-file fido2.pin
sca security_key fido2_credentials delete --device 12345678 --pin-file fido2.pin -f 3f2a91c0
```

See [Managing passkeys and resident keys](../yubikey.md#managing-passkeys-and-resident-keys).
