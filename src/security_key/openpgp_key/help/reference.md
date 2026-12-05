**What it does:**
- `create`: checks `--name`, `--email`, `--algo` and `--expire`, and refuses before making anything if a backup file already exists in `--backup-dir`
- `create` then runs `gpg --quick-generate-key "NAME <EMAIL>" <algo> cert never`, reads the fingerprint from the `KEY_CREATED` status line, and adds the subkeys with `gpg --quick-add-key <FPR> <algo> sign|encr|auth <expire>` (ed25519: `ed25519`, `cv25519`, `ed25519`; rsa4096: `rsa4096` for all three)
- `create` writes `master-and-subkeys.asc` (`--export-secret-keys`), `subkeys.asc` (`--export-secret-subkeys`), `public.asc` (`--export`) and `revoke.asc` (a copy of `openpgp-revocs.d/<FPR>.rev` in the GnuPG home), each through a temporary file with mode 600 and `mv -n`, to `~/.sca/keys/openpgp/<FPR>/` or `--backup-dir`. Folders it creates have mode 700. If a file can't be written, it names the ones that were and weren't, and leaves the key in place
- `to_card`: picks the key (`--fingerprint`, or the only one with a `[C]` master and exactly one `[S]`, `[E]` and `[A]` subkey on disk, not expired or revoked), and reads `gpg --card-status --with-colons`
- `to_card` refuses, before writing anything, when: `--device` is not the serial of the card gpg sees; there is no `--device` and `ykman list --serials` shows more than one key (or ykman is missing); an ed25519 or cv25519 subkey meets firmware before 5.2.3 (`ykman info`); a target slot is filled and there is no `--force`; the newest `master-and-subkeys-<time>.asc` in the backup folder (else `master-and-subkeys.asc`) is missing, holds another key, or lacks one of the subkeys being moved, and there is no `--no-backup-check`
- `to_card` then runs one `gpg --edit-key <FPR> --command-fd 0 --status-fd 1` session: `key N`, `keytocard` and the slot (1 signature, 2 encryption, 3 authentication) for each subkey, then `save`. Any unexpected prompt, failure or repeated secret request makes it `quit` without saving, and it reports which slots were already written. Afterwards each subkey must be a card stub (`ssb>`)
- Without `--passphrase-file` and `--admin-pin-file` sca never sees a secret: gpg's pinentry asks. With them, gpg runs with `--pinentry-mode loopback`; `create` passes the passphrase file to gpg, and `to_card` sends each secret through the `--command-fd` pipe only when gpg asks for it, never in argv, the environment of a command or `~/.sca/log`
- `to_card --from-backup` finds the backup before anything else: `--backup-dir`, else `~/.sca/keys/openpgp/<FPR>` with `--fingerprint`, else the only folder under `~/.sca/keys/openpgp/` holding one. It uses the newest `subkeys-<time>.asc` (written by `rotate`), else `subkeys.asc`, else the newest `master-and-subkeys-<time>.asc`, else `master-and-subkeys.asc`, skipping empty files. The file must hold exactly one key (the one `--fingerprint` names). It then imports it (`gpg --batch --import`, with `--pinentry-mode loopback --passphrase-file` when `--passphrase-file` is given) into a temporary `GNUPGHOME` (`mktemp -d`, mode 700, with a read-only copy of your `scdaemon.conf`), stops your scdaemon so the temporary one can reach the card, and runs the same checks and `--edit-key` session there. Its gpg-agent and scdaemon are stopped and the folder is deleted on success, on any error and on Ctrl-C. Your keyring and the backup files are never written
- `use_card` runs `gpg-connect-agent "scd serialno" /bye`, reads the card (`--device` must be its serial; without it, more than one key in `ykman list --serials` is refused), checks that the card holds keys and that they are subkeys in your keyring, then runs `gpg-connect-agent "learn --force" /bye` and prints the card serial and the `[S]`, `[E]` and `[A]` fingerprints
- `use_card --import FILE` (or `--fetch`), after the card checks: reads FILE with `gpg --show-keys --with-colons`, which imports nothing, and refuses a secret key (`sec`/`ssb`), more than one primary key, or a key that doesn't hold every key on the card as a subkey. Only then it runs `gpg --batch --import FILE` and `gpg --batch --import-ownertrust` with `<FPR>:6:` (ultimate) for that one key, checks it with `--export-ownertrust`, and learns the card as above. `--fetch` reads the URL from the card's `url` record, runs `gpg --fetch-keys <URL>` and `--export` in a temporary `GNUPGHOME` (`mktemp -d`, mode 700, deleted on success, on error and on Ctrl-C), and checks and imports that export the same way; a card without a URL is refused. Without `--import` or `--fetch`, the keyring and the trust are never changed
- `create` and `to_card` leave the touch policy alone
- `touch` refuses `fixed` and `cached-fixed` before anything else, picks the key with `ykman list --serials` (`--device` when more than one is attached), and reads the policies from `ykman --device <serial> openpgp info`. It refuses a key whose policy is already `fixed` or `cached-fixed`, or that `openpgp info` doesn't list, before asking for the admin PIN. `all` sets every key `openpgp info` lists: with ykman 5.6 and later, the keys on the card (never `att`); with older ykman, `sig`, `dec`, `aut`, and `att` from firmware 5.2
- `touch` then runs `ykman --device <serial> openpgp keys set-touch -f <key> <policy>` for each key, with the admin PIN on ykman's stdin (never `-a`), stops at the first failure so a wrong PIN costs one try, and prints the new policies read back from `openpgp info`. Without `--admin-pin-file` it asks for the PIN once, and needs a terminal to do so
- `touch --show` prints one `<key> <policy>` line per key, e.g. `sig on`
- `extend` picks the key (`--fingerprint`, or the only one in `gpg --list-secret-keys` whose master key secret is on disk, `+` in field 15) and refuses one whose master key is only a stub or on a card, or that this GNUPGHOME holds only the public key of. It refuses an existing `public-<time>.asc` before changing anything
- `extend` then runs `gpg --quick-set-expire <FPR> <expire> <SUBFPR>...` (with `--pinentry-mode loopback --passphrase-file` when `--passphrase-file` is given) with the fingerprint of every subkey that isn't revoked. It names them rather than using `'*'`, which gpg applies only to subkeys that haven't expired yet. It reads the new expiry back from gpg, checks it, and writes `gpg --armor --export <FPR>` to `public-<YYYYMMDDTHHMMSSZ>.asc` (mode 600, never overwritten) in `~/.sca/keys/openpgp/<FPR>/` or `--backup-dir`. `public.asc` and the other backup files are not changed
- `extend --show` reads `gpg --list-keys --with-colons` and prints one line per subkey, e.g. `[S] <FPR> expires 2028-12-04 (730 days left)`, `expired ... (N days ago)`, `never expires` or `revoked`. It asks for no passphrase and writes nothing
- `rotate` checks `--reason`, `--algo` and `--expire`, picks the key as `extend` does, and refuses one whose master key is only a stub or a public key, leaving the keyring and the backup folder untouched. Without `--algo` it uses the algorithm of the `[S]` subkey that isn't revoked (ed25519 or rsa4096), else the master key's, and refuses any other. It refuses an existing `master-and-subkeys-<time>.asc`, `subkeys-<time>.asc` or `public-<time>.asc` before changing anything
- `rotate` lists the subkeys that aren't revoked yet and asks before revoking them; `--yes` skips the question, and without a terminal it refuses. It then runs one `gpg --edit-key <FPR> --command-fd 0 --status-fd 1` session: `key <SUBFPR>` for each, `revkey`, the reason (`1` compromised, `2` superseded, which gpg writes as revocation reason `0x02` and `0x01`), an empty description, then `save`. Any unexpected prompt, error status or passphrase request makes it `quit` without saving. It reads the keyring back to check which subkeys are revoked
- `rotate` then adds the subkeys with `gpg --quick-add-key <FPR> <algo> sign|encr|auth <expire>`, checks that the key has exactly one new valid `[S]`, `[E]` and `[A]` subkey, and writes `master-and-subkeys-<YYYYMMDDTHHMMSSZ>.asc` (`--export-secret-keys`), `subkeys-<time>.asc` (`--export-secret-subkeys`) and `public-<time>.asc` (`--export`), mode 600 and never overwritten. The other backup files are not changed, and no new `revoke.asc` is needed, as the master key is the same. If a step fails after the keyring changed, it names what was revoked, added and written. Once a subkey was added, it says to finish by hand rather than run `rotate` again, which would revoke it; before that, running it again is safe
- No mode needs `sca config`

