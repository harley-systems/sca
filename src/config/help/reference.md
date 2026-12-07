### Configuration Keys

| Key | Description | Example |
|-----|-------------|---------|
| `ca` | CA name (organization) | `mycompany` |
| `subca` | Sub-CA name (administrator) | `admin` |
| `service` | Current service name | `gitlab` |
| `host` | Current host name | `server1` |
| `user` | Current user name | `john` |
| `domain` | Domain suffix (CA domain is name + suffix); must start with `.`, or be empty | `.com` |

**Additional keys:**

| Key | Description | Default |
|-----|-------------|---------|
| `ca_bits` | CA key size | `2048` |
| `subca_bits` | Sub-CA key size | `2048` |
| `service_bits` | Service key size | `2048` |
| `host_bits` | Host key size | `2048` |
| `user_bits` | User key size | `2048` |
| `ca_algo` | CA key algorithm: `rsa`, `ec-p256`, `ec-p384`, `ed25519`, `ml-dsa-44`, `ml-dsa-65` or `ml-dsa-87` | `ec-p384` |
| `subca_algo` | Sub-CA key algorithm (same values) | `ec-p384` |
| `service_algo` | Service key algorithm (same values) | `ec-p256` |
| `host_algo` | Host key algorithm (same values) | `ec-p256` |
| `user_algo` | User key algorithm (same values) | `ec-p256` |

`*_bits` applies to `rsa` keys only; use `rsa` with `bits` `3072` if a client needs RSA. See [Key Algorithm](../configuration.md#key-algorithm) for what each algorithm can be used with.

See the [Configuration Reference](../configuration.md) for the configuration files.
