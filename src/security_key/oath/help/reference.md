**What it does:**
- `add`: reads a base32 secret or an `otpauth://totp/` URI (from the terminal, hidden, or `--secret-file`), checks it, and runs `ykman oath accounts add -o TOTP` with the secret on stdin. A URI's label, `issuer`, `algorithm` (SHA1, SHA256, SHA512), `digits` (6, 7, 8) and `period` are used; `NAME` and `--issuer` override them. HOTP URIs are refused
- `add --backup-device`: writes the account to the `--device` key, then to the backup key, and compares their codes (once more in the next period if they differ)
- `add` refuses an account that already exists on either key unless `-f` is given, and refuses a `[ISSUER:]NAME` longer than the 64 bytes a YubiKey allows
- `list`: `ykman oath accounts list`; `code`: `ykman oath accounts code`, or one account's code; `delete`: `ykman oath accounts delete` after confirmation (`-f` without a terminal)
- `code NAME` and `delete NAME` act only on an account named exactly `NAME`, even when another name contains it
- An account with a period other than 30 s is stored and listed as `PERIOD/[ISSUER:]NAME` (e.g. `60/GitHub:alice`). `code` and `delete` take either form; `add` refuses an existing account by that stored name
- The secret and the URI reach ykman on stdin only: never on a command line, in `~/.sca/log` (even with `-d`) or in the output. No mode needs `sca config`
- An OATH password is left to ykman, which asks on the terminal; without a terminal sca refuses

**Example:**
```bash
sca install --yubikey-support
# paste the otpauth:// URI or the base32 secret when asked
sca security_key oath add --device 12345678 --backup-device 87654321 \
  --issuer GitHub alice
sca security_key oath list --device 12345678
sca security_key oath code --device 87654321 GitHub:alice
sca security_key oath delete --device 12345678 GitHub:alice
```

See [TOTP codes](../yubikey.md#totp-codes).
