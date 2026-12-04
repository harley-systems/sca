**What it does:**
- Picks the key as `init` does (`--device`, else `<entity>_security_key_id`, else the only key attached), and runs `ykman --device <serial> piv reset --force` on it. This works whatever the state of the PIN and PUK, unlike `yubico-piv-tool -a reset`, which needs both blocked
- **Destroys every PIV key and certificate on that YubiKey**, including other entities' keys on it; those configured with the same serial are listed first. OpenPGP, FIDO2 and OTP are not touched
- Shows the serial and `ykman piv info`, then asks for the serial to be typed. At a terminal it always asks; without one it needs `-y`, `--yes`, and otherwise stops with nothing changed
- Renames the entity's `<prefix>yubikey-key.txt`, `-pin.txt` and `-puk.txt` to `<file>.reset-<UTC timestamp>.bak` (mode 0600); nothing is deleted. If the reset fails, the files are left as they were

**Example:**
```bash
sca security_key reset subca          # type the serial to confirm
sca security_key init subca
sca create key subca
sca create csr subca                  # on the root CA: sca revoke subca (the old
                                      # certificate), then approve --force the new csr
```
