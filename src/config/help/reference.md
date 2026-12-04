### Configuration Keys

| Key | Description | Example |
|-----|-------------|---------|
| `ca` | CA name (organization) | `mycompany` |
| `subca` | Sub-CA name (administrator) | `admin` |
| `service` | Current service name | `gitlab` |
| `host` | Current host name | `server1` |
| `user` | Current user name | `john` |
| `domain` | Domain suffix | `.mycompany.com` |

**Additional keys:**

| Key | Description | Default |
|-----|-------------|---------|
| `ca_bits` | CA key size | `4096` |
| `subca_bits` | Sub-CA key size | `4096` |
| `service_bits` | Service key size | `2048` |
| `host_bits` | Host key size | `2048` |
| `user_bits` | User key size | `2048` |
| `ca_algo` | CA key algorithm: `rsa`, `ec-p256`, `ec-p384`, `ed25519`, `ml-dsa-44`, `ml-dsa-65` or `ml-dsa-87` | `rsa` |
| `subca_algo` | Sub-CA key algorithm (same values) | `rsa` |
| `service_algo` | Service key algorithm (same values) | `rsa` |
| `host_algo` | Host key algorithm (same values) | `rsa` |
| `user_algo` | User key algorithm (same values) | `rsa` |

`*_bits` applies to `rsa` keys only. See [Key Algorithm](../configuration.md#key-algorithm) for what each algorithm can be used with.

See the [Configuration Reference](../configuration.md) for the configuration files.
