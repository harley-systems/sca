**Examples:**

```bash
# Set CA name, and the name shown in certificates
sca config set ca mycompany "My Company"

# Set the domain suffix: the CA's domain is name + suffix, here mycompany.com
sca config set ca domain .com

# Set current service
sca config set service webapp

# Use EC P-256 keys for services
sca config set service algo ec-p256

# Use RSA-3072 keys for services, for a client that needs RSA
sca config set service algo rsa
sca config set service bits 3072

# Ask for a touch once per 15 seconds on the sub-CA key, from its next upload
sca config set subca yubikey_touch_policy cached
```
