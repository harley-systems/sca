# SCA Procedures

[← Back to README](../README.md)

Step-by-step guides for common PKI operations using SCA.

## Table of Contents

1. [Initial Setup](#initial-setup)
2. [Issue Service Certificate](#issue-service-certificate)
3. [Issue VPN Certificate](#issue-vpn-certificate)
4. [Issue User Certificate](#issue-user-certificate)
5. [Browser Client Certificates (mTLS)](#browser-client-certificates-mtls)
6. [Service-to-Service Mutual TLS](#service-to-service-mutual-tls)
7. [Client Certificate on a YubiKey](#client-certificate-on-a-yubikey)
8. [Renew Certificate](#renew-certificate)
9. [Revoke Certificate](#revoke-certificate)
10. [Add New Administrator](#add-new-administrator)
11. [Deploy Certificates](#deploy-certificates)

---

## Initial Setup

### Prerequisites

- Linux system (Ubuntu/Debian recommended)
- YubiKey with PIV support (YubiKey 4 or newer)
- USB storage for offline root CA

### Install SCA Tool

```bash
cd sca
make
./build/sca.sh install --yubikey-support
sudo cp build/sca.sh /usr/local/bin/sca
source <(sca completion bash)
```

### Create Root CA (Offline)

> **Security:** This should be done on an air-gapped system.

```bash
# Boot from live USB, mount secret storage
sudo mount /dev/sdX1 /mnt/secret

# Your organization: a short name (used in file names, and with the domain
# suffix for the CA's DNS domain) and the name shown in certificates
sca config set ca mycompany "My Company"
# Domain suffix: the CA's domain is name + suffix, here mycompany.com
sca config set ca domain .com

# The root CA key goes on its own YubiKey, not the sub-CA's: keep it offline.
# init sets a random PIN, PUK and management key, saved to
# ~/.sca/keys/<ca>/private/ (back them up offline), and records this key's
# serial as ca security_key_id, if none is set yet
sca security_key init ca

# Create the root CA key. create key also puts it on the YubiKey (slot 82), and
# leaves a copy in ~/.sca/keys/<ca>/private/<ca>-ca-key.pem: back it up to your
# offline storage (here a USB stick mounted at /mnt/secret) first, then delete
# it (rm on macOS, which has no shred)
sca create key ca
cp -r ~/.sca/keys /mnt/secret/
shred -u ~/.sca/keys/<ca>/private/<ca>-ca-key.pem

# Create the self-signed root certificate. create crt also puts it on the
# YubiKey: check it
sca create csr ca
sca create crt ca
sca security_key verify ca
```

For a root CA kept in a file on an offline machine instead, run
`sca config set ca use_security_key false` before `sca create key ca`, and skip
`security_key init ca`, the `shred` and `security_key verify ca`. The key file
then *is* the root key: keep it on the offline storage. Either way, the next
section's `sca approve subca` signs with the root CA, so its YubiKey (or its
key file) must be at hand then.

### Create Sub-CA (on YubiKey)

```bash
# Configure sub-CA (before init: init writes this sub-CA's credential files)
sca config set subca admin "Jane Doe" Doe Jane J.D.

# Initialize YubiKey: random PIN, PUK and management key, saved to
# ~/.sca/keys/<ca>/<subca>/private/ (back them up offline). It also records
# this key's serial as subca security_key_id, if none is set yet
sca security_key init subca

# Create the sub-CA key. create key also puts it on the YubiKey, and leaves a
# copy in ~/.sca/keys/<ca>/<subca>/private/<ca>-<subca>-subca-key.pem: back it
# up to your offline storage (here a USB stick mounted at /mnt/secret) first,
# then delete it (rm on macOS, which has no shred)
sca create key subca
cp -r ~/.sca/keys /mnt/secret/
shred -u ~/.sca/keys/<ca>/<subca>/private/<ca>-<subca>-subca-key.pem

# Create the request and sign it with the root CA (requires root CA access).
# approve also puts the certificate on the YubiKey; if it prints that it
# didn't, run the command it names
sca create csr subca
sca approve subca

# create key put the key in the YubiKey, and approve its certificate: check it
sca security_key verify subca
```

---

## Issue Service Certificate

For HTTPS services (GitLab, Kubernetes Dashboard, etc.).

### 1. Configure Service

```bash
sca config set service gitlab
sca config set host yellow
```

### 2. Create Key and CSR

```bash
sca create key service
sca create csr service
```

### 3. Sign Certificate

Insert YubiKey and approve:

```bash
sca approve service
```

`approve` signs the CSR, writes the certificate, public key and SSH public key,
and exports the bundle.

The certificate is valid for 820 days. Apple devices refuse a TLS server
certificate valid for more than 825 days, also from a root you added yourself,
so keep that limit if you change it with `--days` or `crt_validity_days` (see
[Change Certificate Validity](configuration.md#change-certificate-validity)).

### 4. Export for Deployment

`approve` already exported the bundle. To export it again:

```bash
sca export crt_pub_ssh service
```

This writes `~/.sca/transfer/<ca>-<subca>-<service>-crt.pem.tgz`, which holds
the certificate (`*-crt.pem`), public key (`*-pub.pem`) and SSH public key
(`*-pub.ssh`) of the service, its sub-CA and its root CA. It does not hold the
service's private key: copy that from
`~/.sca/keys/<ca>/<subca>/services/<service>/private/<ca>-<subca>-<service>-key.pem`
yourself, over a secure channel.

---

## Issue VPN Certificate

For StrongSwan IPSec authentication.

strongSwan 6 and later refuse every certificate under a CA made by an older
sca (`NameConstraint not supported`): see
[Name Constraints](configuration.md#name-constraints) to issue its CA
certificates again.

### Road Warrior Client

```bash
# Configure for VPN client
sca config set service vpn-client
sca config set user mobile1 "Mobile One" One Mobile M.O.

# Create client certificate
sca create key user
sca create csr user
sca approve user

# Export for client device
sca export crt_pub_ssh user
```

### VPN Server

```bash
sca config set host router

sca create key host
sca create csr host
sca approve host
```

### Deploy to Router

`approve` already wrote `~/.sca/transfer/<ca>-<subca>-router-crt.pem.tgz`,
which holds the certificates of the router, its sub-CA and its root CA, but not
the router's private key. Copy the files from the key store instead, over a
secure channel such as `scp`:

```bash
# Router certificate and private key
scp ~/.sca/keys/<ca>/<subca>/hosts/router/<ca>-<subca>-router-crt.pem \
    root@router:/etc/ipsec.d/certs/
scp ~/.sca/keys/<ca>/<subca>/hosts/router/private/<ca>-<subca>-router-key.pem \
    root@router:/etc/ipsec.d/private/
# Root CA and sub-CA certificates, so strongSwan can build the chain
scp ~/.sca/keys/<ca>/<ca>-ca-crt.pem \
    ~/.sca/keys/<ca>/<subca>/<ca>-<subca>-subca-crt.pem \
    root@router:/etc/ipsec.d/cacerts/
```

Or use Ansible:

```bash
ansible-playbook -i development.yml configure-router.yml --tags install_ipsec
```

---

## Issue User Certificate

For SSH access, email signing, or client authentication.

```bash
sca config set user newuser "New User" User New N.U.

sca create key user
sca create csr user
sca approve user
```

`approve` signs the CSR, writes the certificate, public key and SSH public key,
and exports the bundle.

---

## Browser Client Certificates (mTLS)

Protect an internal web application so that only browsers holding a certificate
issued by your sub-CA can reach it. The browser presents a `user` certificate,
and NGINX checks it against the SCA root and sub-CA.

To keep the user's private key on a YubiKey instead of in a `.p12` file, see
[Client Certificate on a YubiKey](#client-certificate-on-a-yubikey).

Paths below use the default layout: `<ca>` is the CA name, `<subca>` the sub-CA
name and `<user>` the user name, as set with `sca config set`.

### 1. Issue the Client Certificate

`user` certificates are issued with `extendedKeyUsage = clientAuth` already, so
the normal user flow is enough (`service` certificates can be clients too, see
[Service-to-Service Mutual TLS](#service-to-service-mutual-tls)):

```bash
sca config set user alice "Alice Smith" Smith Alice A.S.

sca create key user
sca create csr user
sca approve user
```

### 2. Export as PKCS#12 (.p12)

```bash
sca export p12 user
# p12 file created: ~/.sca/transfer/alice.p12
```

The `.p12` holds the user certificate, its private key and the sub-CA + root CA
chain. You are prompted for an export password. Let SCA prompt for it rather than
passing `-p`, which leaves the password in your shell history and the process list.
Give the password to the user over a different channel than the file.

Use `-n alice-dashboards` to set the name the browser shows in its certificate
picker, and `-o <file>` to choose the output path.

**When to use `--legacy`:** by default OpenSSL 3 encrypts the bundle with
AES-256/PBKDF2. Current Chrome, Firefox and Windows import this fine. Older macOS
Keychain versions (and so Safari) can't read it and reject the import with a
misleading "incorrect password" error. If that happens, re-export with:

```bash
sca export p12 --legacy user
```

### 3. Import into the Browser

If the web application's server certificate is also issued by SCA, the browser
must trust the SCA root CA as well. See [Browser Trust](#browser-trust).

**Chrome / Edge:**
- *Windows:* double-click the `.p12`. In the Certificate Import Wizard choose
  "Current User", enter the password and let it place the certificate in the
  "Personal" store.
- *Linux:* open `chrome://settings/certificates`, go to "Your certificates" and
  click "Import". Select the `.p12` and enter the password. Chrome on Linux uses
  the NSS database at `~/.pki/nssdb`.
- *macOS:* Chrome uses the macOS Keychain. Follow the Safari steps below.

**Firefox** (its own certificate store on every OS):
1. Open `about:preferences#privacy`
2. Under "Certificates", click "View Certificates" → "Your Certificates" → "Import"
3. Select the `.p12` and enter the password

**Safari (macOS Keychain):**
1. Double-click the `.p12`, or run
   `security import alice.p12 -k ~/Library/Keychains/login.keychain-db`
2. Enter the export password. It is added to the "login" keychain.
3. If the import says the password is incorrect, re-export with `--legacy` (see above)

When you first visit the protected site, the browser asks which certificate to
present. Pick the one you imported.

### 4. Configure NGINX for mTLS

Build a chain file with the sub-CA and root CA certificates, which NGINX uses to
verify clients:

```bash
cat ~/.sca/keys/<ca>/<subca>/<ca>-<subca>-subca-crt.pem \
    ~/.sca/keys/<ca>/<ca>-ca-crt.pem > sca-client-ca-chain.pem
sudo cp sca-client-ca-chain.pem /etc/nginx/ssl/
```

```nginx
server {
    listen 443 ssl;
    server_name dashboards.mycompany.com;

    # server certificate (e.g. an SCA service certificate)
    ssl_certificate     /etc/nginx/ssl/dashboards-crt.pem;
    ssl_certificate_key /etc/nginx/ssl/dashboards-key.pem;

    # require a client certificate issued by the SCA sub-CA
    ssl_client_certificate /etc/nginx/ssl/sca-client-ca-chain.pem;
    ssl_verify_client      on;
    ssl_verify_depth       2;   # user cert -> sub-CA -> root CA

    # optional: reject revoked certificates (see below)
    # ssl_crl /etc/nginx/ssl/sca-crl.pem;

    location / {
        proxy_pass http://127.0.0.1:8080;

        # optional: tell the application who the client is
        proxy_set_header X-SSL-Client-Verify $ssl_client_verify;
        proxy_set_header X-SSL-Client-S-DN   $ssl_client_s_dn;
    }
}
```

Clients without a valid certificate get a `400 No required SSL certificate was
sent` error from NGINX. If you'd rather show a friendlier page, set
`ssl_verify_client optional;` and return an error yourself when
`$ssl_client_verify` is not `SUCCESS`.

**Revocation (`ssl_crl`):** NGINX checks CRLs for every certificate in the chain.
The file must therefore contain **both** the root CA and the sub-CA CRL. With only
the sub-CA CRL, every client is rejected:

```bash
sca create crl ca      # requires root CA access
sca create crl subca
cat ~/.sca/keys/<ca>/<ca>-ca-crl.pem \
    ~/.sca/keys/<ca>/<subca>/<ca>-<subca>-subca-crl.pem > sca-crl.pem
sudo cp sca-crl.pem /etc/nginx/ssl/ && sudo nginx -s reload
```

CRLs expire (`default_crl_days`, 10 days by default). Once one in `ssl_crl` has
expired, NGINX rejects **all** clients. Regenerate and redeploy the CRLs on a
schedule. After `sca revoke user`, rebuild `sca-crl.pem` and reload NGINX.

### 5. Test

```bash
# extract cert and key from the p12 for testing
openssl pkcs12 -in alice.p12 -nodes -out alice.pem      # add -legacy for --legacy bundles

curl --cert alice.pem https://dashboards.mycompany.com/  # succeeds
curl https://dashboards.mycompany.com/                   # 400, no client certificate
```

Delete `alice.pem` afterwards, because it holds the unencrypted private key.

---

## Service-to-Service Mutual TLS

When one service calls another, both can prove who they are with one
certificate each. `service` certificates are issued with
`extendedKeyUsage = serverAuth, clientAuth`, so the same certificate serves
calls and makes them.

Paths below use the default layout: `<ca>` is the CA name and `<subca>` the
sub-CA name, as set with `sca config set`.

### 1. Issue a Certificate for Each Service

Here `api` answers calls and `worker` makes them:

```bash
sca config set service api
sca create key service
sca create csr service
sca approve service

sca config set service worker
sca create key service
sca create csr service
sca approve service
```

Each service's certificate is
`~/.sca/keys/<ca>/<subca>/services/<service>/<ca>-<subca>-<service>-crt.pem`
and its key is in the `private/` folder next to it. Copy each key only to its
own service, over a secure channel.

### 2. Configure Both Sides

Each side trusts the SCA root CA and sends its own certificate with the sub-CA
certificate, so the other side can build the chain. Try it with `openssl`:

```bash
svc=~/.sca/keys/<ca>/<subca>/services
subca_crt=~/.sca/keys/<ca>/<subca>/<ca>-<subca>-subca-crt.pem
ca_crt=~/.sca/keys/<ca>/<ca>-ca-crt.pem

# api: require a client certificate (-Verify) issued under the SCA root CA
openssl s_server -accept 127.0.0.1:8443 -rev \
    -cert "$svc/api/<ca>-<subca>-api-crt.pem" \
    -key "$svc/api/private/<ca>-<subca>-api-key.pem" \
    -cert_chain "$subca_crt" -CAfile "$ca_crt" -Verify 2 -verify_return_error

# worker, in another terminal: present its certificate, check api's
openssl s_client -connect 127.0.0.1:8443 -quiet -verify_return_error \
    -cert "$svc/worker/<ca>-<subca>-worker-crt.pem" \
    -key "$svc/worker/private/<ca>-<subca>-worker-key.pem" \
    -cert_chain "$subca_crt" -CAfile "$ca_crt"
```

`s_server` logs `Peer certificate: ... CN = worker...`, and each line `worker`
sends comes back reversed. Without `-cert`/`-key`, the server refuses the client
(`peer did not return a certificate`).

With NGINX in front of `api`, the server side is the one in
[Configure NGINX for mTLS](#4-configure-nginx-for-mtls). When NGINX proxies to
another service that requires a client certificate, it presents its own with:

```nginx
proxy_ssl_certificate         /etc/nginx/ssl/worker-crt.pem;
proxy_ssl_certificate_key     /etc/nginx/ssl/worker-key.pem;
proxy_ssl_trusted_certificate /etc/nginx/ssl/sca-client-ca-chain.pem;
proxy_ssl_verify              on;
```

### 3. Check the Client's Name

A server that trusts the sub-CA for clients accepts **every** `service` and
`user` certificate the sub-CA issued. A valid certificate says only that the
client belongs to your CA, not that it may call this service. Allow only the
names that should call it. In NGINX, for example:

```nginx
map $ssl_client_s_dn $api_client_allowed {
    default                              0;
    "~(^|,)CN=worker\.mycompany\.com(,|$)" 1;
}

server {
    # ... ssl_verify_client on, as above ...
    if ($api_client_allowed = 0) { return 403; }
}
```

### Existing Installations

A home set up by an older sca has a template that gives `service` certificates
`serverAuth` only, and `sca config create` keeps an existing
`~/.sca/config/openssl_template.ini`. To issue service certificates for both
uses from such a home:

1. In `~/.sca/config/openssl_template.ini`, in both `[service_ext]` and
   `[service_with_san_ext]`, change
   `nsCertType = server` to `nsCertType = server, client` and
   `extendedKeyUsage = serverAuth` to `extendedKeyUsage = serverAuth, clientAuth`.
2. Run `sca config create all` (without `--recreate`, which would reset your
   configuration) to regenerate the files sca signs with from the template.
3. Re-issue each service that needs it: `sca approve --force service <service>`.

Certificates already issued keep their extensions until they are re-issued.
After the change, every new service certificate is also a valid client
certificate, so check client names as in step 3.

---

## Client Certificate on a YubiKey

The [Browser Client Certificates (mTLS)](#browser-client-certificates-mtls)
flow puts the user's private key in a `.p12` file. This flow keeps the key on the
user's YubiKey instead, in PIV slot **9a** (Authentication). TLS clients reach it
through PKCS#11, and the key never leaves the YubiKey after it is uploaded. The
server side is the same: see [Configure NGINX for mTLS](#4-configure-nginx-for-mtls).

The same slot and key also work for SSH: see
[`sca security_key piv_ssh`](commands/security_key.md#sca-security_key-piv_ssh).

### 1. Configure the User

On the user's machine, with their YubiKey attached:

```bash
sca config set user alice "Alice Smith" Smith Alice A.S.
sca config set user use_security_key true
sca config set user security_key_id 12345678   # the serial from 'sca security_key id'
# pkcs11_id 01 (slot 9a) and security_key_type yubikey are the user defaults
```

Choose the PIN and touch policy before the key is made. They can't be changed
afterwards without a new key:

- `yubikey_pin_policy` defaults to `never`. Programs that use the key through
  ykcs11 still ask for the PIN once per session, whatever this policy says.
- `yubikey_touch_policy` defaults to `always`: every TLS handshake waits for a
  touch. With `cached`, one touch covers the next 15 seconds.

```bash
sca config set user yubikey_touch_policy cached   # optional
```

### 2. Make the Key and the Request

```bash
# random PIN, PUK and management key for the YubiKey, saved to
# ~/.sca/keys/<ca>/<subca>/users/alice/private/ (back them up offline).
# create key needs them, so this comes first
sca security_key init user

# makes the key and uploads it to slot 9a
sca create key user
# signs the request with the key in slot 9a
sca create csr user
```

`create key user` makes the key in a file and leaves it at
`~/.sca/keys/<ca>/<subca>/users/alice/private/<ca>-<subca>-alice-key.pem`. That
file is a copy of a key meant to never leave the token: back it up offline or
delete it.

### 3. Approve and Upload the Certificate

The sub-CA holder approves the request:

```bash
# the sub-CA holder, with alice's CSR in place
sca approve user
```

The holder doesn't need to change how the user is configured on their machine.
When it has `user use_security_key true`, the user's YubiKey isn't attached
there, so `approve` signs the certificate without waiting for that key or
uploading to it, and says so:

```
note: user's security key (serial 12345678) is not attached, so the certificate was not uploaded. on the machine with that key, run: sca security_key upload user crt
```

The user puts the certificate they get back at
`~/.sca/keys/<ca>/<subca>/users/alice/<ca>-<subca>-alice-crt.pem` and uploads it to
the slot:

```bash
# the user, with their YubiKey attached
sca security_key upload user crt
```

```
the certificate is in slot 9a. to use its key through PKCS#11:
  module: /usr/lib/x86_64-linux-gnu/libykcs11.so.2
  key:    pkcs11:id=%01;type=private
```

When the sub-CA holder and the user are one person on one machine, `sca approve
user` uploads the certificate itself and prints the same lines, as long as the
user's YubiKey is attached and `user security_key_id` names it.

The module is the one for this host. Where it is usually found:

| Host | ykcs11 module |
|------|---------------|
| Debian/Ubuntu x86_64 (`ykcs11` package) | `/usr/lib/x86_64-linux-gnu/libykcs11.so.2` |
| Debian/Ubuntu aarch64 | `/usr/lib/aarch64-linux-gnu/libykcs11.so.2` |
| macOS, Homebrew (`yubico-piv-tool`) | `/opt/homebrew/lib/libykcs11.dylib` (Apple silicon), `/usr/local/lib/libykcs11.dylib` (Intel) |

If sca can't find it, it says so and names the `ykcs11_module` setting to fix.
OpenSC's `opensc-pkcs11.so` works too, now that the slot holds a certificate.

### 4. Use the Key for TLS

Never put the PIN in the URI (`pin-value=`): the URI is a command-line argument,
which any local user can read with `ps`. Either let the program ask for the PIN,
or add `?pin-source=file:<pin file>` to the URI to read it from the file `sca
security_key init user` wrote. Only the file's name is then on the command line.
The examples below read the PIN file; drop the `?pin-source=...` part to be asked
instead.

**curl and openssl through pkcs11-provider** (OpenSSL 3, the `pkcs11-provider`
package, which `sca install --yubikey-support` installs). `PKCS11_PROVIDER_MODULE`
names the PKCS#11 module: curl uses the ykcs11 module from step 3, and `openssl
s_client` uses OpenSC's (see below why):

```bash
key="pkcs11:id=%01;type=private?pin-source=file:$HOME/.sca/keys/<ca>/<subca>/users/alice/private/<ca>-<subca>-alice-yubikey-pin.txt"
crt=~/.sca/keys/<ca>/<subca>/users/alice/<ca>-<subca>-alice-crt.pem

PKCS11_PROVIDER_MODULE=/usr/lib/x86_64-linux-gnu/libykcs11.so.2 \
  curl --key "$key" --key-type PROV --cert "$crt" https://dashboards.mycompany.com/

PKCS11_PROVIDER_MODULE=/usr/lib/x86_64-linux-gnu/opensc-pkcs11.so \
  openssl s_client -connect dashboards.mycompany.com:443 \
    -provider default -provider pkcs11 -key "$key" -cert "$crt"
```

- curl needs version 8.12 or later for `--key-type PROV`, built with OpenSSL 3.
  Older curl only has the engine below. curl ignores the `pkcs11` section of an
  OpenSSL config file: give it the module in `PKCS11_PROVIDER_MODULE` and the
  PIN file in the URI, as above.
- `s_client` doesn't work with ykcs11 and an EC key (sca's default for users):
  ykcs11 (2.7.x) leaves an `expecting an rsa key` error behind after each EC
  signature, and `s_client` stops on it right after the handshake, before it
  reads any reply. curl clears such errors, so it isn't affected. OpenSC's
  module (`opensc-pkcs11`, which `sca install --yubikey-support` also installs)
  finds the same key under the same URI.
- Name `-provider default` before `-provider pkcs11`. The other way round,
  `s_client` hung in our tests after the handshake.
- `s_client` has worked when it shows the server's chain and `Verify return
  code: 0 (ok)`, and prints what the server sends back; whether the server took
  alice's certificate is in the server's log.

**Fallback: the pkcs11 engine**, for systems without pkcs11-provider (the
`libengine-pkcs11-openssl` package). With ykcs11 and an EC key, `s_client`
stops after the handshake here too, for the reason above. The engine takes the
PIN file in the URI's path: `;pin-source=file:<pin file>`.

```bash
PKCS11_MODULE_PATH=/usr/lib/x86_64-linux-gnu/libykcs11.so.2 \
  openssl s_client -connect dashboards.mycompany.com:443 \
    -engine pkcs11 -keyform engine -key 'pkcs11:id=%01;type=private' \
    -cert ~/.sca/keys/<ca>/<subca>/users/alice/<ca>-<subca>-alice-crt.pem
# Enter PKCS#11 token PIN for YubiKey PIV #12345678:

PKCS11_MODULE_PATH=/usr/lib/x86_64-linux-gnu/libykcs11.so.2 \
  curl --engine pkcs11 --key-type ENG --key 'pkcs11:id=%01;type=private' \
    --cert ~/.sca/keys/<ca>/<subca>/users/alice/<ca>-<subca>-alice-crt.pem \
    https://dashboards.mycompany.com/
```

**Firefox** (optional):
1. Settings → Privacy & Security → Certificates → Security Devices → Load
2. Name it `YubiKey PIV` and pick the module path from step 3
3. Visit the mTLS page, enter the PIN when asked and pick alice's certificate

**Chrome on Linux** uses the NSS database at `~/.pki/nssdb`. With Chrome closed
(`modutil` is in `libnss3-tools`):

```bash
modutil -dbdir sql:$HOME/.pki/nssdb -add "YubiKey PIV" \
  -libfile /usr/lib/x86_64-linux-gnu/libykcs11.so.2
```

---

## Renew Certificate

User, host and service certificates are valid for 820 days (about 2¼ years)
by default, so plan to renew them. Before a certificate expires:

```bash
# Check expiry
sca display crt service | grep -A2 "Validity"
# or, for a certificate file
openssl x509 -in <certificate>-crt.pem -noout -enddate

# Create new CSR with existing key (the old CSR is backed up)
sca create csr --force service

# Sign new certificate (the old certificate is backed up)
sca approve --force service

# Deploy updated certificate
sca export crt_pub_ssh service
```

---

## Revoke Certificate

> **Note:** Certificate revocation requires CRL distribution.

### Revoke and Update CRL

```bash
# Configure the entity to revoke
sca config set service badservice

# Revoke the certificate (CRL is regenerated automatically)
sca revoke service

# If revoking a sub-CA certificate
sca revoke subca

# To regenerate CRL without revoking (e.g., after expiry update)
sca create crl subca

# Distribute CRL to services
scp ~/.sca/keys/<ca>/<subca>/<ca>-<subca>-subca-crl.pem root@router:/etc/ipsec.d/crls/
```

---

## Add New Administrator

Create a new sub-CA for another person. The new admin's machine and the
offline root swap the request and the certificate on a transfer USB stick (here
mounted at `/mnt/transfer`), as `.tgz` archives in `~/.sca/transfer/`. Both
must use the same `ca` name and organisation (`sca config set ca <ca>
"<organisation>"`): the name is part of the archive paths, and the root signs
only requests from its own organisation. The root needs no `config set subca`:
`sca approve subca <subca>` picks the sub-CA for that one command. The root's
side is the same as in [Sign Sub-CA Certificate](air-gapped-operations.md#sign-sub-ca-certificate).

### Prepare New YubiKey

```bash
# On new admin's machine
sca config set subca <subca> "<name>" "<surname>" "<given_name>" "<initials>"

# Initialize YubiKey: random PIN, PUK and management key, saved to
# ~/.sca/keys/<ca>/<subca>/private/ (back them up offline). It also records
# this key's serial as subca security_key_id, if none is set yet
sca security_key init subca

# Create sub-CA request. create key also puts the key on the YubiKey, and
# leaves a copy in ~/.sca/keys/<ca>/<subca>/private/<ca>-<subca>-subca-key.pem:
# back it up to the new admin's offline storage first, then delete it (rm on
# macOS, which has no shred)
sca create key subca
cp -r ~/.sca/keys /mnt/secret/
shred -u ~/.sca/keys/<ca>/<subca>/private/<ca>-<subca>-subca-key.pem
sca create csr subca

# Export the CSR for signing: writes
# ~/.sca/transfer/<ca>-<subca>-subca-csr.pem.tgz. Copy it to the transfer USB
sca export csr subca
cp ~/.sca/transfer/<ca>-<subca>-subca-csr.pem.tgz /mnt/transfer/
```

### Sign Sub-CA (Root CA Required)

```bash
# On the offline root, with the transfer USB mounted. import unpacks every
# .tgz in ~/.sca/transfer/ into ~/.sca/keys/, and moves the archives to
# ~/.sca/transfer/imported/
mkdir -p ~/.sca/transfer
cp /mnt/transfer/*.tgz ~/.sca/transfer/
sca import

# Review the request, then sign it. approve prints a note that the
# certificate was not uploaded: that's expected, the new admin's YubiKey isn't
# here. It writes ~/.sca/transfer/<ca>-<subca>-subca-crt.pem.tgz, with the
# sub-CA certificate and the root CA certificate
sca display csr subca <subca>
sca approve subca <subca>

# Copy that archive only: ~/.sca/transfer/ also holds a <ca>/ folder and
# imported/
cp ~/.sca/transfer/<ca>-<subca>-subca-crt.pem.tgz /mnt/transfer/
```

### Complete Setup

```bash
# On new admin's machine, with the transfer USB mounted. import puts
# ~/.sca/keys/<ca>/<ca>-ca-crt.pem and
# ~/.sca/keys/<ca>/<subca>/<ca>-<subca>-subca-crt.pem in place, and moves the
# archives (the request's too) to ~/.sca/transfer/imported/
cp /mnt/transfer/<ca>-<subca>-subca-crt.pem.tgz ~/.sca/transfer/
sca import

# create key already put the key in the YubiKey, but approve ran where it
# isn't attached, so only the certificate goes up, here. Then check it
sca security_key upload subca crt
sca security_key verify subca
```

---

## Deploy Certificates

### Kubernetes Secrets

```bash
# Create TLS secret
kubectl create secret tls myservice-tls \
  --cert=myservice-crt.pem \
  --key=myservice-key.pem \
  -n myservice

# Create CA secret for client verification
kubectl create secret generic ca-cert \
  --from-file=ca.crt=sb-ca-crt.pem \
  -n myservice
```

### Ansible Deployment

Certificates for services managed by Ansible are deployed via roles:

```bash
# Deploy router certificates
ansible-playbook -i development.yml configure-router.yml

# Deploy node certificates
ansible-playbook -i development.yml configure-arm-kube-nodes.yml
```

### Browser Trust

To trust the internal CA in browsers:

**Firefox:**
1. Navigate to `about:preferences#privacy`
2. Click "View Certificates" → "Authorities" → "Import"
3. Select `sb-ca-crt.pem`
4. Check "Trust for websites"

**Chrome:**
1. Navigate to `chrome://settings/certificates`
2. Click "Authorities" → "Import"
3. Select `sb-ca-crt.pem`
4. Check "Trust for websites"

**System-wide (Ubuntu):**
```bash
sudo cp sb-ca-crt.pem /usr/local/share/ca-certificates/sb-ca.crt
sudo update-ca-certificates
```

---

## Troubleshooting

### Certificate Chain Issues

```bash
# Verify certificate chain
openssl verify -CAfile sb-ca-crt.pem -untrusted sb-subca-crt.pem service-crt.pem

# Display full chain
openssl crl2pkcs7 -nocrl -certfile bundle.pem | openssl pkcs7 -print_certs -noout
```

### YubiKey Issues

```bash
# Check YubiKey status
sca security_key id

# List certificates on YubiKey
pkcs11-tool --list-objects

# Reset YubiKey PIV and start over (WARNING: destroys every PIV key on it)
sca security_key reset subca
```

### View Certificate Details

```bash
# Display certificate
sca display crt service

# Check expiry
openssl x509 -in cert.pem -noout -dates

# Check subject/issuer
openssl x509 -in cert.pem -noout -subject -issuer
```

---

## See Also

- [Command Reference](commands.md) - Complete command reference
- [YubiKey Setup](yubikey.md) - Hardware key configuration
- [SSH Integration](ssh-integration.md) - Certificate-based SSH
