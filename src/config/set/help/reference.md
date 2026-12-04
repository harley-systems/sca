**Examples:**

```bash
# Set CA name
sca config set ca mycompany

# Set domain
sca config set domain .mycompany.com

# Set current service
sca config set service webapp

# Use EC P-256 keys for services
sca config set service algo ec-p256

# Use RSA-3072 keys for services, for a client that needs RSA
sca config set service algo rsa
sca config set service bits 3072
```
