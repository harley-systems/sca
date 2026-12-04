Each call uploads one document, so uploading both the certificate and the private key takes two calls.

The target slot is derived from the entity's `pkcs11_id` setting (e.g. `02` → slot 9c for the sub-CA default, `05` → slot 82 for the CA default). See [PIV Slots](../yubikey.md#piv-slots).

**Example:**
```bash
# Upload the sub-CA private key, then its certificate, to the YubiKey
sca security_key upload subca key
sca security_key upload subca crt
```

The key goes first: a certificate goes only into a slot that holds its key. `sca create key` and `sca approve` already upload both for an entity with `use_security_key` set, so these calls are for a key made elsewhere, or a second (backup) YubiKey (`--device SERIAL`).

After upload, the private key on disk can be securely deleted - all signing operations will use the YubiKey.
