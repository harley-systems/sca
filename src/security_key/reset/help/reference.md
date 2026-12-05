**What it does:**
- Picks the key as `init` does (`--device`, else `<entity>_security_key_id`, else the only key attached), and runs `ykman --device <serial> piv reset --force` on it. This works whatever the state of the PIN and PUK, unlike `yubico-piv-tool -a reset`, which needs both blocked
- **Destroys every PIV key and certificate on that YubiKey**, including other entities' keys on it; those configured with the same serial are listed first. OpenPGP, FIDO2 and OTP are not touched
- Shows the serial and `ykman piv info`, then asks for the serial to be typed. At a terminal it always asks; without one it needs `-y`, `--yes`, and otherwise stops with nothing changed
- Renames the entity's `<prefix>yubikey-key.txt`, `-pin.txt` and `-puk.txt` to `<file>.reset-<UTC timestamp>.bak` (mode 0600); nothing is deleted. If the reset fails, the files are left as they were
- `--device SERIAL` naming a backup key (a serial other than the configured `<entity>_security_key_id`): every key of an entity shares these files, so they are kept as they are. The next steps are [`sca security_key init --backup --device SERIAL <entity>`](#sca-security_key-init), `upload --device SERIAL <entity> key` and `crt`, and `verify --device SERIAL <entity>`

- Prints the next steps: when the entity's private key file is on disk (kept by `sca create key`, or restored from your offline backup), `upload <entity> key` and `upload <entity> crt` put the same key and certificate back, and no new CSR or revoke is needed; otherwise a new key, CSR and approval

**Example:**
```bash
# first restore <prefix>subca-key.pem from the offline backup, mode 0600, e.g.
install -m 0600 /mnt/secret/keys/<ca>/<subca>/private/<ca>-<subca>-subca-key.pem \
  ~/.sca/keys/<ca>/<subca>/private/
sca security_key reset subca          # type the serial to confirm
sca security_key init subca
sca security_key upload subca key     # the same key, from the restored key file
sca security_key upload subca crt     # its certificate stays valid
sca security_key verify subca
# then delete the key file again (rm on macOS, which has no shred)
shred -u ~/.sca/keys/<ca>/<subca>/private/<ca>-<subca>-subca-key.pem
```
