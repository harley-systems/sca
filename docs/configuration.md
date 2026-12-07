# Configuration Reference

[← Back to README](../README.md)

Detailed reference for SCA configuration files, directory structure, and customization options.

## Directory Structure

SCA stores all configuration and data in `~/.sca/`:

```
~/.sca/
├── config/                      # Configuration files
│   ├── sca.config               # Main configuration
│   ├── conventions.sh           # Naming conventions
│   └── openssl_template.ini     # OpenSSL config template
│
├── keys/                        # Certificates and keys
│   └── <ca>/                    # CA name (e.g., "mycompany")
│       ├── <ca>-ca-key.pem      # Root CA private key
│       ├── <ca>-ca-crt.pem      # Root CA certificate
│       └── <subca>/             # Sub-CA name (e.g., "admin")
│           ├── <subca>-subca-key.pem
│           ├── <subca>-subca-crt.pem
│           └── <service>/       # Service certificates
│               ├── <service>-key.pem
│               ├── <service>-crt.pem
│               └── <service>-csr.pem
│
├── transfer/                    # Export/import staging area
├── downloads/                   # Downloaded files (ISO images)
├── log                          # Operation log file (mode 0600, see note below)
└── demo/                        # Demo CA (if created)
```

The log is created with mode `0600`, and secrets are redacted before they are written. A log written by an older version may still contain the YubiKey PIN or management key in cleartext. Run `sca scrub_log` to redact them, and don't share the log unredacted.

## Configuration File (sca.config)

The main configuration file is a bash script that exports default values.

### Location

```
~/.sca/config/sca.config
```

### Format

```bash
#################################################
# settings

# Verbosity level: none, v (verbose), vv (debug)
export verbosity_default=

# Organization/CA name
export name_default=mycompany

# Capitalized name (for certificate subjects)
export caps_name_default=MyCompany

# Domain suffix: the CA domain is name + suffix (mycompany.com)
export domain_default=.com

# RSA key sizes (bits), used only when *_algo is rsa
export ca_bits_default=2048
export subca_bits_default=2048
export service_bits_default=2048
export host_bits_default=2048
export user_bits_default=2048

# Key algorithms (see Key Algorithm below)
export ca_algo_default=ec-p384
export subca_algo_default=ec-p384
export service_algo_default=ec-p256
export host_algo_default=ec-p256
export user_algo_default=ec-p256

# Current entity names
export subca_default=admin
export service_default=webapp
export host_default=server1
export user_default=john

# User certificate details
export user_name_default=
export user_surname_default=
export user_given_name_default=
export user_initials_default=

#################################################
# folder settings

export demo_folder_default=~/.sca/demo/
export key_folder_default=~/.sca/keys/
export transfer_folder_default=~/.sca/transfer/
export sca_folder_default=~/bin/
export sca_conf_folder_default=~/.sca/config/
```

### Placeholder Identity

`sca config create` writes a placeholder identity: the CA `example` (`Example
Org`, domain `.com`), the sub-CA `example-subca` and the user `example-user`,
each named `Example` with initials `X.X.`. `sca create csr` and `sca request`
refuse to issue a certificate in the name of a placeholder, and say which
command sets it, so set your own first:

```bash
sca config set ca mycompany "My Company"
sca config set subca admin "Jane Doe" Doe Jane J.D.
sca config set user alice "Alice Smith" Smith Alice A.S.
```

A configuration that already holds other values is not affected.

### Modifying Configuration

Use `sca config set` to modify values:

```bash
sca config set ca mycompany "My Company"
sca config set ca domain .com
sca config set subca admin "Jane Doe" Doe Jane J.D.
```

`domain` is a suffix appended to the CA name, so it must start with `.` (or be
empty, for a CA whose name is already its domain). `sca config set ca domain
mycompany.com` is refused with a hint, since it would make the CA domain
`mycompanymycompany.com`. Setting the CA name or domain prints the result:

```
ca domain: mycompany.com (name 'mycompany' + suffix '.com')
```

Or edit the file directly:

```bash
vi ~/.sca/config/sca.config
```

### Library Paths

Signing with a YubiKey needs three libraries, each with a setting in
`sca.config`:

| Setting | Library | Package (Debian/Ubuntu) |
|---------|---------|-------------------------|
| `pkcs11_engine` | `engines-3/pkcs11.so` | `libengine-pkcs11-openssl` |
| `opensc_pkcs11_module` | `opensc-pkcs11.so` | `opensc` |
| `ykcs11_module` | `libykcs11.so` | `ykcs11` (yubico-piv-tool) |

