**Examples:**

```bash
# Create a new service private key
sca create key service

# Create the key in PKCS#1 format (BEGIN RSA PRIVATE KEY), e.g. for StrongSwan on OpenWRT
sca create key --format pkcs1 service

# Create an Ed25519 key for the root CA (kept in software)
sca config set ca use_security_key false
sca config set ca algo ed25519
sca create key ca
```
