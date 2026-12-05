**What it does:**
- `register`: needs exactly one YubiKey attached, as pamu2fcfg can't choose one. It reads `ykman fido info` first: when a FIDO2 PIN is set, pamu2fcfg may ask for it, so nothing runs when it is blocked or has one try left. Then it runs `pamu2fcfg -u USER` (the first key) or `pamu2fcfg -n` (`--backup`), with `-N` for `--pin`, and asks you to touch the key. Only pamu2fcfg's output line is read: its PIN prompt stays on the terminal, and sca never sees the PIN
- The credential is added to `~/.config/Yubico/u2f_keys` (`USER:CREDENTIAL[:CREDENTIAL...]`, one line per user), through a temporary file in the same folder: every other line stays as it was. The folder is created with mode 0700 and the file with 0600. `XDG_CONFIG_HOME` is not followed, as sudo usually drops it: sca warns when it is set elsewhere
- sca keeps `<serial> <user> <key handle start>` in `~/.sca/fido2_login/registered` for each key it registers, and refuses a key whose record still matches a credential in the mapping file. A record whose credential was removed is dropped
- `status`: the mapping file, each credential's key handle start, its options (`+presence`, `+pin`) and the serial sca recorded, how `/etc/pam.d/sudo` uses pam_u2f, and where `pam_u2f.so` and `pamu2fcfg` are
- `enable sudo` / `disable sudo`: print the change as `diff -u`, ask `apply it? [y/N]` (or `-f`), copy the file to `/etc/pam.d/sudo.sca-backup-<yyyymmddThhmmssZ>` with `cp -p`, then copy the new content over it, with sudo unless run as root. After enable then disable the file is byte for byte what it was. pam_u2f.so is looked for in `security/` under `/lib`, `/usr/lib`, `/lib64`, `/usr/lib64` and their subfolders
- Debian and Ubuntu (`@include common-auth`) and Fedora (`auth include system-auth`) are supported. Elsewhere, or on macOS, `enable` refuses and changes nothing

**Example:**
```bash
sca security_key fido2_login register            # the first key: touch it
sca security_key fido2_login register --backup   # then the backup key, alone plugged in
sca security_key fido2_login enable sudo         # shows the diff, asks, backs up
sudo -k; sudo true                               # touch the key
sca security_key fido2_login status
sca security_key fido2_login disable sudo        # back to the password only
```

See [sudo with a touch](../yubikey.md#sudo-with-a-touch).