`sca config create` writes their defaults (`pkcs11_engine_default` and so on)
when it creates `sca.config`. For each library it searches, in order:

1. `/usr/lib/<triplet>`, where the triplet comes from `uname -m`:
   `x86_64` → `x86_64-linux-gnu`, `aarch64`/`arm64` → `aarch64-linux-gnu`,
   `armv7l`/`armv6l` → `arm-linux-gnueabihf`, anything else → `<machine>-linux-gnu`
2. `/usr/lib64`, `/usr/lib`, `/usr/local/lib`
3. `/opt/homebrew/lib`, `~/.nix-profile/lib`, `/run/current-system/sw/lib`

The first file found is written, including versioned names such as
`libykcs11.so.2` and, on macOS, `.dylib`. If a library isn't installed yet, the
path in `/usr/lib/<triplet>/` is written, so on x86_64 Ubuntu the defaults are
`/usr/lib/x86_64-linux-gnu/...`.

To use a library somewhere else, set it in `sca.config`; an explicit setting
wins over the default:

```bash
export opensc_pkcs11_module=/opt/opensc/lib/opensc-pkcs11.so
```

An existing `sca.config` is never rewritten, so one created by an older sca on
an arm64 host may still hold x86_64 paths. Signing then stops with
`opensc PKCS#11 module not found at '<path>'` and names the setting to fix. Set
the path as above, or run `sca config create --recreate all` (it backs up the old
files) to write the defaults for this host.

## Key Algorithm

Each entity's key algorithm is its `<entity>_algo` setting (`ca_algo`,
`subca_algo`, `service_algo`, `host_algo`, `user_algo`), set with
`sca config set <entity> algo <value>`. A new config uses `ec-p384` for the
CA and sub-CA and `ec-p256` for services, hosts and users.

| `*_algo` | Key | Generated with |
|----------|-----|----------------|
| `rsa` | RSA, `<entity>_bits` bits | `openssl genrsa` |
| `ec-p256`, `ec-p384` (default) | EC on NIST P-256 / P-384 | `openssl genpkey -algorithm EC` |
| `ed25519` | Ed25519 | `openssl genpkey -algorithm ED25519` |
| `ml-dsa-44`, `ml-dsa-65`, `ml-dsa-87` | ML-DSA (FIPS 204), post-quantum | `openssl genpkey -algorithm ML-DSA-..`, OpenSSL 3.5 or newer |

Values are case-insensitive. A bare `ec` is refused: name the curve.

Rules sca enforces before it creates anything:

- **`*_bits` is for `rsa` only.** The other algorithms have a fixed size, so
  `sca create key` ignores `<entity>_bits` for them. It warns about that only
  when `<entity>_bits` was changed from the shipped 2048, so the defaults don't
  warn. `sca config set <entity> bits` accepts a whole number from 2048 to
  16384 and refuses anything else.
- **`--format pkcs1` is for `rsa` only.** PKCS#1 is an RSA format; other keys
  are written as PKCS#8.
- **A YubiKey holds only `rsa`, `ec-p256` and `ec-p384`.** sca stores
  hardware-backed keys in YubiKey PIV, which has no other key type. With
  `<entity>_use_security_key` set to `true`, both `sca config set` and
  `sca create key` refuse any other algorithm.
- **ML-DSA needs OpenSSL 3.5 or newer.** On an older OpenSSL, choosing it
  fails with a message naming the version found.

### Why EC is the default

sca used to default every entity to RSA-2048. RSA-2048 gives about
112-bit security, which NIST SP 800-57 Part 1 allows only through 2030, and a
root CA made today is meant to outlive that. A new config therefore uses:

- **`ec-p384`** (192-bit) for the CA and sub-CA, the long-lived keys that sign
  everything beneath them.
- **`ec-p256`** (128-bit) for services, hosts and users: accepted by every TLS
  client, small and fast.

Both fit on a YubiKey (PIV). Ed25519 isn't the default because some TLS
stacks still reject Ed25519 server certificates and YubiKey PIV holds it only
from firmware 5.7.

**Existing configs keep their algorithm.** Only `sca config create` (or
`--recreate`) writes the new defaults. A config written by an older sca has no
`*_algo_default` line, and an empty `*_algo` means `rsa`, so its keys stay RSA
at the saved `*_bits`. Existing keys are not touched.

