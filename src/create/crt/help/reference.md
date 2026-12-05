**Example:**

```bash
# Sign the service CSR directly (sca approve service already does this, with the export)
sca create crt service
```

If the entity's own key is on a security key (`use_security_key true`), the new certificate is uploaded into the entity's slot only when the key with the entity's `security_key_id` is attached; sca checks once and never waits for it. A self-signed certificate goes to the key that signed it (`--device`, if given). Otherwise, as when the sub-CA holder signs a user's request and the user keeps their YubiKey, the certificate is written to the file only, and sca prints a note on stderr:

```
note: user's security key (serial 12345678) is not attached, so the certificate was not uploaded. on the machine with that key, run: sca security_key upload user crt
```
