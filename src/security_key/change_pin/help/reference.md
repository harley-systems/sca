**What it does:**
- Changes the PIV PIN of the entity's YubiKey (default entity: `user`) with `yubico-piv-tool -a change-pin`, the PINs on stdin, never on a command line
- The current PIN comes from `<prefix>yubikey-pin.txt`, or is asked for on the terminal when there is no PIN file
- The new PIN is typed twice, or read from `--new-pin-file FILE`. It must be 6 to 8 printable ASCII characters with no spaces, and differ from the current one; it is checked before the key is touched
- The PIN tries left are read first. With one or none left nothing is tried, and it points to [`sca security_key unblock_pin`](#sca-security_key-unblock_pin)
- The current PIN is tried once only. If the key refuses it, every PIN file is left as it was and the tries left are given
- Once the key has taken the new PIN, it is written to the PIN file (mode 0600). Other entities configured with the same `security_key_id` whose PIN file held the old PIN get the new PIN too; PIN files with another value are left alone and named in a warning
- `--no-pin-file`: remove the entity's PIN file instead, so the PIN is typed each time `approve`, `create crt`, `security_key verify` or `piv_ssh setup --agent` needs it. Refused for `ca` and `subca`
- `--device SERIAL`: change the PIN of a second (backup) key of the entity. Every key of an entity shares one PIN file, which then holds that key's PIN. Change the configured key first, then set the same PIN on each backup with [`sca security_key unblock_pin --device SERIAL`](#sca-security_key-unblock_pin). If a backup was changed first, a note says to set its PIN on the configured key with `sca security_key unblock_pin --keep-pin <entity>`

**Example:**
```bash
sca security_key change_pin                    # the user's PIN, typed twice
sca security_key change_pin subca              # the sub-CA's key; its PIN file is updated
sca security_key change_pin --new-pin-file new-pin.txt subca && rm new-pin.txt
sca security_key change_pin --no-pin-file user # type the user PIN each time from now on
```