**If a client needs RSA,** use RSA-3072 (128-bit), not RSA-2048:

```bash
sca config set service algo rsa
sca config set service bits 3072
```

`--format pkcs1` (for example for StrongSwan on OpenWRT) needs `rsa`, so with
the defaults it now fails until the entity is set to `rsa` as above.

### Post-quantum signatures

| Path | Post-quantum status |
|------|---------------------|
| Software keys (OpenSSL) | **Available.** OpenSSL 3.5 issues ML-DSA-44/65/87 certificates; set `<entity>_algo` to `ml-dsa-65` (for example) with `use_security_key` false. |
| Hardware keys (YubiKey PIV) | **Not available.** ML-DSA on PIV exists only in Yubico's PQC beta on next-generation hardware. YubiKey 5 keys will never hold ML-DSA keys. |
| SSH keys | **Not applicable.** OpenSSH has no post-quantum signature key type, so sca writes no `.pub.ssh` file for an ML-DSA key. OpenSSH's post-quantum support is key exchange only, which needs no key from sca. |

- **ML-KEM doesn't apply to sca.** ML-KEM is for encryption and key exchange.
  sca only signs, so its post-quantum counterpart is ML-DSA.
- **Post-quantum keys are opt-in, on purpose.** They aren't the default,
  because YubiKey PIV can't hold them.
- **ML-DSA artifacts are larger:** an ML-DSA-65 key is about 5.6 KB and its
  certificate about 7.5 KB, against 1.7 KB and 1.1 KB for RSA-2048. This
  matters for p12 bundles and the appliance image.

## YubiKey PIN and touch policy

For an entity whose key is on a YubiKey, `<entity>_yubikey_pin_policy` and
`<entity>_yubikey_touch_policy` (`ca_`, `subca_`, `service_`, `host_`,
`user_`) set when its PIV slot asks for the PIN and for a touch. Set them with
`sca config set <entity> yubikey_pin_policy <value>` and
`sca config set <entity> yubikey_touch_policy <value>`.

| Entity | `yubikey_pin_policy` | `yubikey_touch_policy` |
|--------|----------------------|------------------------|
| `ca` | `always` | `always` |
| `subca` | `once` | `always` |
| `user` | `never` | `always` |
| `host`, `service` | `never` | `never` |

| Setting | Values |
|---------|--------|
| `yubikey_pin_policy` | `never`, `once` (once per session), `always` (every operation) |
| `yubikey_touch_policy` | `never`, `always` (every operation), `cached` (once per 15 seconds) |

`sca config set` refuses any other value (they are case-sensitive), and leaves
the config file as it was.

