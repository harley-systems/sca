<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/logo/sca-logo-dark.svg">
    <img src="docs/logo/sca-logo-light.svg" alt="sca" width="360">
  </picture>
</p>

# SCA - Simple Certificate Authority

A command-line tool that makes PKI simple. Create and manage certificates with hardware security (YubiKey) support.

![SCA Demo](docs/demo/demo.gif)

## Why SCA?

OpenSSL is powerful but cryptic. Setting up a proper PKI usually means:
- Copy-pasting commands you don't understand
- Skipping security best practices because they're too complex
- Ending up with insecure self-signed certificates

SCA provides a simple interface to do PKI properly:

```bash
# Create a service certificate
sca config set service myapp
sca create key service
sca create csr service
sca approve service    # Signs with YubiKey, writes the certificate
```

## Videos

*The Air Gap* is a series of nine short videos that shows SCA at work. Watch the whole [playlist](https://www.youtube.com/playlist?list=PLMjmosqruraI), or pick an episode:

- Ep. 0: [Why you'd run your own certificate authority](https://www.youtube.com/watch?v=7yGifyBKjaI)
- Ep. 1: [HTTPS on your homelab, properly](https://www.youtube.com/watch?v=p3aZjbCfkI4)
- Ep. 2: [Your SSH key should not be a file](https://www.youtube.com/watch?v=WEvr0VMUIi4)
- Ep. 3: [Signing git commits with hardware](https://www.youtube.com/watch?v=clBcljpJOgU)
- Ep. 4: [Certificates between your services (mutual TLS)](https://www.youtube.com/watch?v=ihILrtXEfKk)
- Ep. 5: [The air-gapped root](https://www.youtube.com/watch?v=wQOu6_szKTo)
- Ep. 6: [When it goes wrong: a blocked pin code, a lost key, a stolen key](https://www.youtube.com/watch?v=E4HgqT-YiMs)
- Ep. 7: [Certificates for your VPN and your WiFi](https://www.youtube.com/watch?v=EeGLRl80lpA)
- Ep. 8: [Your own PGP identity](https://www.youtube.com/watch?v=b4hvLl3H9rI)

## Features

- **Simple commands** - `create`, `approve`, `export`, `list`
- **YubiKey integration** - Hardware-protected keys: PIV for CA signing and SSH, OpenPGP for GPG and Git signing, FIDO2 for SSH, and challenge-response (see [What you can do with a YubiKey](#what-you-can-do-with-a-yubikey))
- **Hierarchical CA** - Root CA → Sub-CA → Certificates
- **Offline root CA** - Keep root keys on air-gapped USB
- **SSH integration** - SSH keys on a YubiKey (PIV, OpenPGP or FIDO2) and OpenSSH certificates signed by your CA
- **Bash completion** - Tab completion for all commands
- **Claude Code skill** - AI-assisted PKI operations and guidance

## Installation

### Install SCA

#### From release (recommended)

```bash
# Download latest release
curl -L https://github.com/harley-systems/sca/releases/latest/download/sca -o ~/bin/sca
chmod +x ~/bin/sca

# Enable bash completion
~/bin/sca completion bash > ~/.local/share/bash-completion/completions/sca
```

#### From source

```bash
# Build
make

# Install system-wide
sudo cp build/sca.sh /usr/local/bin/sca

# Enable bash completion
echo 'source <(sca completion bash)' >> ~/.bashrc
```

### Install what sca needs

Once sca is installed, `sca install` installs the packages it needs. Choose the
YubiKey paths you want; the flags can be combined:

```bash
sca install -n              # dry run: list what is installed and what would be
sca install                 # core and PKCS#11: openssl, openssh-client, opensc, pcscd, ...
sca install -y              # --yubikey-support: PIV tools (yubico-piv-tool, ykcs11, yubikey-manager, gnupg, scdaemon)
sca install -y --configure-scdaemon   # also lets scdaemon and pcscd share the YubiKey
sca install -g              # --openpgp: gnupg, scdaemon, pcscd and yubikey-manager
sca install -g --configure-scdaemon   # also lets scdaemon and pcscd share the YubiKey
sca install -k              # --fido2: openssh-client, libfido2-1, yubikey-manager and pam_u2f (libpam-u2f, pamu2fcfg)
sca install -u              # --usb-stick-tools: xorriso, squashfs-tools, apt-mirror, qemu and dtc, to build the sca usb stick (x86_64 Ubuntu)
```

`sca install` installs packages with apt on Ubuntu and Debian, and with dnf
on Fedora (online only: `--air-gapped` and the USB stick tools are Ubuntu
only; on Fedora it prints the command to enable `pcscd.socket` when that is
not active). On other systems it stops and lists the packages it needs;
install them by hand (see [Packages](docs/ssh-yubikey-options.md#packages) and
[YubiKey Setup › Prerequisites](docs/yubikey.md#prerequisites)) and, if your
system doesn't start it on demand, run `sudo systemctl enable --now pcscd`.

#### Where sca and its completion are installed

The two install routes are not equivalent (`sca install` also installs
packages, creates the config and edits `~/.bashrc`), and they put the bash
completion in different places:

| Route | sca | Completion |
|-------|-----|------------|
| `make deploy` | `$(INSTALL_DIR)/sca` (default `~/bin/sca`) | `$(COMPLETION_DIR)/sca` (default `~/.local/share/bash-completion/completions/sca`) |
| `sca install` | `~/bin/sca` | `~/bin/sca_completion` |

`sca init sca_usb_stick` ships the sca you run it with (`~/bin/sca`,
`build/sca.sh` or any other) and generates the stick's completion from it, so
either route works, and so does running `build/sca.sh` without installing.

## What you can do with a YubiKey

| Path | `sca install` flag | First sca command | Guide | Hardware test |
|------|--------------------|-------------------|-------|---------------|
| CA / sub-CA signing (PIV) | `-y` | `sca security_key init subca` | [YubiKey Setup](docs/yubikey.md) | [`piv_sign.sh`](tests/hw/piv_sign.sh) |
| SSH with PIV (optional SSH CA: `sca create ssh_crt`) | `-y` | `sca security_key piv_ssh setup --agent` | [SSH Integration](docs/ssh-integration.md) | [`piv_ssh.sh`](tests/hw/piv_ssh.sh) |
| TLS client certificate (PIV 9a) | `-y` | `sca security_key init user` | [Client certificate on a YubiKey](docs/procedures.md#client-certificate-on-a-yubikey) | [`piv_client_auth.sh`](tests/hw/piv_client_auth.sh) |
| GPG signing and encryption | `-g` | `sca security_key openpgp_init` | [GPG with a YubiKey](docs/gpg-yubikey.md) | [`openpgp.sh`](tests/hw/openpgp.sh), [`openpgp_init.sh`](tests/hw/openpgp_init.sh) |
| Git commit signing | `-g` | `sca security_key openpgp_git setup` | [GPG › Git signing](docs/gpg-yubikey.md#54-git-commit-and-tag-signing) | [`openpgp.sh`](tests/hw/openpgp.sh) |
| SSH through gpg-agent | `-g` | `sca security_key openpgp_ssh setup` | [OpenPGP SSH](docs/ssh-yubikey-options.md#openpgp-gpg-agent-ssh) | [`openpgp.sh`](tests/hw/openpgp.sh) |
| SSH with FIDO2 (`-sk` keys) | `-k` | `sca security_key fido2_ssh create` | [FIDO2 SSH](docs/ssh-yubikey-options.md#fido2-ssh--sk-keys) | [`fido2_ssh_restore_sign.sh`](tests/hw/fido2_ssh_restore_sign.sh) (restore and sign) |
| Git commit signing with FIDO2 | `-k` | `sca security_key fido2_git setup` | [FIDO2 SSH › Git signing](docs/ssh-yubikey-options.md#4-git-commit-signing) | [`fido2_git.sh`](tests/hw/fido2_git.sh) |
| sudo with a touch (pam_u2f) | `-k` | `sca security_key fido2_login register` | [sudo with a touch](docs/yubikey.md#sudo-with-a-touch) | none: registering needs a touch |
| Challenge-response (OTP slot 2) | `-y` (it needs only `ykman`, which `-g` and `-k` also install) | `sca security_key otp_chalresp setup` | [Challenge-response](docs/yubikey.md#challenge-response) | [`otp_chalresp.sh`](tests/hw/otp_chalresp.sh) |
| TOTP two-factor codes (OATH), on a key and its backup | `-y` (it needs only `ykman`, which `-g` and `-k` also install) | `sca security_key oath add --device SERIAL --backup-device SERIAL NAME` | [TOTP codes](docs/yubikey.md#totp-codes) | [`oath.sh`](tests/hw/oath.sh) |

`sca install` supports Ubuntu, Debian and (online) Fedora. On other operating systems
`sca install` isn't supported: install the packages from the
[Packages](docs/ssh-yubikey-options.md#packages) table yourself. sca itself
needs bash 4.4 or newer and GNU (util-linux) getopt, and stops with a message
saying so when it finds anything older. macOS is untested: its stock bash 3.2
and BSD getopt are too old, so run
`brew install bash gnu-getopt` and put `$(brew --prefix gnu-getopt)/bin`
first in PATH. The hardware
tests run on one YubiKey 5 with touch turned off; the guides' "Tested On"
tables give the models, firmware and OS versions
([GPG](docs/gpg-yubikey.md#tested-on), [SSH](docs/ssh-yubikey-options.md#tested-on)).

## Quick Start

### 1. Initialize Your CA

```bash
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
then *is* the root key: keep it on the offline storage. Either way, step 2's
`sca approve subca` signs with the root CA, so its YubiKey (or its key file)
must be at hand then.

### 2. Setup Sub-CA on YubiKey

```bash
# Select the sub-CA first: init writes its credentials to this sub-CA's files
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

# Create the request and sign it with the root CA. approve also puts the
# certificate on the YubiKey; if it prints that it didn't, run the command it
# names
sca create csr subca
sca approve subca

# create key put the key in the YubiKey, and approve its certificate: check it
sca security_key verify subca
```

### 3. Issue Certificates

```bash
# Configure service
sca config set service webapp

# Create and sign certificate
sca create key service
sca create csr service
sca approve service    # Prompts for YubiKey PIN

# Export for deployment
sca export crt_pub_ssh service
```

`approve` signs the CSR, writes the certificate, public key and SSH public key,
and exports the bundle.

## Commands

| Command | Description |
|---------|-------------|
| `create` | Create keys, CSRs, certificates |
| `request` | Create signing request |
| `approve` | Approve/sign a CSR |
| `revoke` | Revoke a certificate and regenerate the CRL |
| `display` | Display certificate details |
| `export` | Export certificate bundles |
| `import` | Import certificates |
| `list` | List CAs, certificates, configs |
| `config` | Manage configuration |
| `security_key` | Hardware security keys: YubiKey or any PKCS#11 token |
| `init` | Set up a demo CA, or build the bootable sca USB stick |
| `appliance` | Check the air-gapped appliance's platform (boot, clock) |
| `install` | Install prerequisites |
| `completion` | Shell completion scripts |
| `scrub_log` | Redact PINs and keys from logs written by older versions |
| `version` | Show which sca this is, for a bug report |
| `test` | Check that sca and its tools work, on the host and air-gapped |

Run `sca <command> --help` for detailed usage.

## Documentation

- **[Demo Walkthrough](docs/demo-walkthrough.md)** - Complete tutorial from install to user certificate
- [Command Reference](docs/commands.md) - Detailed command documentation
- [YubiKey Setup](docs/yubikey.md) - Hardware security key configuration
- [Procedures](docs/procedures.md) - Step-by-step guides
- [SSH Integration](docs/ssh-integration.md) - Certificate-based SSH
- [SSH with a YubiKey: Choosing a Method](docs/ssh-yubikey-options.md) - PIV vs OpenPGP (GPG) vs FIDO2
- [GPG with a YubiKey](docs/gpg-yubikey.md) - Signing, encryption and Git commit signing with the OpenPGP applet
- [Air-Gapped Operations](docs/air-gapped-operations.md) - Secure offline CA environment
- [The Air-Gapped CA Appliance](docs/air-gapped-appliance.md) - Hardware design, bill of materials and prices for the offline CA
- [YubiKey Touch Fixture](tools/yubikey-touch/README.md) - A printed box and RP2040 firmware that touch test YubiKeys on command, for unattended tests
- [USB Boot on ARM](docs/usb-boot-on-arm.md) - Booting a ROCK64 from USB by writing U-Boot to SPI flash
- [Configuration Reference](docs/configuration.md) - Config files and customization
- [Troubleshooting](docs/troubleshooting.md) - Common issues and solutions

### Claude Code Integration

This repo includes a [Claude Code](https://claude.com/claude-code) skill that provides AI-assisted guidance for SCA operations.

**Automatic (project-level):** When you open this project in Claude Code, the skill activates automatically -- no installation needed.

**Manual install (global):** To use the skill outside this repo, install it from the [claude-skills](https://github.com/harley-systems/claude-skills) marketplace:

```
/plugin marketplace add harley-systems/claude-skills
```

Then install "sca-plugin" when prompted. The marketplace fetches the skill
straight from `.claude/skills/sca-cskill/` on this repository's `main` branch, so
the installed skill is never behind the one in this repo.

## Architecture

```
Root CA (offline, USB storage)
    │
    └── Sub-CA (on YubiKey)
            │
            ├── Service certificates
            ├── Host certificates
            └── User certificates
```

**Key storage:**
- Root CA private key → Offline USB (air-gapped)
- Sub-CA private key → YubiKey hardware token
- Service/host keys → Filesystem (Ansible-managed)

## Configuration

SCA stores configuration in `~/.sca/`:

```
~/.sca/
├── config/           # OpenSSL templates
└── keys/             # Certificates and keys
    └── <ca>/
        └── <subca>/
            └── <service>/
```

## Use Cases

### VPN Certificates
```bash
sca config set service vpn-server
sca create crt_pub_ssh service
# Deploy to StrongSwan
```

### HTTPS/TLS
```bash
sca config set service webapp
sca create crt_pub_ssh service
# Deploy to nginx/Apache
```

### SSH Authentication
```bash
# Make a resident FIDO2 key on the YubiKey (~/.ssh/id_ed25519_sk_rk_sca)
sca security_key fido2_ssh create
# Sign it with your CA as an OpenSSH certificate for the user
sca config set user developer "Dana Developer" Developer Dana D.D.
sca create ssh_crt --pub ~/.ssh/id_ed25519_sk_rk_sca.pub user
```

For PIV and OpenPGP keys, and how to choose between them, see
[SSH with a YubiKey: Choosing a Method](docs/ssh-yubikey-options.md).

## State of the project

<p align="center">
  <a href="https://harley-systems.github.io/sca/island/">
    <img src="docs/island/island.webp" width="800" alt="A cartoon island where every hedgehog is one sca command">
  </a>
</p>

Every hedgehog is one `sca` command. The more the tests run it, the more spines it has, and a small one is still missing something. [Walk around the island](https://harley-systems.github.io/sca/island/) and press "Show unfinished" to see where help is welcome.

## Contributing

Contributions welcome! Please read [CONTRIBUTING.md](CONTRIBUTING.md) first.

Areas where help is appreciated:
- Certificate revocation (CRL generation)
- More shell completions (zsh, fish)
- Documentation improvements
- YubiKey diagnostics (see issues #9, #10, #11)

## License

MIT License - see [LICENSE](LICENSE)

## Acknowledgments

Built on:
- [OpenSSL](https://www.openssl.org/) - The cryptographic foundation
- [YubiKey](https://www.yubico.com/) - Hardware security
- [OpenSC](https://github.com/OpenSC/OpenSC) - Smart card tools
