# YubiKey Setup

[← Back to README](../README.md)

Guide for configuring YubiKey hardware security keys for PKI operations.

## Overview

YubiKey provides hardware-based protection for private keys:

- Private keys are generated and stored on the device
- Keys cannot be extracted - signing happens on the YubiKey
- PIN protection prevents unauthorized use
- Physical presence required for operations

## Supported YubiKeys

| Model | PIV Support | Recommended |
|-------|-------------|-------------|
| YubiKey 5 series | Yes | Yes |
| YubiKey 4 series | Yes | Yes |
| YubiKey NEO | Yes | Limited (older) |
| Security Key | No | No |

The PIV (Personal Identity Verification) feature is required for certificate operations.
Security Key series devices can still be used for SSH as FIDO2 keys; see
[SSH with a YubiKey: Choosing a Method](ssh-yubikey-options.md).

## Prerequisites

### Install Required Packages

**Ubuntu/Debian:**
```bash
sudo apt install opensc pcscd yubico-piv-tool yubikey-manager
sudo systemctl enable pcscd
sudo systemctl start pcscd
```

**Fedora:**
```bash
sudo dnf install opensc pcsc-lite pcsc-lite-ccid yubico-piv-tool yubikey-manager
sudo systemctl enable --now pcscd.socket
```

**Or via SCA** on Ubuntu, Debian or Fedora (also installs `ykcs11`):
```bash
sca install --yubikey-support
```

On the air-gapped SCA USB stick, use `sca install --air-gapped --yubikey-support` instead.

`--yubikey-support` also installs `gnupg` and `scdaemon`. By default scdaemon
talks to the YubiKey over its own CCID driver and keeps it once anything has
run gpg. Then the PIV tools can't reach the key: `sca approve`,
`sca security_key verify` and `ykman piv` fail as if no YubiKey were plugged
in, until scdaemon exits. `sca install --yubikey-support` prints the
`~/.gnupg/scdaemon.conf` lines (`disable-ccid`, `pcsc-shared`) that let
scdaemon share the key through pcscd. To add them and restart scdaemon:

```bash
sca install --yubikey-support --configure-scdaemon
gpgconf --kill scdaemon
```

### Verify YubiKey Detection

```bash
# Using sca (recommended)
sca security_key info

# Or using ykman
ykman info
ykman piv info
```

`sca security_key info` lists the PIV slots, then a section each for the key
itself (model, serial, firmware and which applications are enabled), OpenPGP,
FIDO2 and OTP, so one command shows whether the key is detected and what is
set up on it. It asks for no PIN and changes nothing. Without `ykman` it shows
the PIV slots only, and names `sca install --yubikey-support`. Without the PIV
tools, or on a key with no smart-card interface (a Security Key series key, or
CCID turned off), the PIV section says why it was not read (`PIV: not read: ...`)
and the OpenPGP, FIDO2 and OTP sections are still shown.

## Initial Setup

### 1. Initialize YubiKey

First select the entity the YubiKey is for. Init writes the credentials to that entity's files, so it must come after `config set`:

```bash
sca config set subca admin "Jane Doe" Doe Jane J.D.
sca security_key init subca
```

Run `sca create key subca` after init, not before: `create key` uploads the new key with the management key init saves, so for an entity on a YubiKey it stops with a pointer to `sca security_key init <entity>` until init has run.

The `sca security_key init <entity>` command:
- Generates a random management key, PIN (6 digits) and PUK (8 digits). Nothing is prompted for.
- Replaces the factory defaults on the YubiKey with them
- Saves them to the entity's private folder (created if missing), e.g. for a sub-CA:
  ```
  ~/.sca/keys/<ca>/<subca>/private/<prefix>yubikey-pin.txt
  ~/.sca/keys/<ca>/<subca>/private/<prefix>yubikey-puk.txt
  ~/.sca/keys/<ca>/<subca>/private/<prefix>yubikey-key.txt   # management key
  ```

It refuses to run if those files already exist. To replace existing credentials, use `sca security_key init --roll-keys <entity>`; the old files are kept as `*.bak`. If the YubiKey was reset or replaced, the files no longer match it: run `sca security_key reset <entity>` (it erases the PIV keys and moves the files aside) or move them aside by hand, then run init again; the error message says which applies. Run init in an air-gapped environment.

Init supports `security_key_type` `yubikey` only. For a `pkcs11` token it refuses and changes nothing: set the PIN, PUK and management key with the token's own tools and write them to these files yourself.

**Back up the generated files offline!** You'll need:
- **PIN** - For daily signing operations; SCA reads it from the PIN file
- **PUK** - To unblock the PIN if it gets blocked
- **Management Key** - For administrative operations

### 2. Manual Initialization (Alternative)

If you prefer manual control:

```bash
# Generate random management key
MGMT_KEY=$(openssl rand -hex 24)

# Set management key
yubico-piv-tool -a set-mgm-key -n $MGMT_KEY

# Change PIN (from default 123456). sca security_key change_pin does this and
# writes the PIN file; by hand, write it yourself: printf '%s' <new-pin> > <pin-file>
yubico-piv-tool -a change-pin

# Change PUK (from default 12345678)
yubico-piv-tool -a change-puk
```

