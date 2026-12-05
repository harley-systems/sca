**What it does:**
- Generates a new random management key, PIN and PUK, and sets them on the key
  (replacing the factory defaults, or the current values with `--roll-keys`)
- Stores them in `~/.sca/keys/<ca>/<subca>/private/` (created if missing,
  mode 0700) as `<prefix>yubikey-{key,pin,puk}.txt`, mode 0600. With
  `--roll-keys` the previous files are kept as `*.bak`
- If any of the files already exists (and `--roll-keys` is not given), stops
  before the key is touched and names the files. If they are all empty
  (leftovers from an older sca), delete them and run init again. If they hold
  values the key still has, roll them with `--roll-keys`. If the key was reset
  or replaced, run `sca security_key reset <entity>` (it erases the PIV keys and
  moves the files aside), or move the files aside by hand, then run init again
- If setting a value fails, the files still match what is on the key: when
  nothing changed they are left as they were; when only part changed, they
  record the new values for what changed, and the error says which ones
- Every key of an entity shares one PIN, PUK and management key file.
  `--roll-keys --device SERIAL` with a serial other than the configured
  `<entity>_security_key_id` is refused before the key is touched: roll the
  configured key, then give the backup the same values: reset its PIV
  application (`ykman --device SERIAL piv reset`), run
  `sca security_key init --backup --device SERIAL <entity>`, and upload the
  key and certificate to it again (see docs/yubikey.md, Multiple YubiKeys)
- `--roll-keys` checks first that all three files hold a value and that the
  management key is 48 hex characters, and names any file that does not
- If `<entity>_security_key_id` is empty, records the serial of the key it
  initialised there (the `--device` serial, if given) once init has succeeded

**Backup key (`--backup --device SERIAL`):**
- Sets the management key, PIN and PUK from the entity's existing files on a
  second YubiKey, so one set of files serves both keys. Nothing is generated,
  and no file is written, moved or changed; `security_key_id` stays as it is
- Stops before the key is touched if `--device` is missing or names the
  entity's configured `security_key_id`, or if any of the three files is
  missing, empty or malformed (the error names the file, never its value)
- Needs `ykman`: it checks that the backup key still has its factory PIN, PUK
  and management key without spending a retry (firmware 5.3 or later; older
  keys are refused). If not, reset the key's PIV application with
  `sca security_key reset --device SERIAL <entity>`, which keeps the entity's
  files for a backup key, and run it again. With no
  `<entity>_security_key_id` configured, reset would move the files aside: use
  `ykman --device SERIAL piv reset` then
- If a step fails after an earlier one worked, the error says what is on the
  backup key now; reset it as above to start over
- Then put the entity's key and certificate on it and check it signs (restore
  the key file from the offline backup first if you deleted it, and delete it
  again afterwards)

**Example:**
```bash
sca security_key init subca                              # the sub-CA's own key
sca security_key init --backup --device 23456789 subca   # its backup key
sca security_key upload --device 23456789 subca key
sca security_key upload --device 23456789 subca crt
sca security_key verify --device 23456789 subca
```

**Important:** Save the generated credentials! You'll need the PUK if you forget your PIN.
