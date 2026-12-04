**Examples:**

```bash
# Create a new service private key
sca create key service

# Create an RSA key in PKCS#1 format (BEGIN RSA PRIVATE KEY), e.g. for StrongSwan
# on OpenWRT. pkcs1 is RSA-only, and new configs default to EC keys
sca config set service algo rsa
sca config set service bits 3072
sca create key --format pkcs1 service

# Create an Ed25519 key for the root CA (kept in software)
sca config set ca use_security_key false
sca config set ca algo ed25519
sca create key ca
```
