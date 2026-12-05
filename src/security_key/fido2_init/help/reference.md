**What it does:**
- Picks the YubiKey with `ykman list --serials` (`--device SERIAL` when more than one is attached). A key without a serial (Security Key series) is used when it is the only one plugged in
- Reads `ykman fido info`: whether a FIDO2 PIN is set, the tries left and the minimum PIN length
- With a PIN set and no `--change`: says so and exits 0, without asking for a PIN or reading `--new-pin-file`
- Asks for the new PIN twice, or reads it from `--new-pin-file`, and with `--change` the current one once (or `--current-pin-file`). It checks them before the key sees them: one line, at least the key's minimum length (4 by default), at most 63 bytes, and the new PIN not the current one
- With `--change`, nothing is tried when the PIN is blocked or has one try left, or when the key must be unplugged after 3 wrong tries in a row
- Runs `ykman fido access change-pin` with the PINs on its stdin, never on its command line. A wrong current PIN is reported with the tries left
- sca stores no FIDO2 PIN: 8 wrong tries block FIDO2, and only `sca security_key fido2_reset` unblocks it, which deletes every passkey and resident SSH key on the key

**Example:**
```bash
sca install --fido2                          # ykman, libfido2, OpenSSH
sca security_key fido2_init                  # asks for the new PIN twice
sca security_key fido2_init --change         # later: the current PIN, then a new one
sca security_key fido2_ssh create            # a resident, verify-required SSH key
```

Unattended, with the PIN in a file:
```bash
sca security_key fido2_init --device 12345678 --new-pin-file fido2.pin
```

See [YubiKey Setup](../yubikey.md#fido2-and-passkeys) for passkeys, and listing or deleting them.
