Each call uploads one document, so uploading both the certificate and the private key takes two calls.

The target slot is derived from the entity's `pkcs11_id` setting (e.g. `02` → slot 9c for the sub-CA default, `05` → slot 82 for the CA default). See [PIV Slots](../yubikey.md#piv-slots).

`sca create key` already uploads a new key, and `sca approve` (through `sca create crt`) uploads the certificate when the entity's key is attached. Run `upload` by hand for a certificate signed on another machine, or with `--force` to replace what a slot holds.

**Example:**
```bash
# Upload a sub-CA certificate signed on the root CA machine
sca security_key upload subca crt
# Re-upload the sub-CA key, replacing the one in the slot
sca security_key upload --force subca key
```

After upload, back up the private key on disk offline, then securely delete it - all signing operations will use the YubiKey.
