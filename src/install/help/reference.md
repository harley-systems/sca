Online installs support apt (Ubuntu, Debian) and dnf (Fedora). With
`apt-get` and `dpkg-query` it uses apt; otherwise, with `dnf` and `rpm`, it
checks each package with `rpm -q` and installs the missing ones with
`sudo dnf install -y`. `--air-gapped` (which installs the `.deb` files of an
SCA image) and the USB stick builder tools (`--usb-stick-tools`) are Ubuntu only: on Fedora,
`--air-gapped` stops before changing anything and the builder tools are
skipped. On Fedora, when the PKCS#11 or OpenPGP packages are installed and
`pcscd.socket` is not active, `sca install` prints
`sudo systemctl enable --now pcscd.socket` for you to run.

With neither apt nor dnf, `sca install` stops before changing anything and
lists the packages the selected options need (Debian names), so you can install
them with your own package manager (see the platform tables in
[SSH with a YubiKey](../ssh-yubikey-options.md#packages) and
[YubiKey Setup](../yubikey.md#prerequisites)).

Before installing anything, `sca install` checks that its mode fits the host:

- Online (the default) needs a network: it opens one TCP connection, capped at
  3 seconds, to the first of these that is set:
  1. the proxy in `https_proxy`, `HTTPS_PROXY`, `http_proxy` or `HTTP_PROXY`
     (one with no host, such as `http://:3128`, is skipped);
  2. apt's `Acquire::http::Proxy` (from `apt-config`), or with dnf the `proxy`
     in the `[main]` section of `/etc/dnf/dnf.conf`;
  3. with apt, the host of the first `http://` or `https://` `deb` source in
     `/etc/apt/sources.list`, then `/etc/apt/sources.list.d/*.list` and
     `*.sources`, so a local mirror is probed rather than the public archive;
  4. the package mirror: `archive.ubuntu.com:80` on Ubuntu, `deb.debian.org:80`
     on Debian, `mirrors.fedoraproject.org:443` with dnf.

  `no_proxy`, `Acquire::https::Proxy` and per-repository dnf proxies are not
  read. With no default route it stops and suggests `sca install --air-gapped`;
  when the connection fails it stops, names the host and port it tried (and
  which proxy setting it came from) and suggests checking the firewall and
  proxy settings. Either way nothing is installed. The proxy's user and
  password are never shown.
- `-a` needs a booted SCA image. Without `/opt/sca/bin/sca` and
  `/opt/sca/packages/` it stops and says the host was not booted from one.
- `-a` on a host that can reach the network (by the same check) prints a
  warning and goes on: an air-gapped appliance should not reach one.
- `-u` with `-a` stops: the USB stick is built on an online Ubuntu host.

With `-n`, a failing check is printed as `would fail: ...` and the dry run goes
on.

Every package is attempted. If any fails to install, `sca install` lists each
failed package with the command to retry and exits non-zero. With `-a`, the
`.deb` files on the USB stick are installed together, and a failure (or a stick
with no `.deb` files) is reported the same way.

**Examples:**

```bash
# Online installation with YubiKey support
sca install --yubikey-support

# Offline installation (from SCA USB stick)
sca install --air-gapped

# Update ~/bin/sca, keeping ~/.sca/config
sca install --force

# Also install the tools that build and test the SCA USB stick
sca install --usb-stick-tools --yubikey-support
```

**Installed packages (online mode, Debian names):**
- `openssl`, `openssh-client` - Core crypto tools
- `opensc`, `pcscd`, `libccid` - Smart card support
- `libengine-pkcs11-openssl`, `pkcs11-provider` - PKCS#11 OpenSSL engine and provider
- `yubico-piv-tool`, `ykcs11`, `yubikey-manager`, `gnupg`, `scdaemon` - YubiKey tools (with `-y`), from the Ubuntu archive
- `xorriso`, `squashfs-tools`, `apt-mirror`, `qemu-system-x86`, `qemu-utils`, `device-tree-compiler` - USB image creation and testing, and the RTC overlay of an ARM board's image (with `-u`, x86_64 hosts only; skipped elsewhere)

On Fedora the same groups are `openssl openssh-clients`,
`openssl-pkcs11 pcsc-lite pcsc-lite-ccid opensc pkcs11-provider`,
`yubico-piv-tool yubikey-manager gnupg2 gnupg2-scdaemon` (with `-y`; `ykcs11`
comes with `yubico-piv-tool`), `gnupg2 gnupg2-scdaemon pcsc-lite` (with `-g`)
and `openssh-clients libfido2` (with `-k`), plus `yubikey-manager` with `-g`
or `-k`. The USB image tools are not installed.

**scdaemon and the PIV tools:** `-y` (and `-g`) install `scdaemon`, which by
default takes the YubiKey over its own CCID driver once anything runs gpg, and
then `sca approve` and `sca security_key` can't reach it. When
`~/.gnupg/scdaemon.conf` lacks `disable-ccid` or `pcsc-shared`, `sca install -y`
prints the missing lines. `sca install -y --configure-scdaemon` appends them
(existing lines are left alone, `~/.gnupg` is created with mode 700); run
`gpgconf --kill scdaemon` afterwards. With `-n` it only says what it would add.
