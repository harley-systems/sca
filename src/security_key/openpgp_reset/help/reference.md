**What it does:**
- Picks the YubiKey as `openpgp_init` does: `ykman list --serials`, and `--device SERIAL` when more than one is attached. Every `ykman` call names it with `--device <serial>`
- Reads what is on the card before anything changes: the fingerprints from `gpg --card-status --with-colons` (switching gpg to that card if needed), then `gpgconf --kill scdaemon` and `ykman --device <serial> openpgp info` for the touch policies and the rest. If a read fails, it shows less and goes on
- Asks for the serial to be typed. At a terminal it always asks; without one it needs `-y`, `--yes`, and otherwise stops with nothing changed
- Runs `gpgconf --kill scdaemon` and `ykman --device <serial> openpgp reset --force`, then `gpgconf --kill scdaemon` again. **This deletes every OpenPGP key on the card.** PIV, FIDO2 and OTP are not touched. No PIN is needed, asked for or logged
- Looks for a backup of the card's keys with `gpg --batch --show-keys --with-colons` on `public.asc`, `subkeys.asc` and `master-and-subkeys.asc` in each `~/.sca/keys/openpgp/<FPR>/` that holds `subkeys.asc` or `master-and-subkeys.asc`. This only reads: nothing is imported or written
- Prints the next steps: `openpgp_init`, `openpgp_key to_card --from-backup` with the backup found (or the "keys generated on the card are lost" note), `openpgp_key use_card`, and `openpgp_key touch` for each touch policy that was not `off` (`ykman openpgp keys set-touch` for `fixed` and `cached-fixed`)

**Example:**
```bash
sca security_key openpgp_reset --device 12345678     # type the serial to confirm
sca security_key openpgp_init --device 12345678 --reset-code
sca security_key openpgp_key to_card --from-backup --fingerprint <FPR> --device 12345678
sca security_key openpgp_key use_card --device 12345678
```

By hand: `ykman --device 12345678 openpgp reset`. See [GPG with a YubiKey](../gpg-yubikey.md#reset-the-openpgp-applet).
