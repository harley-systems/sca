**What it does:**
- Picks the YubiKey as `openpgp_init` does: `ykman list --serials` (`--device SERIAL` when more than one is attached), and gpg's current OpenPGP card must have that serial, or be switched to it; otherwise it refuses, so another key is never touched
- Asks for the current PIN and the new value (twice), or reads them from `--current-pin-file` and `--new-pin-file`, and checks them before touching the card: the user PIN 6 to 127 characters, the admin PIN and reset code 8 to 127, each a single line; the new value must differ from the current PIN (in `--reset-code` mode, from the admin PIN), and a new user PIN `123456` or admin PIN `12345678` is refused
- Reads the PIN retry counters. With one try left or none on the PIN it needs, it stops before trying it: for the user PIN it names `sca security_key openpgp_unblock_pin --device <serial>`, for the admin PIN `sca security_key openpgp_reset --device <serial>`, which deletes the OpenPGP keys
- Changes the PIN with `gpg --change-pin` (menu 1 for the user PIN, 3 for the admin PIN, 4 for the reset code) under `--pinentry-mode loopback`, the PINs on its stdin. On a wrong current PIN it reports the tries left
- Never changes the retry counters, and prints them read back from the card

**Example:**
```bash
sca security_key openpgp_change_pin                # the user PIN
sca security_key openpgp_change_pin --admin        # the admin PIN
sca security_key openpgp_change_pin --reset-code   # the reset code, with the admin PIN
```

Unattended, with the PINs in files:
```bash
sca security_key openpgp_change_pin --device 12345678 \
  --current-pin-file current.pin --new-pin-file new.pin
```

See [GPG with a YubiKey](../gpg-yubikey.md#pins) for the manual steps.
