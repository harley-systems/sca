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
- If `<entity>_security_key_id` is empty, records the serial of the key it
  initialised there (the `--device` serial, if given) once init has succeeded

**Important:** Save the generated credentials! You'll need the PUK if you forget your PIN.
