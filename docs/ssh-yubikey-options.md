# SSH with a YubiKey: Choosing a Method

[← Back to README](../README.md)

A YubiKey can hold an SSH key in three different ways. SCA covers all three
(PIV, OpenPGP and FIDO2); this page explains them so you can pick the right one.

| Method | YubiKey applet | Agent | Covered by SCA |
|--------|----------------|-------|----------------|
| **PIV via PKCS#11** | PIV | `ssh-agent` with `ykcs11`/OpenSC | Key setup: yes, `sca security_key piv_ssh`, see [SSH Integration](ssh-integration.md). SSH certificates: yes, `sca create ssh_crt --pub` |
| **OpenPGP authentication subkey** | OpenPGP | `gpg-agent` | Key setup: yes, `sca security_key openpgp_ssh`, see [below](#openpgp-gpg-agent-ssh). SSH certificates: yes, `sca create ssh_crt --pub` |
| **FIDO2 security key (`-sk`)** | FIDO2 / U2F | `ssh-agent` (OpenSSH built in) | Key setup: yes, `sca security_key fido2_ssh`, see [below](#fido2-ssh--sk-keys). SSH certificates: yes, `sca create ssh_crt --pub` |

> **Testing status.** The OpenPGP steps with `sca security_key openpgp_ssh`
> (an [A] key on the card, `ssh-add -L` and an `ssh-keygen -Y sign` through
> `gpg-agent`) have been run on a YubiKey 5 with GnuPG 2.4 on Debian by
> [`tests/hw/openpgp.sh`](../tests/hw/openpgp.sh), and the PIV steps with
> `sca security_key piv_ssh` (`public_key` from slot 9a, `setup --agent` and an
> `ssh-keygen -Y sign` through `ssh-agent`, touch policy `never`) by
> [`tests/hw/piv_ssh.sh`](../tests/hw/piv_ssh.sh), and the FIDO2 PIN with
> `sca security_key fido2_init` by
> [`tests/hw/fido2_init.sh`](../tests/hw/fido2_init.sh); see
> [Tested on](#tested-on) at the bottom. The rest of the page was checked
> against the OpenSSH, GnuPG and `ykman` documentation but **not yet run on
> hardware**: creating FIDO2 keys (it needs a touch), restoring and using a
> resident FIDO2 key (`fido2_ssh restore`, `fido2_git`), PIV and OpenPGP with
> a touch policy that needs a touch, logging in to a server, and OpenSSH
> certificates with `sca create ssh_crt`.

## Choosing a Method

### Comparison

| | PIV (PKCS#11) | OpenPGP (gpg-agent) | FIDO2 (`ed25519-sk` / `ecdsa-sk`) |
|---|---|---|---|
| **YubiKey models** | YubiKey 4, 5 (incl. FIPS), NEO. **Not** the Security Key series | YubiKey 4, 5 (incl. FIPS), NEO. **Not** the Security Key series | `ecdsa-sk`: any FIDO U2F/FIDO2 key, including the Security Key series. `ed25519-sk`: firmware 5.2.3+. Resident keys need FIDO2 (YubiKey 5 or Security Key series) |
| **Key algorithms on the device** | RSA 2048, ECC P-256/P-384 (more on firmware 5.7+) | RSA 2048/4096; ed25519/cv25519 on firmware 5.2.3+ | ECDSA P-256, Ed25519 |
| **Private key stays on device** | Yes | Yes (if generated on card; `keytocard` moves it and removes the local copy on `save`) | Yes |
| **Portable to a new machine** | Yes: the public key is read from the card | Yes: on the new machine run `sca security_key openpgp_key use_card --import FILE` (or `--fetch`) once, then `sca security_key openpgp_ssh public_key` prints the SSH key | Resident: yes, `sca security_key fido2_ssh restore` (or `ssh-keygen -K`). Non-resident: no, you must copy the key-handle file (`id_*_sk`) |
| **PIN** | PIV PIN, asked by `ssh-add -s` or `ssh` and cached by the agent | OpenPGP user PIN, asked by `pinentry` and cached by `scdaemon` | FIDO2 PIN only with `-O verify-required` (and when creating or downloading resident keys) |
| **Touch** | Set by the slot's touch policy when the key is generated (`never`/`always`/`cached`) | Optional: `sca security_key openpgp_key touch aut on` (manual alternative: `ykman openpgp keys set-touch aut on`) | Required on every use by default (`-O no-touch-required` turns it off and the server has to allow it) |
| **OpenSSH certificates (SSH CA)** | Yes, with `CertificateFile` in `~/.ssh/config` | Yes, with `CertificateFile` in `~/.ssh/config`. gpg-agent holds only the plain key; the certificate can't be loaded into it with `ssh-add` | Yes: `-sk` public keys can be signed with `ssh-keygen -s` |
| **Server requirements** | None beyond OpenSSH; RSA keys need `rsa-sha2-*` (any OpenSSH from the last decade) | None beyond OpenSSH | OpenSSH **≥ 8.2** on the server (`verify-required` needs ≥ 8.4). Many appliances and older distributions reject `sk-*` key types |
| **Client OS / agent** | Linux, macOS (Homebrew OpenSC or `ykcs11`), Windows (OpenSC); stock `ssh-agent` | Linux, macOS (GnuPG + `pinentry-mac`), Windows (Gpg4win); `gpg-agent` replaces `ssh-agent` | Linux with OpenSSH ≥ 8.2 (≥ 8.3 for `verify-required`) and libfido2; macOS needs Homebrew OpenSSH (Apple's build has no security-key support); Windows OpenSSH 8.9+ |
| **Backup / recovery** | Generated on device: none, enrol a second YubiKey. Imported key: restore the backup to a new card | Keep the master key offline (e.g. on an air-gapped machine) and `keytocard` again to a replacement; or enrol a second card | None: enrol a second YubiKey and add both public keys. Resident keys are lost if the FIDO applet is reset |
| **Also useful for** | X.509 client certs, SCA signing | Git commit signing, email encryption | Git commit signing (`gpg.format ssh`), WebAuthn |

### Recommendation

| Use case | Recommendation | Why |
|----------|----------------|-----|
| **One developer laptop** | **FIDO2, non-resident `ed25519-sk`** (or `ecdsa-sk` on older firmware) with a second YubiKey enrolled as backup. If you already sign Git commits with GPG, the **OpenPGP** subkey is fine too | Simplest setup: no extra daemons or PKCS#11 modules, and touch is required by default |
| **Several machines** | **FIDO2 resident `ed25519-sk`** with `-O verify-required`, recovered with `sca security_key fido2_ssh restore` (`ssh-keygen -K`) on each machine. `sca security_key fido2_ssh create` makes this kind of key by default. Fall back to **PIV** if a server runs OpenSSH older than 8.2 | The key comes with the YubiKey, and nothing has to be copied between machines |
| **Organisation with an SSH CA** | **PIV** if users already have a YubiKey set up with SCA, otherwise **FIDO2**. OpenPGP also works, but is the least convenient choice here | All three work with OpenSSH certificates through `CertificateFile`. PIV reuses the YubiKey and PIN users already have for SCA, and FIDO2 needs no extra daemon; OpenPGP needs `gpg-agent` in place of `ssh-agent`, which is one more daemon to configure and has no tie-in with SCA's PIV workflow. `sca create ssh_crt` signs the certificates for any of the three (see [below](#openssh-certificates-sca-create-ssh_crt)) |
| **Security Key series (FIDO-only) device** | **FIDO2** | It is the only applet these devices have |

## Packages

| Path | Ubuntu/Debian | Fedora | macOS (Homebrew) |
|------|---------------|--------|------------------|
| All | `yubikey-manager` | `yubikey-manager` | `brew install ykman` |
| PIV | `pcscd opensc` (or `ykcs11`) | `pcsc-lite opensc` | `brew install opensc` (or `yubico-piv-tool` for `libykcs11`) |
| OpenPGP | `gnupg scdaemon` (+ `pcscd` if you use `disable-ccid`) | `gnupg2 gnupg2-scdaemon pcsc-lite` | `brew install gnupg pinentry-mac` |
| FIDO2 | `openssh-client` ≥ 8.2 and `libfido2-1` | `openssh-clients libfido2` | `brew install openssh` |

On Ubuntu/Debian and Fedora, `sca install` installs these: `--yubikey-support` for PIV,
`--openpgp` for OpenPGP and `--fido2` for FIDO2 (it warns if OpenSSH is older
than 8.2). Each of them also installs `yubikey-manager`, and they can be
combined. See [`sca install`](commands/install.md).

## OpenPGP (gpg-agent) SSH

For the full OpenPGP setup (PINs, an offline master key, signing and
encryption subkeys, a backup YubiKey and recovery), see
[GPG with a YubiKey](gpg-yubikey.md). The steps below cover only the
authentication subkey.

### 1. Put an authentication key on the card

Either generate the keys directly on the card (they can't be backed up):

```bash
gpg --card-edit
# gpg/card> admin
# gpg/card> generate
```

Or, recommended, create the keys on an offline machine, back them up and move
them to the card with sca (signing, encryption and authentication subkeys; see
[GPG with a YubiKey, section 3](gpg-yubikey.md#option-b-offline-master-key-recommended)):

```bash
sca security_key openpgp_key create --name "Alice Example" --email alice@example.com
sca security_key openpgp_key to_card --device <serial>
```

Or, by hand, create an authentication subkey on your computer, back up the
master key, and move the subkey to the card:

```bash
# Add an authentication-only subkey (choose "ECC (set your own capabilities)",
# toggle it to Authenticate only, then Curve 25519)
gpg --expert --edit-key <KEYID>
# gpg> addkey
# gpg> save

# Move it to the card
gpg --edit-key <KEYID>
# gpg> key <N>          # select the [A] subkey
# gpg> keytocard        # choose (3) Authentication key
# gpg> save
```

Ed25519 on the card needs firmware 5.2.3 or later; use RSA on older keys.
`keytocard` followed by `save` deletes the local copy of the subkey, so back up
first (`gpg --export-secret-keys --armor <KEYID>`).

Check the result:

```bash
gpg --card-status     # "Authentication key" should be filled in
```

### 2. Require touch (optional)

```bash
sca security_key openpgp_key touch aut on
sca security_key openpgp_key touch --show     # each key's policy
```

sca sets `on`, `off` and `cached`, asks for the admin PIN, and refuses a key
whose policy is fixed. See
[GPG with a YubiKey › Touch policies](gpg-yubikey.md#4-touch-policies).

**Manual alternative:**

```bash
ykman openpgp keys set-touch aut on
```

Policies are `off`, `on`, `fixed` (can't be changed without resetting the
OpenPGP applet), `cached` and `cached-fixed`. sca doesn't set `fixed` or
`cached-fixed`; use `ykman` for them.

### 3. Enable SSH support in gpg-agent

```bash
sca security_key openpgp_ssh setup --shell-rc ~/.bashrc
. ~/.bashrc
```

`sca security_key openpgp_ssh setup` needs no `sca` configuration. It:

- adds `enable-ssh-support` to `gpg-agent.conf` in the GnuPG home folder
  (`~/.gnupg`, or `GNUPGHOME`) unless it is already there, and only then
  restarts gpg-agent, so a cached PIN isn't dropped for nothing;
- prints the shell lines below, and with `--shell-rc FILE` appends the ones
  FILE doesn't have yet (sh, bash and zsh syntax);
- prints the `~/.ssh/config` line from [Troubleshooting](#troubleshooting), but
  doesn't edit `~/.ssh/config`.

Use `--dry-run` to see what it would change first. If `gpgconf` is missing,
run `sca install --openpgp`.

**What it does:**

```bash
echo enable-ssh-support >> ~/.gnupg/gpg-agent.conf
gpgconf --kill gpg-agent
```

Add to `~/.bashrc` (instead of starting `ssh-agent`):

```bash
export GPG_TTY="$(tty)"
export SSH_AUTH_SOCK="$(gpgconf --list-dirs agent-ssh-socket)"
gpgconf --launch gpg-agent
```

Keys on the card are offered automatically; you don't need to add them to
`~/.gnupg/sshcontrol`.

```bash
ssh-add -L            # should list "cardno:..."
```

### 4. Get the public key

```bash
sca security_key openpgp_ssh public_key -o ~/.ssh/id_gpg.pub
```

It reads the card's authentication key and prints its SSH public key, or
writes it to `-o FILE` (an existing file is never overwritten). If there is no
card, or the card has no authentication key, it says so and what to do next.
The OpenPGP public key has to be in the local keyring: on a new machine, run
`sca security_key openpgp_key use_card --import FILE` (or `--fetch`, if the card
holds its URL) once first (see
[GPG with a YubiKey, 5.1](gpg-yubikey.md#51-set-up-a-new-machine)).

**What it does:**

```bash
gpg --card-status --with-colons | grep '^fpr:'   # fpr:<sig>:<enc>:<aut>:
gpg --export-ssh-key '<aut fingerprint>!' > ~/.ssh/id_gpg.pub
```

Add the output to the server's `~/.ssh/authorized_keys`.

### Troubleshooting

**`gpg --card-status` says "No such device" or the card stops working after
using PIV tools.** `scdaemon` talks to the YubiKey directly over CCID by
default, while `ykman`, OpenSC and `ykcs11` use `pcscd`. Both can't own the
device at once. Tell `scdaemon` to go through `pcscd` instead:

```bash
sca install --openpgp --configure-scdaemon
gpgconf --kill scdaemon
```

This appends these lines to `~/.gnupg/scdaemon.conf`, skipping any that are
already there:

```
disable-ccid
pcsc-shared
```

To edit the file by hand, check `man scdaemon` for the options your version
supports. If the card is still busy,
`gpgconf --kill scdaemon` releases it so other tools can use it.

**The PIN prompt appears in another terminal, or `ssh` fails with "agent
refused operation".** gpg-agent shows `pinentry` on the terminal it was started
from. Point it at the current one:

```bash
gpg-connect-agent updatestartuptty /bye
```

To do this automatically, add to `~/.ssh/config`:

```
Match host * exec "gpg-connect-agent updatestartuptty /bye"
```

## FIDO2 SSH (`-sk` keys)

### 1. Set a FIDO2 PIN

Required for resident keys and `verify-required`. If no PIN is set yet, this
sets one; if one is set, it says so and changes nothing:

```bash
sca security_key fido2_init
sca security_key fido2_init --change   # change it later
ykman fido info                        # shows whether a PIN is set
```

The FIDO2 PIN is separate from the PIV and OpenPGP PINs. SCA does not store
it. See [FIDO2 and passkeys](yubikey.md#fido2-and-passkeys).

### 2. Generate the key

```bash
# Resident, verify-required, application ssh:sca: ~/.ssh/id_ed25519_sk_rk_sca
sca security_key fido2_ssh create

# Non-resident: the private key file is a handle that only works with this YubiKey
sca security_key fido2_ssh create --non-resident --comment "you@laptop"
```

`sca security_key fido2_ssh create`:

- uses `ed25519-sk` on firmware 5.2.3 or later and `ecdsa-sk` otherwise, and
  says which;
- checks first that the client's OpenSSH is 8.2 or later (8.3 or later for
  `verify-required`; use `--no-verify` to do without), that exactly one YubiKey
  is plugged in, and that a FIDO2 PIN is set when one is needed;
- never overwrites a key file: choose another with `--output FILE`, or another
  resident key with `--application NAME`;
- prints the public key to add to the server's `~/.ssh/authorized_keys`.

The resident key's file name, `id_ed25519_sk_rk_sca`, is the one `ssh-keygen -K`
gives it on other machines, but not one `ssh` tries by default: use
`ssh -i ~/.ssh/id_ed25519_sk_rk_sca`, an `IdentityFile` line in `~/.ssh/config`,
or `ssh-add ~/.ssh/id_ed25519_sk_rk_sca`.

- `-O verify-required` (the default with `sca`) asks for the FIDO2 PIN on every
  use, as well as touch. The client needs OpenSSH 8.3+, and the server needs
  OpenSSH 8.4+ to enforce it.
- `--application NAME` (`-O application=ssh:<name>`) keeps several resident keys
  apart on one device.

**Manual alternative:**

```bash
# Non-resident: the private key file is a handle that only works with this YubiKey
ssh-keygen -t ed25519-sk -C "you@laptop"

# Resident: stored on the YubiKey, recoverable on any machine
ssh-keygen -t ed25519-sk -O resident -O verify-required -C "you@yubikey"
```

- Use `-t ecdsa-sk` on firmware older than 5.2.3 or on U2F-only keys.
- Add `~/.ssh/id_ed25519_sk.pub` to the server's `~/.ssh/authorized_keys`.

### 3. Use the key on a new machine (resident keys)

```bash
sca security_key fido2_ssh restore    # writes the resident keys to ~/.ssh
```

It never overwrites a file in `~/.ssh` (or `--output-dir DIR`): a file that
already exists is kept, and the command says so and exits non-zero.

**Manual alternative:**

```bash
cd ~/.ssh
ssh-keygen -K         # writes id_ed25519_sk_rk (+ .pub) to the current directory
# or load them straight into the agent without writing files:
ssh-add -K
```

`sca security_key fido2_credentials list` shows the resident keys stored on the
device, and `sca security_key fido2_credentials delete` removes one: see
[Managing passkeys and resident keys](yubikey.md#managing-passkeys-and-resident-keys).

### 4. Git commit signing

Git 2.34 or later can sign commits and tags with an SSH key (`gpg.format ssh`),
and a FIDO2 key works for it with OpenSSH 8.2 or later:

```bash
sca security_key fido2_git setup --dry-run   # what it would change
sca security_key fido2_git setup             # every repository; --local for this one only
sca security_key fido2_git public_key        # the line to add on GitHub or GitLab
git commit --allow-empty -m test && git log --show-signature -1
```

`sca security_key fido2_git setup`:

- uses the key `--key FILE` names, or else the single `~/.ssh/id_*_sk*.pub`,
  and refuses a key that is not `ed25519-sk` or `ecdsa-sk`;
- sets `gpg.format`, `user.signingkey`, `commit.gpgsign`, `tag.gpgSign` (not
  with `--no-tags`) and `gpg.ssh.allowedSignersFile` (`~/.ssh/allowed_signers`,
  unless one is set already), and adds the key to the allowed signers file with
  your `user.email` (or `--email EMAIL`), so `git log --show-signature` can
  check your own signatures;
- leaves settings that are already right alone, and changes nothing if one has
  another value: it lists each with the `git config` command that accepts it.

Every signature needs a touch, and the FIDO2 PIN too for a `verify-required`
key. sca never handles the PIN.

On GitHub (Settings › SSH and GPG keys) choose the key type **Signing Key**; on
GitLab (Preferences › SSH Keys) the usage type **Signing** (or "Authentication &
Signing"). A key added only for authentication does not mark commits as
verified.

**Manual alternative:**

```bash
git config --global gpg.format ssh
git config --global user.signingkey ~/.ssh/id_ed25519_sk.pub
git config --global commit.gpgsign true
git config --global tag.gpgSign true
git config --global gpg.ssh.allowedSignersFile ~/.ssh/allowed_signers
echo "$(git config user.email) $(cut -d' ' -f1,2 ~/.ssh/id_ed25519_sk.pub)" >> ~/.ssh/allowed_signers
```

## OpenSSH Certificates (`sca create ssh_crt`)

The SCA "approve" workflow issues X.509 certificates, which do not authenticate
over SSH. `sca create ssh_crt` issues the OpenSSH certificates (`ssh-keygen
-s`), for any of the three methods, signed by the sub-CA key on its YubiKey (or
by a key file):

```bash
# the CA line for TrustedUserCAKeys
sca create pub_ssh subca

# a FIDO2 key, a gpg-agent key (gpg --export-ssh-key <id> > gpg.pub) or a PIV key
sca create ssh_crt --pub ~/.ssh/id_ed25519_sk.pub user
```

The certificate's principal is the `user` setting (or `--principals`), and it is
valid for 52 weeks (or `--validity`). See
[SSH Integration](ssh-integration.md#certificate-based-ssh-ca-trust) for the
server side.

Done by hand, the same signing is:

```bash
# CA key in a file
ssh-keygen -s ssh_ca_key -I alice -n alice -V +52w id_ed25519_sk.pub

# CA key on a YubiKey (PIV), via PKCS#11
ssh-keygen -s ssh_ca.pub -D <module> \
  -I alice -n alice -V +52w id_ed25519_sk.pub
```

`<module>` is the ykcs11 module: `sca security_key piv_ssh setup` prints its
path on this machine, or find it with `find / -name 'libykcs11.so*'`.

`ssh-keygen -s` writes `id_ed25519_sk-cert.pub` next to the public key; `sca
create ssh_crt` writes it to the user's folder, so copy it next to the key as
`<key>-cert.pub`. `ssh` picks it up
automatically for file-based keys. For keys that live only in an agent (PIV
via `ssh-agent`, or OpenPGP via `gpg-agent`), point at it in `~/.ssh/config`:

```
Host *.example.com
    CertificateFile ~/.ssh/<name>-cert.pub
```

`ssh` sends the certificate and asks the agent to sign with the matching plain
key, so the agent never needs to hold the certificate. `ssh_config(5)` says of
`CertificateFile`: "A corresponding private key must be provided separately in
order to use this certificate either from an IdentityFile directive or -i flag
to ssh(1), via ssh-agent(1), or via a PKCS11Provider or SecurityKeyProvider."
Loading a certificate into the agent with `ssh-add` works with OpenSSH's
`ssh-agent` but not with `gpg-agent`.

## Tested On

| Method | YubiKey model / firmware | OS | OpenSSH / GnuPG / ykman | Tested by |
|--------|--------------------------|----|-------------------------|-----------|
| PIV | YubiKey 5 NFC / 5.7.4 | Debian 13 (trixie) | OpenSSH 10.0p2 / ykcs11 2.7.1 / ykman 5.6.1 | [`tests/hw/piv_ssh.sh`](../tests/hw/piv_ssh.sh) |
| OpenPGP | YubiKey 5 NFC / 5.7.4 | Debian 13 (trixie) | OpenSSH 10.0p2 / GnuPG 2.4.7 / ykman 5.6.1 | [`tests/hw/openpgp.sh`](../tests/hw/openpgp.sh) |
| FIDO2: set and change the PIN with `sca security_key fido2_init` | YubiKey 5 NFC / 5.7.4 | Debian 13 (trixie) | OpenSSH 10.0p2 / ykman 5.6.1 | [`tests/hw/fido2_init.sh`](../tests/hw/fido2_init.sh) |
| FIDO2: `sca security_key fido2_ssh restore` of a resident key and `ssh-keygen -Y sign`, `sca security_key fido2_git` | _to be filled in_ | | | |

Nobody creates a FIDO2 key on hardware (`fido2_ssh create`): it takes a touch,
and the test key is never touched.

## References

- [OpenSSH 8.2 release notes (FIDO/U2F support)](https://www.openssh.com/txt/release-8.2)
- [`ssh_config(5)`](https://man.openbsd.org/ssh_config#CertificateFile): `CertificateFile`
- [`ssh-keygen(1)`](https://man.openbsd.org/ssh-keygen): `-t ed25519-sk`, `-O resident`, `-O verify-required`, `-K`, `-s`, `-D`
- [Yubico: Securing SSH with FIDO2](https://developers.yubico.com/SSH/Securing_SSH_with_FIDO2.html)
- [Yubico: Using PGP for SSH authentication](https://developers.yubico.com/PGP/SSH_authentication/)
- [`ykman` documentation](https://docs.yubico.com/software/yubikey/tools/ykman/)
- [GnuPG: Agent options (`enable-ssh-support`)](https://www.gnupg.org/documentation/manuals/gnupg/Agent-Options.html)
- [GnuPG: Scdaemon options (`disable-ccid`, `pcsc-shared`)](https://www.gnupg.org/documentation/manuals/gnupg/Scdaemon-Options.html)

---

## See Also

- [SSH Integration](ssh-integration.md) - PIV-based SSH with SCA
- [YubiKey Setup](yubikey.md) - PIV setup for SCA
- [GPG with a YubiKey](gpg-yubikey.md) - OpenPGP signing, encryption, PINs, backup and recovery
