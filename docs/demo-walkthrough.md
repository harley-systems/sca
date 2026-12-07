# SCA Complete Demo Walkthrough

[← Back to README](../README.md)

![SCA Walkthrough Demo](demo/walkthrough.gif)

A comprehensive step-by-step guide from installation to issuing your first user certificate using YubiKey hardware security.

## Overview

This demo covers:
1. Installing SCA and prerequisites
2. Creating a Root CA
3. Setting up a Sub-CA on YubiKey
4. Issuing a user certificate

**Time required:** ~30 minutes

**Requirements:**
- Linux system (Ubuntu/Debian)
- YubiKey 4 or 5 series with PIV support
- Internet connection (for package installation)

---

## Part 1: Installation

### 1.1 Clone and Build SCA

```bash
# Clone the repository
git clone https://github.com/harley-systems/sca.git
cd sca

# Build
make

# Deploy to ~/bin with bash completion
make deploy
```

### 1.2 Reload Completion

```bash
# Reload bash completion in current shell
. ~/.local/share/bash-completion/completions/sca
```

### 1.3 Install Prerequisites

```bash
# Install required packages (openssl, opensc, pcscd, yubico-piv-tool, etc.)
sca install --yubikey-support
```

### 1.4 Verify Installation

```bash
# Check sca is available
sca --help

# Check YubiKey tools
ykman --version
yubico-piv-tool --version

# Check smart card daemon
sudo systemctl status pcscd
```

---

## Part 2: Initial Configuration

### 2.1 Create Configuration

```bash
# Create initial configuration files
sca config create all
```

### 2.2 Configure Your Organization

```bash
# Set your CA/organization: a short name, and the name shown in certificates
sca config set ca mycompany "My Company"

# Set the domain suffix: the CA's domain is name + suffix, here mycompany.com
sca config set ca domain .com
```

### 2.3 Verify Configuration

```bash
# View the current CA and its full domain (mycompany.com)
sca config get ca
sca config get domain
```

---

## Part 3: Create Root CA