The policies are written into the slot when the key is uploaded
(`sca create key`, or `sca security_key upload <entity> key`), so a new value
takes effect only at the next upload. See
[Enable Touch Policy](yubikey.md#enable-touch-policy).

## Naming Conventions (conventions.sh)

Controls how file paths are constructed from entity names.

### Location

```
~/.sca/config/conventions.sh
```

### Key Variables

```bash
# CA certificate path pattern
ca_crt_file=${key_folder}${name}/${name}-ca-crt.pem

# Sub-CA certificate path pattern
subca_crt_file=${key_folder}${name}/${subca}/${subca}-subca-crt.pem

# Service certificate path pattern
service_crt_file=${key_folder}${name}/${subca}/${service}/${service}-crt.pem
```

## OpenSSL Template (openssl_template.ini)

The OpenSSL configuration template used for all certificate operations.

### Location

```
~/.sca/config/openssl_template.ini
```

### Sections

| Section | Purpose |
|---------|---------|
| `[ca]` | CA configuration |
| `[req]` | Certificate request defaults |
| `[ca_ext]` | Root CA certificate extensions |
| `[subca_ext]` | Sub-CA certificate extensions |
| `[service_with_san_ext]` | Service certificate extensions |
| `[host_with_san_ext]` | Host certificate extensions |
| `[user_ext]` | User certificate extensions |

### Customization Examples

#### Change Default Key Size

Edit the `default_bits` in the `[req]` section:

```ini
[req]
default_bits            = 4096
```

#### Add Custom Extensions

Add to the appropriate extension section:

```ini
[service_with_san_ext]
# ... existing extensions ...
# Add custom OID
1.2.3.4.5.6.7.8.9 = ASN1:UTF8String:Custom Value
```

#### Modify Subject Fields

The subjects come from the `ca_dn`, `subca_dn`, `host_dn`, `service_dn` and
`user_dn` sections: organisation (`caps_name`), `OU = IT`, a common name and
an e-mail address in the CA's domain. They have no country, state or city. To
add them, add the same values to every `*_dn` section of each machine's
template, for example:

```ini
[ ca_dn ]
countryName                     = US
stateOrProvinceName             = California
localityName                    = San Francisco
```

A root CA whose template was written by an older sca has `countryName =
match` in `[policy_c_o_match]`, and holds a country (`IL`) in its own
certificate: it refuses a request without the same country. Add that
`countryName` to the requester's `*_dn` sections, or set the root's
`countryName` in `[policy_c_o_match]` to `optional`.

For prompted fields, adjust the `[req_distinguished_name]` section:

```ini
[req_distinguished_name]
countryName             = Country Name (2 letter code)
countryName_default     = US
stateOrProvinceName     = State
stateOrProvinceName_default = California
localityName            = City
localityName_default    = San Francisco
organizationName        = Organization
organizationName_default = My Company Inc
```

#### Change Certificate Validity

User, host and service certificates are valid for 820 days by default. Apple
devices refuse a TLS server certificate valid for more than 825 days, also
when it comes from a root you added yourself, so keep HTTPS certificates at or
under 825 days.

To change the default, set `crt_validity_days_default` in
`~/.sca/config/sca.config`:

```bash
export crt_validity_days_default=398
```

`crt_validity_days` set in the environment wins over it, and `--days` on `sca
approve`, `sca create crt` or `sca create crt_pub_ssh` wins over both:

```bash
sca approve --force --days 90 service
```

sca passes this value to OpenSSL for every user, host and service
certificate, whether the sub-CA or the root signs it (`--sign-by ca`).
`default_days` under `[ subca ]` in `~/.sca/config/openssl_template.ini` does
not decide it any more.

The root's own certificate and the sub-CA certificate it signs take
`default_days` under `[ ca ]` in `~/.sca/config/openssl_template.ini` (3650
days). `crt_validity_days` does not apply to them; `--days` does. After
editing the template, run `sca config create all` to regenerate the per-entity
`*.ini` files from it.

**Upgrading from an older sca:** user, host and service certificates used to
take `default_days` under `[ subca ]` (3650 days). Your `sca.config` and
`openssl_template.ini` don't need any change: sca now passes 820 days itself.
If you had changed `[ subca ] default_days` to choose the validity, set
`crt_validity_days_default` in `sca.config` instead. Existing certificates
keep their validity until you renew them (`sca approve --force`).

#### Name Constraints

The root and the sub-CA certificates carry name constraints (`[ ca_nc ]` and
`[ subca_nc ]`): the certificates below them may only hold email addresses
and DNS names in the CA's domain (`full_domain`) and the local domain
(`local_domain`), and any IP address. sca doesn't constrain URI names:
strongSwan 6 and later refuse every certificate under a CA whose name
constraints hold a URI (`ID_DER_ASN1_GN_URI NameConstraint not supported`),
whatever names that certificate holds.

**Upgrading from an older sca:** CA certificates made by an older sca have
four `permitted;URI.*` name constraints, and strongSwan 6 refuses every
certificate under them. `sca config create` keeps your
`openssl_template.ini`, so nothing changes on its own. To fix an existing CA:

1. Delete or comment out the `permitted;URI.*` lines in `[ ca_nc ]` and
   `[ subca_nc ]` of `~/.sca/config/openssl_template.ini`.
2. Run `sca config create all` (without `--recreate`) to regenerate the
   per-entity `*.ini` files from it.
3. On the root CA's offline machine, issue the root certificate again from its
   existing key: `sca create crt --force ca`.
4. Issue the sub-CA certificate again: `sca approve --force subca`.
5. Put the new root and sub-CA certificates into every trust store (strongSwan's
   `cacerts`, browsers, operating systems). A verifier that still holds the old
   CA certificates keeps refusing.

The sub-CA certificate has to be issued again too: it names its issuer by the
root's serial number (`authorityKeyIdentifier = keyid:always, issuer:always`
in `[ subca_with_san_ext ]`), and the new root certificate gets a new serial,
so OpenSSL no longer accepts it as the sub-CA's issuer (`unable to get local
issuer certificate`). User, host and service certificates can stay: they
don't name their issuer's serial, and the keys don't change.

## Environment Variables

SCA respects these environment variables:

| Variable | Description |
|----------|-------------|
| `SCA_CONFIG_FILE` | Override config file location |
| `SCA_KEY_FOLDER` | Override keys folder location |
| `SCA_LOG_FILE` | Override log file location |

## Certificate Extensions

### Root CA Extensions

```ini
[ca_ext]
basicConstraints        = critical, CA:true
keyUsage               = critical, digitalSignature, cRLSign, keyCertSign
subjectKeyIdentifier   = hash
authorityKeyIdentifier = keyid:always, issuer:always
```

### Sub-CA Extensions

```ini
[subca_ext]
basicConstraints        = critical, CA:true, pathlen:1
keyUsage               = critical, digitalSignature, cRLSign, keyCertSign
extendedKeyUsage       = serverAuth, clientAuth
```

### Service Certificate Extensions

A service certificate is for both sides of TLS: it serves calls and, for
[service-to-service mutual TLS](procedures.md#service-to-service-mutual-tls),
makes them.

```ini
[service_with_san_ext]
basicConstraints        = CA:FALSE
nsCertType             = server, client
keyUsage               = critical, digitalSignature, keyEncipherment
extendedKeyUsage       = serverAuth, clientAuth
```

### Host Certificate Extensions

A host certificate is for the server side of TLS only.

```ini
[host_with_san_ext]
basicConstraints        = CA:FALSE
nsCertType             = server
keyUsage               = critical, digitalSignature, keyEncipherment
extendedKeyUsage       = serverAuth
```

### User Certificate Extensions

```ini
[user_ext]
basicConstraints        = CA:FALSE
keyUsage               = critical, digitalSignature, keyEncipherment
extendedKeyUsage       = clientAuth, emailProtection
```

A user certificate's CRL distribution point is the sub-CA's CRL, the same one
host and service certificates carry.

**Upgrading from an older sca:** user certificates used to carry the words
`ca_crl_uris` and `subca_crl_uris` as CRL distribution points instead of an
address, so a verifier that fetches the CRL named in the certificate could not
see a revoked user. `sca config create all` keeps your existing
`~/.sca/config/openssl_template.ini`, so fix it yourself: under
`[ user_with_san_ext ]`, change `crlDistributionPoints = @subca_crls` to
`crlDistributionPoints = @subca_crl_uris`, then run `sca config create all` to
regenerate the per-entity `*.ini` files. Don't use `--recreate` for this: it
also resets `sca.config` and `sca.conventions` to the defaults. Then sign each
user certificate again with `sca approve --force user <name>`, and check it:

```bash
openssl x509 -noout -ext crlDistributionPoints \
  -in ~/.sca/keys/<ca>/<subca>/users/<name>/<ca>-<subca>-<name>-crt.pem
