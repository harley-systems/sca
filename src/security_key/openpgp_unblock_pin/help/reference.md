**What it does:**
- Picks the YubiKey as `openpgp_init` does: `ykman list --serials` (`--device SERIAL` when more than one is attached), and gpg's current OpenPGP card must have that serial, or be switched to it; otherwise it refuses, so another key is never touched
- Asks for the admin PIN, or the reset code with `--reset-code`, and the new user PIN (twice), or reads them from the `--*-file` options, and checks them before touching the card: the admin PIN and reset code 8 to 127 characters, the new user PIN 6 to 127 and not `123456`, each a single line
- Reads the PIN retry counters. With no admin PIN (or reset code) tries left, it stops and names `sca security_key openpgp_reset --device <serial>`, which deletes the OpenPGP keys. If the user PIN isn't blocked, or the admin PIN has one try left, it asks before going on; `--yes` skips the question, and without a terminal it stops unless `--yes` is given
- Unblocks with `gpg --change-pin` (menu 2, the admin PIN) or `gpg --card-edit` (`unblock`, the reset code) under `--pinentry-mode loopback`, the PINs on its stdin
- Prints the retry counters read back from the card. The YubiKey puts the user PIN counter back to 3 when it is unblocked; the command says so when that is lower than the others

**Example:**
```bash
sca security_key openpgp_unblock_pin                # asks for the admin PIN and a new user PIN
sca security_key openpgp_unblock_pin --reset-code   # with the reset code instead
gpg --card-status                                   # "PIN retry counter : 3 5 5"
```

Unattended, with the PINs in files:
```bash
sca security_key openpgp_unblock_pin --device 12345678 \
  --admin-pin-file admin.pin --user-pin-file user.pin
```

See [GPG with a YubiKey](../gpg-yubikey.md#blocked-user-pin) for the manual steps.