> **Security Note:** In production, create the root CA on an air-gapped system,
> with its key on its own YubiKey (see [README.md › Quick Start](../README.md#1-initialize-your-ca)).
> For this demo, we'll create it on the local machine with the key in a file:
> the demo's one YubiKey is for the sub-CA in Part 4.

### 3.1 Create Root CA Private Key

```bash
# Keep the root CA key in a file, not on a YubiKey
sca config set ca use_security_key false
sca create key ca
```

This creates: `~/.sca/keys/mycompany/private/mycompany-ca-key.pem`

### 3.2 Create Root CA Certificate

```bash
sca create csr ca
sca create crt ca
```

This creates a self-signed root CA certificate: `~/.sca/keys/mycompany/mycompany-ca-crt.pem`

### 3.3 Verify Root CA

```bash
# Display the root CA certificate
sca display crt ca
```

You should see:
- Issuer and Subject both showing your organization
- `CA:TRUE` in Basic Constraints
- Key Usage: Certificate Sign, CRL Sign

---

## Part 4: Setup YubiKey

### 4.1 Insert YubiKey

Insert your YubiKey and verify it's detected:

```bash
# Check YubiKey is detected
sca security_key info
```

### 4.2 Get YubiKey Serial Number

```bash
sca security_key id
```

Note the serial number (format: `XX-XX-XX-XX-XX-XX`).

### 4.3 Initialize YubiKey

> **Warning:** This will change the PIN, PUK, and management key on your YubiKey.
> Make sure this is the correct YubiKey!

First select the sub-CA name (see [5.1](#51-configure-sub-ca)), because init writes
the credentials to that sub-CA's files:

```bash
sca config set subca admin "Admin User" User Admin A.U.

sca security_key init subca
```

This will:
- Generate a random management key, PIN (6 digits) and PUK (8 digits); nothing is prompted for
- Replace the factory PIN, PUK and management key on the YubiKey with them
- Save them to `~/.sca/keys/<ca>/<subca>/private/<prefix>yubikey-{pin,puk,key}.txt`

**Important:** Back these files up offline. SCA reads the PIN from the PIN file for
signing; you'll need the PUK if the PIN gets blocked.

---

## Part 5: Create Sub-CA on YubiKey

The Sub-CA will be stored on the YubiKey. This means:
- The private key never leaves the hardware
- All signing operations require the YubiKey + PIN
- Even if your computer is compromised, the Sub-CA key is safe

### 5.1 Configure Sub-CA

```bash
# Set the sub-CA id (typically your name or role) and your details for the
# certificate: name, surname, given name and initials
sca config set subca admin "Admin User" User Admin A.U.
```

### 5.2 Create Sub-CA Private Key

```bash
sca create key subca
```

`create key` also uploads the new key to the sub-CA's slot on the YubiKey, and
prints a note naming the copy it leaves on disk (see [5.8](#58-back-up-then-delete-the-local-private-key)).

### 5.3 Create Sub-CA Certificate Signing Request

```bash
sca create csr subca
```

### 5.4 Sign Sub-CA with Root CA

```bash
# Approve the CSR (signs with root CA)
sca approve subca
```

`approve` signs the CSR, writes the certificate, public key and SSH public key,
uploads the certificate to the YubiKey, and exports the bundle.

### 5.5 Verify Sub-CA Certificate

```bash
sca display crt subca
```

You should see:
- Subject: Your sub-CA details
- Issuer: Your root CA
- `CA:TRUE` in Basic Constraints
- Key Usage: Certificate Sign, CRL Sign

### 5.6 Sub-CA on the YubiKey

There is nothing to run here: `create key subca` (5.2) uploaded the private key,
and `approve subca` (5.4) uploaded the certificate. Both are in the sub-CA's
slot, which is 9c (Digital Signature) with the default `pkcs11_id` of `02`. If
`approve` printed that it didn't upload the certificate, run the command it
names.

To upload by hand to a second (backup) YubiKey, name it with `--device SERIAL`.
The key goes first, then the certificate:

```bash
sca security_key upload --device SERIAL subca key
sca security_key upload --device SERIAL subca crt
```

`upload` refuses to replace a key already in the slot unless given `--force`, and refuses a certificate that isn't for the slot's key.

### 5.7 Verify YubiKey Contents

```bash
# View all slots on YubiKey
sca security_key info

# Verify the private key is working
sca security_key verify subca
```

### 5.8 Back Up, Then Delete the Local Private Key

`create key` left a copy of the sub-CA key on disk. Once 5.7 shows the YubiKey
works, back it up to your offline storage (here a USB stick mounted at
`/mnt/secret`) first, then delete it from this machine. A key that is only on
one YubiKey can't be put on a replacement key.

```bash
cp -r ~/.sca/keys /mnt/secret/
# rm on macOS, which has no shred
shred -u ~/.sca/keys/mycompany/admin/private/mycompany-admin-subca-key.pem
```

---

## Part 6: Issue User Certificate

Now we'll issue a user certificate, signed by the Sub-CA on the YubiKey.

### 6.1 Configure User Details

```bash
# Set the user id and the details for the certificate: name, surname, given
# name and initials
sca config set user johndoe "John Doe" Doe John J.D.
```

### 6.2 Create User Private Key

```bash
sca create key user
```

### 6.3 Create User Certificate Signing Request

```bash
sca create csr user
```

### 6.4 Sign User Certificate with Sub-CA

This step uses the YubiKey - you'll be prompted for your PIN:

```bash
sca approve user
```

**Touch your YubiKey** if touch policy is enabled, and enter your PIN when prompted.

### 6.5 Verify User Certificate

```bash
sca display crt user
```

You should see:
- Subject: User details (CN=MyCompany User - johndoe)
- Issuer: Your Sub-CA
- Extended Key Usage: Client Authentication, Email Protection
- `CA:FALSE` in Basic Constraints

### 6.6 Verify Certificate Chain

```bash
# The certificate should chain back to the root CA
openssl verify \
  -CAfile ~/.sca/keys/mycompany/mycompany-ca-crt.pem \
  -untrusted ~/.sca/keys/mycompany/admin/mycompany-admin-subca-crt.pem \
  ~/.sca/keys/mycompany/admin/users/johndoe/mycompany-admin-johndoe-crt.pem
```

Expected output: `OK`

---

## Part 7: Export and Use

### 7.1 Export Certificate Bundle

```bash
sca export crt_pub_ssh user
```

`approve` already did this once; run it again whenever you need a fresh bundle.
It writes `~/.sca/transfer/mycompany-admin-johndoe-crt.pem.tgz`, which holds
the certificate (`-crt.pem`), public key (`-pub.pem`) and SSH public key
(`-pub.ssh`) of the user, the sub-CA and the root CA:

```bash
tar tzf ~/.sca/transfer/mycompany-admin-johndoe-crt.pem.tgz
```

The user's private key is not in the bundle. It stays in
`~/.sca/keys/mycompany/admin/users/johndoe/private/`.

### 7.2 Export PKCS#12 Bundle (for browsers/mobile)

```bash
sca export p12 user
```

You'll be prompted for a password to protect the P12 file.

To use it as a browser client certificate for mTLS, see
[Browser Client Certificates (mTLS)](procedures.md#browser-client-certificates-mtls).

### 7.3 List Created Certificates

```bash
sca list users
```

---

## Summary

You've successfully:

1. **Installed SCA** with YubiKey support
2. **Created a Root CA** (private key on disk)
3. **Created a Sub-CA** and stored it on YubiKey
4. **Issued a User Certificate** signed by the hardware-protected Sub-CA

### What's on disk vs YubiKey?

| Item | Location |
|------|----------|
| Root CA key | `~/.sca/keys/mycompany/private/mycompany-ca-key.pem` |
| Root CA cert | `~/.sca/keys/mycompany/mycompany-ca-crt.pem` |
| Sub-CA key | **YubiKey slot 9c** (not on disk after 5.8) |
| Sub-CA cert | YubiKey + `~/.sca/keys/mycompany/admin/mycompany-admin-subca-crt.pem` |
| User key | `~/.sca/keys/mycompany/admin/users/johndoe/private/mycompany-admin-johndoe-key.pem` |
| User cert | `~/.sca/keys/mycompany/admin/users/johndoe/mycompany-admin-johndoe-crt.pem` |

### Security achieved:

- Root CA can be moved to offline storage
- Sub-CA private key never leaves YubiKey hardware
- All certificate signing requires physical YubiKey + PIN
- Certificate chain provides proper trust hierarchy

---

## Next Steps

- [Issue Service Certificate](procedures.md#issue-service-certificate) - For HTTPS/TLS
- [SSH Integration](ssh-integration.md) - Use certificates for SSH
- [Air-Gapped Operations](air-gapped-operations.md) - Secure root CA on offline USB
- [YubiKey Setup](yubikey.md) - Advanced YubiKey configuration

---

## Troubleshooting

### YubiKey not detected

```bash
# Restart smart card daemon
sudo systemctl restart pcscd

# Check USB device
lsusb | grep Yubico
```

### Wrong PIN

After 3 failed attempts, PIN is locked. Use the stored PUK to unlock it:

```bash
sca security_key unblock_pin subca
```

### Certificate verification fails

Check the certificate chain:

```bash
sca display crt user | grep -E "(Issuer|Subject):"
sca display crt subca | grep -E "(Issuer|Subject):"
sca display crt ca | grep -E "(Issuer|Subject):"
```

### View YubiKey private key status

```bash
sca security_key verify subca
sca security_key verify ca  # if CA is on YubiKey
```

---

## Quick Reference

```bash
# Configuration
sca config set ca <name> "<caps_name>"
sca config set subca <subca> "<name>" "<surname>" "<given_name>" "<initials>"
sca config set user <user> "<name>" "<surname>" "<given_name>" "<initials>"
sca config get ca
sca config get subca
sca config get user
sca config get domain

# Create certificates
sca create key <entity>
sca create csr <entity>
sca approve <entity>    # also writes the certificate

# YubiKey operations
sca security_key info
sca security_key verify <entity>
sca security_key upload <entity> crt    # a certificate signed on another machine

# Display and export
sca display crt <entity>
sca export crt_pub_ssh <entity>
sca export p12 <entity>
```

Where `<entity>` is one of: `ca`, `subca`, `user`, `host`, `service`