SCA does not see values set this way. Save them to the entity's
`<prefix>yubikey-{pin,puk,key}.txt` files listed above yourself, or `sca approve`
and `sca security_key verify` will fail.

## PIV Slots

YubiKey PIV has four standard slots plus 20 retired key slots:

| Slot | Name | Typical Use |
|------|------|-------------|
| 9a | Authentication | SSH, client auth ([TLS client certificate](procedures.md#client-certificate-on-a-yubikey)) |
| 9c | Digital Signature | Code signing, sub-CA |
| 9d | Key Management | Encryption |
| 9e | Card Authentication | Physical access |
| 82-95 | Retired Key Management | CA keys, key rotation |

For PKI sub-CA, we use slot **9c** (Digital Signature).
For root CA, we typically use slot **82** (Retired Key 1) to keep standard slots available.

View current slot status:
```bash
sca security_key info
```

## Upload Sub-CA to YubiKey

### Using SCA

There is nothing to run by hand in the usual flow: `sca create key subca`
uploads the new key to the sub-CA's slot, and `sca approve subca` uploads the
certificate when the YubiKey with the sub-CA's `security_key_id` is attached.
`create key` leaves a copy of the key in
`~/.sca/keys/<ca>/<subca>/private/<ca>-<subca>-subca-key.pem`: back it up
offline first, then delete it.

Run `sca security_key upload` yourself for a certificate signed on another
machine (`approve` then prints the command to run), for a second (backup)
YubiKey with `--device SERIAL`, or with `--force` to replace what a slot holds:

```bash
# A sub-CA certificate signed on the root CA machine
sca security_key upload subca crt
# A second (backup) YubiKey: the sub-CA's pin, puk and management key, then
# the key, then its certificate (see Backup key for the sub-CA below)
sca security_key init --backup --device SERIAL subca
sca security_key upload --device SERIAL subca key
sca security_key upload --device SERIAL subca crt
# Replace the key in the sub-CA's slot
sca security_key upload --force subca key
```

### Manual Upload

If you deleted the key file after backing it up, restore it from the offline
backup first, and delete it again once the upload works (see
[Start over on a YubiKey](#start-over-on-a-yubikey)).

```bash
# Import private key to slot 9c
yubico-piv-tool -a import-key -s 9c \
  -i ~/.sca/keys/<ca>/<subca>/private/<ca>-<subca>-subca-key.pem

# Import certificate to slot 9c
yubico-piv-tool -a import-certificate -s 9c \
  -i ~/.sca/keys/<ca>/<subca>/<ca>-<subca>-subca-crt.pem
```

## Using YubiKey for Signing

### OpenSSL with PKCS#11 ENGINE

The YubiKey appears as a PKCS#11 token. SCA uses the OpenSSL ENGINE API
(`engine_pkcs11.so` from libp11) to access keys stored on the YubiKey:

```bash
# Sign a CSR with the key in slot 9c of the YubiKey with serial 12345678,
# through the ykcs11 module
PKCS11_MODULE_PATH=/usr/lib/x86_64-linux-gnu/libykcs11.so \
openssl x509 -req -in service.csr \
  -engine pkcs11 -keyform engine \
  -keyfile "pkcs11:token=YubiKey%20PIV%20%2312345678;id=%02;type=private" \
  -out service.crt
```

The PKCS#11 engine is configured via the `[engine_section]` in the OpenSSL
configuration file generated by `sca config create`.

### SCA Handles This Automatically

When you run `sca approve service`, it:
1. Detects the YubiKey
2. Uses the PKCS#11 engine with PIN from file
3. Prompts for touch (if touch policy is set)
4. Signs the CSR

> **Automated:** the hardware test `tests/hw/sca_piv_ca.sh` covers this for a sub-CA key in slot 9c with touch policy `never`. Rerun it with
> `yubikey-fixture run tests/hw/sca_piv_ca.sh <sha> <slot>` (or all hardware tests with `make check-hw`), see
> [Fixture broker](../tools/yubikey-touch/README.md#fixture-broker).

## View YubiKey Certificates

```bash
# View all slots and certificates (recommended)
sca security_key info

# Display certificate details directly from YubiKey
sca display crt --from-security-key subca
sca display crt --from-security-key ca

# Extract certificate to disk
sca security_key get_crt subca

# Using yubico-piv-tool (low-level)
yubico-piv-tool -a read-certificate -s 9c
```

The PIV section of `sca security_key info` starts with the PIN and PUK tries
left, and names what to run next: `sca security_key init` while the PIN, PUK
or management key is still the factory default,
`sca security_key unblock_pin` for a blocked PIN, and `sca security_key reset`
when the PUK is blocked too (a reset erases every PIV key and certificate).
Then it lists every slot that holds a key or a certificate (9a, 9c, 9d, 9e
and the retired slots 82 to 95), each labelled with the sca entities
configured for it:

```
Slot 9c (Digital Signature) - subca:
  Subject:   MyCompany SubCA - admin
  Expires:   Jan 21 19:16:13 2036 GMT
  Algorithm: rsaEncryption
  Key:       present, RSA2048
  Policies:  PIN once, touch always

Slot 95 (Retired Key 20):
  Certificate: none
  Key:       present, ECCP256
  Policies:  PIN never, touch never
```

The `Policies:` line shows whether a `yubikey_pin_policy` or
`yubikey_touch_policy` set with `sca config set` took effect on the key. The
key and its policies are read with ykman, from firmware 5.3 on; older
firmware shows `(not reported by this firmware)`. Without ykman, only the
PIN tries and the slots with a certificate are shown. Nothing asks for the
PIN or spends a try.

After the PIV slots, `sca security_key info` shows the rest of the key:

- **OpenPGP:** the PIN tries left (user, reset code, admin), which slots hold
  a key with its fingerprint and touch policy (ykman 5.6 and later; older
  ykman shows the touch policies only), and what to run next:
  `sca security_key openpgp_unblock_pin` for a blocked user PIN (to change
  one you know, use `sca security_key openpgp_change_pin`),
  `sca security_key openpgp_reset` for a blocked admin PIN, or
  `sca security_key openpgp_init` then `sca security_key openpgp_key` for a
  card with no keys.
- **FIDO2:** whether a PIN is set and its tries left, with
  `sca security_key fido2_init` when none is set. The passkeys and `-sk` SSH
  keys are not listed, because that needs the PIN: run
  `sca security_key fido2_credentials list --device SERIAL`
  (see [Managing passkeys and resident keys](#managing-passkeys-and-resident-keys)).
  A last line, `sudo with a touch:`, says whether sudo on this computer takes
  a touch of this key (`on for this key`, `registered, not on` or `off`), with
  the `sca security_key fido2_login` step to take next
  (see [sudo with a touch](#sudo-with-a-touch)). It needs no PIN, touch or sudo.
- **OTP:** whether slots 1 and 2 are programmed, with
  `sca security_key otp_chalresp setup` when slot 2 is empty.

An application that is disabled or not on the key is reported as such.

## Verify Private Key Presence

To confirm a private key is present and working on the YubiKey:

```bash
sca security_key verify subca
sca security_key verify ca
```

This performs a test signing operation to verify the key is functional.
Note: Tools like `ykman piv info` may incorrectly report "Private key: Not present"
even when keys exist - use `sca security_key verify` for reliable detection.

> **Automated:** the hardware test `tests/hw/sca_piv_ca.sh` covers `verify subca`, also while the PIN is blocked. Rerun it with
> `yubikey-fixture run tests/hw/sca_piv_ca.sh <sha> <slot>` (or all hardware tests with `make check-hw`), see
> [Fixture broker](../tools/yubikey-touch/README.md#fixture-broker).

`verify` loads the YubiKey PKCS#11 module from the `ykcs11_module` setting in
`~/.sca/config/sca.config`. `sca config create` sets its default to the
libykcs11 found on this host, or to `/usr/lib/<triplet>/libykcs11.so` for this
host's architecture (see [Library Paths](configuration.md#library-paths)).
If that file is missing, `verify` searches the same folders: `/usr/lib/<triplet>`,
`/usr/lib64`, `/usr/lib`, `/usr/local/lib`, Homebrew and Nix profiles.
If your libykcs11 is somewhere else, set `ykcs11_module` to its full path.
Run with `-d` to see which module was used.

## PIN Management

> **Warning:** SCA reads the PIN from the entity's PIN file
> (`<prefix>yubikey-pin.txt`, see [Initialize YubiKey](#1-initialize-yubikey)).
> Changing or unblocking the PIN with `yubico-piv-tool` or `ykman` does not update
> that file. Afterwards `sca approve` and `sca security_key verify` present the old
> PIN, fail, and use up PIN retries until the PIN is blocked. Change it with
> `sca security_key change_pin <entity>` (below), which updates the PIN file; if
> you do change the PIN by hand, write the new PIN into the PIN file straight
> away (no trailing newline: `printf '%s' <new-pin> > <pin-file>`).

`sca security_key init`, `change_pin`, `unblock_pin`, `upload` and `verify` never put the PIN,
PUK or management key on a command line, where any local user could read it
with `ps`. They pass them to `yubico-piv-tool` on stdin (`--stdin-input`, in
yubico-piv-tool 1.4.3 and newer), and to `pkcs11-tool` in its environment
(`--pin env:NAME`, in OpenSC 0.15.0 and newer), which only your user and root
can read. With an older tool these commands stop with an error before they
touch the key.

### Change PIN

`sca security_key init` sets a random PIN. To set one you choose, for example a
PIN you can remember for the `user` key you type it for:

```bash
sca security_key change_pin                     # the user's PIN; the new one is typed twice
sca security_key change_pin subca               # the sub-CA's key
sca security_key change_pin --new-pin-file new-pin.txt subca && rm new-pin.txt
sca security_key change_pin --no-pin-file user  # remove the PIN file: type the PIN each time
```

- The current PIN comes from the entity's PIN file, or is asked for when there
  is none. The new PIN is 6 to 8 printable characters with no spaces, and is
  checked before the key is touched.
- The PIN tries left are read first. With one or none left nothing is tried,
  and it points to `unblock_pin`. The current PIN is tried once; if the key
  refuses it, every PIN file is left as it was.
- Once the key has taken the new PIN, it is written to the PIN file (mode 0600).
- The PIN belongs to the YubiKey, not to the entity. When several entities are
  configured with the same `security_key_id`, every PIN file that held the old
  PIN gets the new one; a PIN file with another value is left alone and named in
  a warning.
- `--no-pin-file` removes the entity's PIN file instead. `approve`, `create crt`,
  `security_key verify` and `piv_ssh setup --agent` then ask for the PIN, and
  fail where there is no terminal. It is refused for `ca` and `subca`.
- `--device SERIAL` with a backup key of the entity is refused, with nothing
  changed. Every key of an entity shares its one PIN file (see
  [Backup key for the sub-CA (PIV)](#backup-key-for-the-sub-ca-piv)),
  so change the configured key first (`sca security_key change_pin <entity>`),
  then set the same PIN on each backup with
  `sca security_key unblock_pin --device SERIAL <entity>`.

By hand, the PIN file is not updated, so write the new PIN to it straight away
(no trailing newline: `printf '%s' <new-pin> > <pin-file>`):

```bash
yubico-piv-tool -a change-pin
# or
ykman piv access change-pin
```

### Unblock PIN (using PUK)

After 3 wrong PIN attempts, the PIN is blocked. `sca` unblocks it with the PUK
stored by `sca security_key init`, and writes the new PIN to the PIN file:

```bash
sca security_key unblock_pin subca             # sets a new random PIN
sca security_key unblock_pin --keep-pin subca  # sets the PIN in the PIN file again
```

`--device SERIAL` with a serial other than the entity's `security_key_id`
reaches a backup key. It always sets the PIN already in the PIN file there, as
`--keep-pin` does, and leaves the file alone, so the backup and the configured
key keep the same PIN. `unblock_pin` works whether or not the PIN is blocked,
so it is also how a backup key gets the entity's PIN.

The PUK is tried once. If it is refused, the command stops, leaves the PIN file
as it was and says how many PUK retries remain (`ykman piv info` shows them
too). After 3 wrong PUK attempts the PUK is blocked as well, and only a reset
of the PIV application is left (below).

> **Automated:** the hardware test `tests/hw/sca_piv_ca.sh` covers `unblock_pin subca` after the PIN is blocked. Rerun it with
> `yubikey-fixture run tests/hw/sca_piv_ca.sh <sha> <slot>` (or all hardware tests with `make check-hw`), see
> [Fixture broker](../tools/yubikey-touch/README.md#fixture-broker).

### Reset PIV (Emergency)

**WARNING:** This destroys every PIV key and certificate on the YubiKey,
including other entities' keys on the same key!

```bash
sca security_key reset subca
```

It works whether or not the PIN and PUK are blocked, and when the management
key is lost. (`yubico-piv-tool -a reset` only works once the PIN and the PUK
are both blocked.) It shows the key's serial and its PIV contents, and asks you
to type the serial; in a script, with no terminal, pass `--yes` instead. The
OpenPGP, FIDO2 and OTP applications are not touched. See
[Start over on a YubiKey](#start-over-on-a-yubikey) for what to do next.

### Start over on a YubiKey

When a PIV setup has gone wrong (PIN and PUK blocked, management key lost, or a
key to be reused for another entity), reset it and set it up again. To put the
same sub-CA key back, first restore its key file from your offline backup (here
the USB stick from [demo walkthrough › 5.8](demo-walkthrough.md#58-back-up-then-delete-the-local-private-key),
mounted at `/mnt/secret`), before `reset`, so that `reset` prints the steps for
the same key:

```bash
install -m 0600 /mnt/secret/keys/<ca>/<subca>/private/<ca>-<subca>-subca-key.pem \
  ~/.sca/keys/<ca>/<subca>/private/
sca security_key reset subca      # type the serial to confirm
sca security_key init subca       # new random PIN, PUK and management key
sca security_key upload subca key # the same key, from the restored key file
sca security_key upload subca crt # and its certificate, which stays valid
sca security_key verify subca
# once verify passes, delete the key file again (rm on macOS, which has no shred)
shred -u ~/.sca/keys/<ca>/<subca>/private/<ca>-<subca>-subca-key.pem
```

`reset` renames the entity's old management key, PIN and PUK files to
`<file>.reset-<timestamp>.bak` (mode 0600) rather than deleting them, so that
`init` starts from the factory defaults. Other entities configured with the
same key lose their PIV keys too; `reset` lists them, and leaves their files
alone.

The same key can be put back only from its key file (`sca create key` writes
`<prefix>key.pem` under the entity's `private/` folder), or from your offline
backup of that file. Then its certificate goes back with it: no new CSR or
revoke is needed. `reset` prints these steps, with the key file's path to
restore it to when it is not there.

If you have neither the key file nor a backup of it, or you want a new key
anyway, the old certificate is of no further use: make a new key and CSR, and
have it approved.

```bash
sca create key --force subca      # --force moves an old key.pem aside
sca create csr --force subca
```

For a CA or sub-CA, `create key --force` moves its `newcerts` folder, the
copies of the certificates it has issued, aside to
`newcerts.<UTC timestamp>.bak`, and starts an empty one. Keep the old folder:
it is where to revoke those certificates from when their own files are gone. The database (`db.txt`) is kept as it is.

For a sub-CA, revoke the old certificate on the root CA **before** you approve
the new CSR there: `sca revoke subca` revokes the certificate file the root CA
holds, and approving the new CSR replaces it.

```bash
sca revoke subca                  # on the root CA: the old sub-CA certificate
sca approve --force subca         # then the new CSR, in place of the old certificate
```

## Multiple YubiKeys

For backup or multiple administrators:

### Identify Keys

```bash
# Get serial number
sca security_key id
# or
ykman info | grep Serial
```

### Wait for Specific Key

```bash
# Wait for the sub-CA's key, or a specific one by serial
sca security_key wait_for subca
sca security_key wait_for --device 12345678 subca

# In scripts: stdin is not a terminal, so it gives up after 10 s by default.
# Set the limit with --timeout (or security_key_wait_timeout); 0 waits forever.
sca security_key wait_for --timeout 30 subca
```

### Backup key for the sub-CA (PIV)

An entity has one PIN file, one PUK file and one management key file, and
every key of the entity (the configured `security_key_id` and its backups)
must hold those same values: `sca approve` and `sca create crt` log in with the
PIN file whichever key they sign with. Set `<entity>_security_key_id`
(`sca security_key init` records it), so sca can tell the configured key from a
backup.

Start with a backup key that still has its factory PIN, PUK and management
key, and the sub-CA's own key already set up (`sca security_key init subca`).
With the backup key attached:

```bash
# Set the sub-CA's PIN, PUK and management key (from its files) on the backup key
sca security_key init --backup --device SERIAL subca
# Restore the sub-CA key file from the offline backup if you deleted it, then
sca security_key upload --device SERIAL subca key
sca security_key upload --device SERIAL subca crt
# Check that the backup key signs
sca security_key verify --device SERIAL subca
# Delete the restored key file again
```

`init --backup` reads the files and never writes one, and it leaves
`subca_security_key_id` naming the sub-CA's own key. It refuses a key that
doesn't have its factory values (or whose firmware, older than 5.3, can't say).
To start such a key over, reset its PIV application with
`sca security_key reset --device SERIAL subca`, which erases every PIV key and
certificate on it. For a backup key it keeps the sub-CA's PIN, PUK and
management key files as they are, since the configured key still has those
values, and prints the steps to set the backup up again.

To roll the values, roll the configured key (`sca security_key init
--roll-keys subca`), then reset each backup's PIV application and set it up
again as above. `--roll-keys --device` with a backup's serial is refused,
since the new values would not be on the configured key. To set the PIN from
the PIN file on a backup key, `sca security_key unblock_pin --device SERIAL
subca` keeps the PIN file as it is.

Without a `security_key_id`, sca can't tell a backup from the configured key,
and `unblock_pin --device`, `init --roll-keys --device` and `change_pin --device`
write the backup's new values to the files, and `reset --device` moves the
files aside.

### Signing with several keys attached

With two YubiKeys plugged in (a personal key next to the sub-CA's, say), a key
in the same slot can be on both. `sca approve`, `sca create crt`, `sca create
csr`, `sca create crl` and `sca revoke` therefore always name the key they sign
with:

- the one `--device SERIAL` names, else
- the one in the signing entity's `security_key_id`, else
- the only YubiKey attached.

With more than one attached and neither set, the command lists the attached
serials and stops before any PIN is sent, so the other key's PIN retries are
never spent. A `--device` that isn't attached is refused the same way.
`sca security_key init <entity>` records the serial of the key it initialised
as the entity's `security_key_id` when none is set, so the sub-CA's key is
usually named already.

```bash
# set it once for the sub-CA ...
sca config set subca security_key_id 12345678
sca approve user

# ... or name it for one run (it wins over security_key_id)
sca approve --device 12345678 user
sca revoke --device 12345678 user     # the regenerated CRL too
```

`--device` names the key of the entity that signs: the `--sign-by` entity for
`approve`, `create crt` and `revoke`, and the entity itself for `create csr`
and `create crl`. `sca create key --device SERIAL` uploads the new key to that
key.

SCA signs with a YubiKey through the ykcs11 module (`ykcs11_module`, from
yubico-piv-tool), which labels each key's token `YubiKey PIV #<serial>`; the
PKCS#11 URI names that token. Telling keys apart by serial needs `ykman`.

## Challenge-response

A YubiKey's OTP application can answer an HMAC-SHA1 challenge with a secret it keeps. [KeePassXC](https://keepassxc.org/docs/) uses it to unlock a database, [pam_yubico](https://developers.yubico.com/yubico-pam/Authentication_Using_Challenge-Response.html) for local login, and some disk unlock scripts use it too. This has nothing to do with PIV or the sca configuration.

By convention challenge-response goes in **slot 2**: slot 1 holds Yubico OTP from the factory (the code a short touch types). `sca security_key otp_chalresp` programs slot 2 only.

```bash
# program a new random secret into slot 2, and keep it in a file
sca security_key otp_chalresp setup --device 12345678
# program the same secret into the backup key
sca security_key otp_chalresp backup --device 87654321 \
  --secret-file ~/.sca/private/yubikey-12345678-chalresp.txt
# both keys must give the same response
sca security_key otp_chalresp test --device 12345678
sca security_key otp_chalresp test --device 87654321
```

- **Touch:** no touch is required by default. `--touch` requires one for every response, so malware on the computer can't query the key unnoticed. Pass the same choice to `backup` as to `setup`.
- **Backup:** program a second key before relying on the first. The secret can't be read back from a key, so `setup` writes it to `~/.sca/private/yubikey-<serial>-chalresp.txt` (mode 600). Run `backup` with it, then delete the file or move it to the air-gapped stick. Without a backup key, losing the key means losing whatever it unlocks.
- **Replacing:** `setup` and `backup` refuse a slot 2 that is already programmed. `-f` replaces it, and the old secret is gone for good: a database or login that used it stops working.
- The secret is handed to `ykman` on stdin: it never appears on a command line, in `~/.sca/log` or in the output. A slot protected by an OTP access code is not supported.

## TOTP codes

A YubiKey's OATH application keeps TOTP accounts: the six-digit two-factor codes a website asks for after the password. The secret stays on the key, so a phone or a computer that is lost or broken into doesn't give the codes away. Yubico Authenticator and `ykman` read the codes. This has nothing to do with PIV or the sca configuration.

When a website shows its QR code, choose "can't scan it?" (or similar) to see the secret, or decode the QR code into its `otpauth://` URI. Add the account to two keys at once:

```bash
# type or paste the base32 secret or the otpauth:// URI when asked (it isn't echoed)
sca security_key oath add --device 12345678 --backup-device 87654321 \
  --issuer GitHub alice
sca security_key oath list --device 12345678     # GitHub:alice
sca security_key oath code --device 87654321 GitHub:alice
sca security_key oath delete --device 12345678 GitHub:alice
```

- **Backup:** `--backup-device` writes the same account to the second key and checks that both keys give the same code. Without a backup key, losing the key locks you out of every account on it. The secret can't be read back from a key: once both keys have it, destroy its source (the QR code screenshot, the file) or keep it offline.
- **Input:** the secret is read hidden from the terminal, or from a file with `--secret-file FILE` (mode 600; sca warns if others can read it). It is never an option value, and never appears on a command line, in `~/.sca/log` or in the output. A URI's label, issuer, algorithm, digits and period are used; `NAME` and `--issuer` replace its name and issuer. Only TOTP is supported: HOTP counters on two keys drift apart.
- **Touch:** no touch is required by default. `--touch` requires one for every code. `code` without a `NAME` shows such accounts without a code.
- **Period:** an account with a period other than 30 s (a URI's `period=60`) is stored and listed with it in front: `60/GitHub:alice`. `code` and `delete` take the name with or without it.
- **Replacing:** `add` refuses an account that exists on either key. `-f` replaces it, and the old secret is gone from that key. `delete` asks first (`-f` without a terminal), and only removes the account from the one key.
- **Password:** if the OATH application has a password (`ykman oath access change`), sca never handles it: `ykman` asks for it on the terminal, possibly more than once, and without a terminal sca refuses.

## FIDO2 and passkeys

A YubiKey's FIDO2 application holds passkeys (WebAuthn logins on websites) and FIDO2 SSH keys (`sca security_key fido2_ssh`). The **FIDO2 PIN** protects them: a website or ssh-keygen asks for it before using a passkey, a resident `-sk` SSH key, or a key created with `verify-required`, and a resident key can't be created or listed without it. It is separate from the PIV PIN and the OpenPGP PINs, and a new YubiKey has none.

```bash
sca install --fido2                    # ykman and libfido2 (Ubuntu/Debian)
sca security_key fido2_init            # set the FIDO2 PIN, typed twice
sca security_key fido2_init --change   # change it later: the current PIN, then a new one
ykman fido info                        # whether a PIN is set, and the tries left
```

- `fido2_init` needs no sca configuration. With a PIN already set and no `--change`, it says so and changes nothing. It picks the key as the other `security_key` commands do (`--device SERIAL` when more than one is attached); a Security Key series key, which often has no serial, works when it is the only key plugged in.
- The PIN is 4 to 63 bytes long, on one line. For unattended use, read it from a file with `--new-pin-file` (and `--current-pin-file` with `--change`); it is never taken as an option value, and never appears on a command line, in `~/.sca/log` or in the output. sca does not store it.
- 8 wrong tries in a row block FIDO2 (after 3 in a row, unplug and replug the key to try again). `fido2_init --change` tries nothing when one try is left.

### Managing passkeys and resident keys

A YubiKey holds a limited number of passkeys and resident `-sk` SSH keys (25 on firmware before 5.7, 100 from 5.7). To see them, retire an old SSH key, remove a passkey for a site you left, or make room, list them and delete one at a time. Both ask for the FIDO2 PIN:

```bash
sca security_key fido2_credentials list                 # ID, relying party, user name; the room left
sca security_key fido2_credentials delete 3f2a91c0      # the start of an ID from the list; asks first
```

- `list` shows each credential's short ID (the shortest start that no other ID shares, at least 8 hex characters), its relying party (a website, or `ssh:NAME` for an SSH key) and its user name, then how many more fit on the key. For an `ssh:NAME` key it names the `~/.ssh/id_ed25519_sk_rk_NAME` or `id_ecdsa_sk_rk_NAME` file when one exists: the match is by name only.
- `delete` takes the start of a credential ID that matches exactly one credential, shows it and asks `delete it? [y/N]`. `-f` deletes without asking, and is required without a terminal. Deleting an SSH key makes its `~/.ssh` file and its lines in the servers' `authorized_keys` useless: remove them yourself, sca deletes no file. Deleting a passkey stops it logging in to its website; register the key again there if you need it.
- Like `fido2_init`, both pick the key with `--device SERIAL` when more than one is attached, need no sca configuration, read the PIN from `--pin-file FILE` for unattended use (never from an option value, a command line or the log), and try nothing when no PIN is set, when it is blocked or when one try is left.
- They need ykman 5 or newer (`sca install --fido2`): ykman 4 can't show the full credential IDs.

**Reset.** A blocked FIDO2 PIN, or a forgotten one, only comes back with a reset of the FIDO2 application:

```bash
sca security_key fido2_reset --device 12345678   # type the serial to confirm, then re-plug and touch the key
sca security_key fido2_init --device 12345678    # a new FIDO2 PIN
```

It deletes everything FIDO2 on the key: every passkey, every resident and non-resident `-sk` SSH key it made (their `~/.ssh` files stop working), and the PIN. Websites and servers that know those keys must be set up again. It touches nothing else: the PIV keys and certificates, the OpenPGP keys and the OTP slots stay. The YubiKey accepts a reset only within a few seconds of being plugged in, and it must be confirmed with a touch: `fido2_reset` shows what is on the key and the `~/.ssh` key files that may stop working, asks for the serial, then hands over to ykman, which asks for the re-plug and the touch. ykman resets FIDO2 only with one YubiKey connected, so unplug the others first.

By hand, with only that key plugged in: `ykman --device 12345678 fido reset`.

### sudo with a touch

On Linux, pam_u2f lets `sudo` take a touch of the YubiKey instead of your password. `sca security_key fido2_login` registers your keys and adds pam_u2f to `/etc/pam.d/sudo`, as a `sufficient` rule: with no key plugged in, or a wrong one, sudo asks for the password as before. It needs no sca configuration.

```bash
sca install --fido2                                 # pam_u2f and pamu2fcfg (Ubuntu/Debian, Fedora), and ykman
sca security_key fido2_login register               # only that key plugged in: touch it when it blinks
sca security_key fido2_login register --backup      # then only the backup key plugged in
sca security_key fido2_login enable sudo            # shows the change, asks, backs the file up
sudo -k; sudo true                                  # touch the key
sca security_key fido2_login status                 # the keys registered, and what sudo uses
sca security_key fido2_login disable sudo           # back to the password only
```

- `register` runs `pamu2fcfg`, which asks for the touch, and adds the key to `~/.config/Yubico/u2f_keys`, pam_u2f's default mapping file, on your user's line. Only one YubiKey may be plugged in, as pamu2fcfg can't choose one. The first key is registered without `--backup` and each further one with it. sca remembers the serial of each key it registers (`~/.sca/fido2_login/registered`) and refuses to register one twice; it can't recognise a key you registered by hand.
- `--pin` makes sudo ask for the FIDO2 PIN as well as the touch (`+pin` in the mapping file). The key needs a FIDO2 PIN (`sca security_key fido2_init`), and pamu2fcfg asks for it at registration, on the terminal: sca never sees it.
- The mapping file decides which keys can sudo as you. sca refuses to write it when it, or `~/.config/Yubico`, is a symlink or owned by another user. `XDG_CONFIG_HOME` is not followed, as sudo usually drops it.
- Both pamu2fcfg and pam_u2f use the default origin, `pam://` followed by the host name. **After you change the host name, register your keys again** (remove the old line from `~/.config/Yubico/u2f_keys` first); until then sudo asks for the password.
- `enable sudo` inserts these two lines before the first `auth` rule (`@include common-auth` on Debian and Ubuntu, `auth include system-auth` on Fedora), after printing the change as a diff and asking (`-f` skips the question, and is needed without a terminal):

  ```text
  # added by sca security_key fido2_login enable sudo
  auth       sufficient   pam_u2f.so cue
  ```

  It refuses when no key is registered, when `pam_u2f.so` is not installed (a rule naming a missing module can break sudo), when the file already has a pam_u2f line, and on a layout it doesn't know. `disable sudo` removes exactly these two lines, and leaves a line you edited for you to remove by hand.
- Both copy the file first to `/etc/pam.d/sudo.sca-backup-<UTC time>` and print its name. To undo by hand, from a root shell: `cp -p /etc/pam.d/sudo.sca-backup-<time> /etc/pam.d/sudo`. Delete the backups once sudo works.

**The login screen and the console** are not changed by sca. To use the key there too, add the same `auth       sufficient   pam_u2f.so cue` line by hand, before the first `auth` rule (or `@include common-auth`), in `/etc/pam.d/gdm-password` (GNOME) or `/etc/pam.d/login` (the text console). Keep a root shell open while you test it, so that a mistake can't lock you out, and test with the key plugged in and with it unplugged.

Registering a key and the sudo touch need a person at the key, so the team's tests don't cover them: they test `register` with a stand-in pamu2fcfg, and `enable`/`disable` on copies of the Debian and Fedora files. `make check-pam` also runs `enable`/`disable` against a real sudo and pam_u2f, with no key attached, in Ubuntu, Debian and Fedora containers, and checks that the password still works (see CONTRIBUTING.md).

## Troubleshooting

### YubiKey Not Detected

```bash
# Check pcscd is running
sudo systemctl status pcscd

# Restart pcscd
sudo systemctl restart pcscd

# Check USB device
lsusb | grep Yubico
```

### Wrong PIN Entered

After 3 failures, PIN is locked. Unblock it with the stored PUK; see
[Unblock PIN](#unblock-pin-using-puk):

```bash
sca security_key unblock_pin subca
```

### PKCS#11 Module Not Found

`create csr`, `create crt`, `create crl` and `revoke` sign with a YubiKey's key
through the ykcs11 module (`ykcs11_module`), the same one `security_key verify`
uses: it shows a key before its slot holds a certificate, which a CSR never has.
Other PKCS#11 tokens (`security_key_type pkcs11`) go through the OpenSC module
(`opensc_pkcs11_module`). If the configured file is missing, this host's
library folders are searched first (see [Library Paths](configuration.md#library-paths)).
If the module is in none of them, find the correct path and set it in
`~/.sca/config/sca.config`:

```bash
find /usr -name "libykcs11.so*" 2>/dev/null
find /usr -name "opensc-pkcs11.so" 2>/dev/null
```

Common locations:
- `/usr/lib/x86_64-linux-gnu/opensc-pkcs11.so` (Debian/Ubuntu)
- `/usr/lib64/opensc-pkcs11.so` (RHEL/CentOS)

### Permission Denied

Add user to required groups:

```bash
sudo usermod -aG plugdev $USER
# Log out and back in
```

## Security Best Practices

1. **Use strong PIN** - At least 6 digits, avoid patterns
2. **Store PUK securely** - Different location than YubiKey
3. **Store management key offline** - Only needed for administrative tasks
4. **Enable touch policy** - Require physical touch for each operation
5. **Keep backup YubiKey** - In case of loss or failure

### Enable Touch Policy

A PIV slot's PIN and touch policies are written into the slot when the key is
imported, and can't be changed afterwards without importing the key again.
`sca security_key upload <entity> key` (which `sca create key` runs for an
entity with `use_security_key` set to `true`) imports it with the entity's
`yubikey_pin_policy` and `yubikey_touch_policy` settings. So set the policy
first, then upload the key:

```bash
sca config set subca yubikey_touch_policy cached
sca create key subca               # a new key: uploaded with the policy
# or, for a key already in the slot, import it again from its key file
# (restore it from the offline backup first, see Start over on a YubiKey)
sca security_key upload --force subca key
```

See [Start over on a YubiKey](#start-over-on-a-yubikey) for restoring the key
file. A backup key gets the policy at its own
`sca security_key upload --device SERIAL subca key` (see
[Backup key for the sub-CA (PIV)](#backup-key-for-the-sub-ca-piv)), so set
it before that too. To check the result,
`ykman --device SERIAL piv keys info 9c` prints the slot's PIN policy and
touch policy (YubiKey firmware 5.3 and later).

Defaults in a new config:

| Entity | `yubikey_pin_policy` | `yubikey_touch_policy` |
|--------|----------------------|------------------------|
| `ca` | `always` | `always` |
| `subca` | `once` | `always` |
| `user` | `never` | `always` |
| `host`, `service` | `never` | `never` |

The sub-CA already needs a touch for every signature by default; set
`cached` only to sign several certificates with one touch.

Touch policies:
- `never` - No touch required
- `always` - Touch for every operation
- `cached` - Touch once, cached for 15 seconds

PIN policies:
- `never` - No PIN required
- `once` - PIN once per session
- `always` - PIN for every operation

`sca config set` refuses any other value.

To test with a touch policy without someone at the desk, the [YubiKey touch fixture](../tools/yubikey-touch/README.md)
touches a test key on command. Never use it with a key that protects anything real.

## References

- [Yubico PIV Introduction](https://developers.yubico.com/yubico-piv-tool/YubiKey_PIV_introduction.html)
- [PIV Certificate Authority Guide](https://developers.yubico.com/PIV/Guides/Certificate_authority.html)
- [YubiKey Manager Documentation](https://docs.yubico.com/software/yubikey/tools/ykman/)

---

## See Also

- [Command Reference](commands.md) - Command reference
- [Procedures](procedures.md) - Step-by-step guides
- [SSH Integration](ssh-integration.md) - Use YubiKey for SSH
- [SSH with a YubiKey: Choosing a Method](ssh-yubikey-options.md) - PIV vs OpenPGP vs FIDO2 for SSH
- [GPG with a YubiKey](gpg-yubikey.md) - Signing, encryption and Git commit signing with the OpenPGP applet
- [YubiKey touch fixture](../tools/yubikey-touch/README.md) - Touch test keys on command, for unattended tests