**Example:**
```bash
sca install --openpgp                            # gnupg, scdaemon, ykman
# on the offline machine
export GNUPGHOME="$(mktemp -d)"
sca security_key openpgp_key create --name "Alice Example" --email alice@example.com
# copy ~/.sca/keys/openpgp/<FPR>/ and $GNUPGHOME to an encrypted offline drive
sca security_key openpgp_key to_card --device 12345678
sca security_key openpgp_key touch all on       # optional, see section 4
sca security_key openpgp_key touch --show
sca security_key openpgp_key create --name "CI Test" --email ci@example.com \
  --passphrase-file pass.txt --backup-dir ./backup
sca security_key openpgp_key to_card --device 12345678 --backup-dir ./backup \
  --passphrase-file pass.txt --admin-pin-file admin-pin.txt   # unattended
# a backup YubiKey, on the offline machine (set its PINs first: openpgp_init)
sca security_key openpgp_key to_card --from-backup --device 87654321
# a new machine: import the public key, trust it, and use the card plugged in
sca security_key openpgp_key use_card --import public.asc   # or --fetch, with a URL on the card
# after swapping YubiKeys, on any machine
sca security_key openpgp_key use_card --device 87654321
# before the subkeys expire: check them anywhere, extend them offline
sca security_key openpgp_key extend --show
sca security_key openpgp_key extend --expire 2y   # then gpg --import public-<time>.asc on each machine
# a lost or stolen YubiKey, on the offline machine
sca security_key openpgp_key rotate              # --reason superseded for a planned rotation
sca security_key openpgp_key to_card --device 13572468                       # the new YubiKey
sca security_key openpgp_key to_card --from-backup --device 87654321 --force # the backup YubiKey
```

See [GPG with a YubiKey](../gpg-yubikey.md#option-b-offline-master-key-recommended) for what the commands do by hand, [touch policies](../gpg-yubikey.md#4-touch-policies), [backup YubiKey](../gpg-yubikey.md#6-backup-yubikey), [rotate or extend subkeys](../gpg-yubikey.md#rotate-or-extend-subkeys) and [lost or stolen card](../gpg-yubikey.md#lost-or-stolen-card).