```

It should show one `URI:http://crl.…/<ca>-<subca>-subca-crl.pem`.

## Backup and Restore

### Backup Configuration

```bash
tar -czf sca-config-backup.tar.gz ~/.sca/config/
```

### Backup Everything (including keys)

```bash
tar -czf sca-full-backup.tar.gz ~/.sca/
```

**Security:** Encrypt backups containing private keys:

```bash
tar -cz ~/.sca/ | gpg --symmetric -o sca-backup.tar.gz.gpg
```

### Restore

```bash
# Restore configuration only
tar -xzf sca-config-backup.tar.gz -C ~/

# Restore from encrypted backup
gpg -d sca-backup.tar.gz.gpg | tar -xz -C ~/
```

## Multiple Configurations

Use different configurations for different CAs:

```bash
# Use alternate config file
sca -c ~/work-ca/sca.config config get ca

# Or set environment variable
export SCA_CONFIG_FILE=~/work-ca/sca.config
sca config get ca
```

## Troubleshooting

### Configuration Not Loading

Check file permissions:

```bash
ls -la ~/.sca/config/
# Files should be readable by your user
```

### Wrong Paths

Verify configuration:

```bash
sca config get ca
sca config get domain
sca config resolve
```

### Reset to Defaults

```bash
# Reset values only
sca config reset

# Recreate all config files
sca config create --recreate all
```

---

## See Also

- [Command Reference](commands.md) - All sca commands
- [Procedures](procedures.md) - Step-by-step guides
- [YubiKey Setup](yubikey.md) - Hardware key configuration
