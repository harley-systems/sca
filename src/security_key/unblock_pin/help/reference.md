**What it does:**
- Reads the PUK from `<prefix>yubikey-puk.txt` and runs `yubico-piv-tool -a unblock-pin` on the entity's key
- By default sets a new random PIN and, once the key has taken it, writes it to `<prefix>yubikey-pin.txt` (mode 0600)
- `-k`, `--keep-pin`: set the PIN already in the PIN file again; the file is not changed
- Every key of an entity shares one PIN file. `--device SERIAL` with a serial other than the configured `<entity>_security_key_id` (a backup key) always works as `--keep-pin`, so the backup gets the same PIN as the configured key
- The PUK is tried once only. If the PUK file is missing, or the key refuses the PUK, it stops with the PIN file unchanged and says how many PUK retries remain. A blocked PUK leaves only a PIV reset with [`sca security_key reset`](#sca-security_key-reset), which destroys the keys on it

**Example:**
```bash
sca security_key verify subca         # FAILED ... PIN error (wrong PIN or PIN blocked)
sca security_key unblock_pin subca
sca security_key verify subca         # SUCCESS
```
