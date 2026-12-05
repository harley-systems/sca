# GPG with a YubiKey: Signing, Encryption and Commit Signing

[← Back to README](../README.md)

A YubiKey's OpenPGP applet can hold three GnuPG subkeys: one for signing, one
for encryption and one for authentication (SSH). This page takes you through
one complete path: set up the card, keep the master key offline, move the
subkeys to the card, and use it every day for files and Git. It also covers a
backup YubiKey and what to do when something goes wrong.

SCA automates most steps: installing the tools (1), the card PINs (2,
`openpgp_init`, and `openpgp_change_pin` to change one later), creating the
keys and moving them to the card (3, `openpgp_key create` and `to_card`), touch policies (4, `openpgp_key touch`),
Git signing (5.4) and SSH (5.5), a backup card (6, `openpgp_key to_card
--from-backup`) and a blocked user PIN (7, `openpgp_unblock_pin`), and the
sections also show the manual way. The rest of recovery is done by hand. SCA's CA uses the
**PIV** applet; OpenPGP is a separate applet on the same YubiKey, with its own
keys and PINs. Using one does not change the other.

> **Testing status.** Card setup (section 2), option B with
> `sca security_key openpgp_key` (3), setting the touch policies to `off` (4),
> daily use (5: signing, encryption, Git signing with
> `sca security_key openpgp_git` and SSH with `sca security_key openpgp_ssh`),
> a backup YubiKey with `openpgp_key to_card --from-backup` and `use_card` (6),
> changing a PIN with `openpgp_change_pin` (user PIN, admin PIN and reset
> code), and, in recovery (7), `openpgp_unblock_pin`, a lost card with
> `openpgp_key rotate` and `openpgp_reset` have been run on a YubiKey 5 with
> GnuPG 2.4 on Debian; see [Tested on](#tested-on) at the bottom. The rest of
> the page was checked against the GnuPG and `ykman` documentation but
> **not yet run on hardware**: the `gpg --card-edit` menus (`passwd`,
> `key-attr`, `generate`, i.e. option A), the by-hand steps (`--edit-key
> keytocard`, a backup card and switching stubs by hand), a blocked admin PIN,
> revoking the master key, touch policies other than `off`, and macOS, Windows
> and Fedora. [`tests/hw/openpgp.sh`](../tests/hw/openpgp.sh),
> [`openpgp_change_pin.sh`](../tests/hw/openpgp_change_pin.sh),
> [`openpgp_unblock_pin.sh`](../tests/hw/openpgp_unblock_pin.sh) and
> [`openpgp_reset.sh`](../tests/hw/openpgp_reset.sh) run these on a test key
> through the fixture broker (see CONTRIBUTING.md).

**Contents**

1. [Install](#1-install)
2. [Set up the card](#2-set-up-the-card)
3. [Keys](#3-keys)
4. [Touch policies](#4-touch-policies)
5. [Daily use](#5-daily-use)
6. [Backup YubiKey](#6-backup-yubikey)
7. [Recovery](#7-recovery)
8. [Coexistence with PIV and SCA](#8-coexistence-with-piv-and-sca)

## 1. Install

| Ubuntu/Debian | Fedora | macOS (Homebrew) |
|---------------|--------|------------------|
| `sudo apt install gnupg scdaemon yubikey-manager` | `sudo dnf install gnupg2 gnupg2-scdaemon pcsc-lite yubikey-manager` | `brew install gnupg pinentry-mac ykman` |

On Ubuntu/Debian and Fedora, `sca install --openpgp` installs these packages. Add
`--configure-scdaemon` to have `scdaemon` share the YubiKey with the PIV tools
through `pcscd` (see [Coexistence with PIV and SCA](#8-coexistence-with-piv-and-sca)):

```bash
sca install --openpgp [--configure-scdaemon]
```

On macOS, tell `gpg-agent` to use the graphical PIN prompt:

```bash
echo "pinentry-program $(brew --prefix)/bin/pinentry-mac" >> ~/.gnupg/gpg-agent.conf
gpgconf --kill gpg-agent
```

The `ykman` commands on this page use the **ykman 5.x** syntax
(`ykman openpgp access ...`, `ykman openpgp keys ...`). Older releases, such as
the one in Ubuntu 18.04, use different subcommand names; check
`ykman --version` and `ykman openpgp --help`.

`sca security_key openpgp_*` supports **GnuPG 2.2.8 or later, up to 2.4**
(`gpg --version`): Debian 12 ships 2.2.40, Ubuntu 22.04 2.2.27 and Debian 13
2.4.7. `openpgp_key use_card --import` and `--fetch` read the key with
`gpg --show-keys`, which needs 2.2.8.

Check that GnuPG can see the card:

```bash
ykman info            # model and firmware version
gpg --card-status     # "Reader", "Application ID", "Version", ...
```

If `gpg --card-status` fails while `ykman` works, see
[Coexistence with PIV and SCA](#8-coexistence-with-piv-and-sca).

## 2. Set up the card

The OpenPGP applet has three secrets. They are separate from the PIV PIN, PUK
and management key that SCA uses.

| Secret | Default | Used for |
|--------|---------|----------|
| **User PIN** | `123456` | Every signature, decryption and authentication |
| **Admin PIN** | `12345678` | Changing card settings, loading keys, touch policies, unblocking the user PIN |
| **Reset code** | not set | Unblocking the user PIN *without* the admin PIN (optional) |

Each has a retry counter (3 by default). When the user PIN counter reaches 0
the user PIN is blocked; when the admin PIN counter reaches 0 the only way out
is to [reset the applet](#reset-the-openpgp-applet).

### With sca

```bash
sca security_key openpgp_init --reset-code     # retries 5 5 5, then the new PINs
```

`sca security_key openpgp_init` needs no `sca` configuration. On a card that
still has the default admin PIN it sets the retry counters (5, or
`--retries N`) first, then asks for a new user PIN, reset code (only with
`--reset-code`) and admin PIN, each typed twice, and changes the admin PIN
last. A card whose admin PIN is no longer the default is refused, and nothing
is changed; finding that out costs one admin PIN try. To change the PINs again
later, add `--roll`: it asks for the current admin PIN and doesn't set the
retry counters. It sets the user PIN with the admin PIN, which can put the
user PIN counter back to 3; the command says so when it does, and
[Retries](#retries) sets it again. With more than one YubiKey attached, pick
one with `--device SERIAL`.

The PINs never go on a command line or into `~/.sca/log`, and `sca` does not
store them: write the admin PIN and reset code down and keep them with your
offline backup. For unattended use the PINs can be read from files
(`--user-pin-file`, `--admin-pin-file`, `--reset-code-file`,
`--current-admin-pin-file`); see
[the command reference](commands/security_key.md#sca-security_key-openpgp_init).

The rest of this section is the manual alternative.

### Retries

Set the retry counters **first**: on firmware before 4.0, changing them puts
all three PINs back to their defaults (ykman warns about this). The order of the arguments is user PIN,
reset code, admin PIN:

```bash
ykman openpgp access set-retries 5 5 5     # asks for the admin PIN
```

### PINs

To change a PIN you know later on, without touching the others or the retry
counters:

```bash
sca security_key openpgp_change_pin                # the user PIN, with the current one
sca security_key openpgp_change_pin --admin        # the admin PIN, with the current one
sca security_key openpgp_change_pin --reset-code   # set or change the reset code, with the admin PIN
```

It asks for the current PIN and the new one twice, or reads them from
`--current-pin-file` and `--new-pin-file`, and never puts them on a command line
or in the log. With one try left or none on the PIN it needs, it stops before
trying it and names `openpgp_unblock_pin` (user PIN) or `openpgp_reset` (admin
PIN). See
[the command reference](commands/security_key.md#sca-security_key-openpgp_change_pin).

By hand:

```bash
gpg --card-edit
# gpg/card> admin
# gpg/card> passwd
#   1 - change PIN            (user PIN, at least 6 characters)
#   3 - change Admin PIN      (at least 8 characters)
#   4 - set the Reset Code    (optional, at least 8 characters)
#   Q - quit
# gpg/card> quit
```

`ykman openpgp access change-pin`, `change-admin-pin` and `change-reset-code`
do the same thing. Write the admin PIN and reset code down and keep them with
your offline backup.

### Key algorithm

Ed25519 (signing, authentication) and Cv25519 (encryption) need firmware
**5.2.3** or later (`ykman info` shows the version). On older YubiKeys use RSA
(2048, or 4096 on YubiKey 4 and 5).

Recent GnuPG releases change the card's key attributes for you during
`keytocard`. To set them yourself (for example before generating keys on the
card):

```bash
gpg --card-edit
# gpg/card> admin
# gpg/card> key-attr       # choose (2) ECC, then (1) Curve 25519, for each of the three keys
```

### Optional card details

```bash
gpg --card-edit
# gpg/card> admin
# gpg/card> name           # cardholder name
# gpg/card> url            # where your public key can be downloaded, used by `use_card --fetch` (see 5.1)
```

## 3. Keys

There are two ways to get keys onto the card.

| | Generate on the card | Offline master key, then `keytocard` (**recommended**) |
|---|---|---|
| **Backup** | None. The private keys can never leave the card | The master key and subkeys are backed up offline |
| **Lost or broken card** | All signatures and encrypted files tied to those keys are lost; start again with a new identity | Load the same subkeys onto a new card, or revoke and replace them |
| **Second YubiKey** | Not possible with the same keys | Same subkeys on both cards ([section 6](#6-backup-yubikey)) |
| **Effort** | A few minutes | Needs an offline machine |

### Option A: generate on the card

```bash
gpg --card-edit
# gpg/card> admin
# gpg/card> generate       # answer "n" to "Make off-card backup of encryption key?"
```

This creates a master key with the signing, encryption and authentication keys
on the card. Skip to [Touch policies](#4-touch-policies).

### Option B: offline master key (recommended)

Do this on a machine that is not connected to a network, ideally the SCA
air-gapped USB stick (see
[Creating the SCA USB Stick](air-gapped-operations.md#creating-the-sca-usb-stick)
and [Using the Air-Gapped Environment](air-gapped-operations.md#using-the-air-gapped-environment)).
The stick runs from RAM, so nothing is left behind after shutdown unless you
copy it to a USB drive. Check that `gpg --card-status` works there; if
`scdaemon` is missing, copy its package to the stick with your other offline
packages.

**With sca.** Two commands do 3.1 to 3.4 below:

```bash
export GNUPGHOME="$(mktemp -d)"
sca security_key openpgp_key create --name "Alice Example" --email alice@example.com
sca security_key openpgp_key to_card --device <serial>
```

`create` makes the master key and the three subkeys (`--algo rsa4096` on
firmware before 5.2.3, `--expire` for the subkeys, default `2y`) and writes the
four backup files of 3.3 with mode 600 to `~/.sca/keys/openpgp/<FPR>/` (or
`--backup-dir DIR`), never overwriting one. Copy them, as 3.3 says, before
the next step. `to_card` moves each subkey to its slot and saves. It refuses
if another YubiKey is attached, a slot is already filled (`--force` replaces
it), or there is no backup of the key (`--no-backup-check`), and if anything
fails it quits without saving, so the subkeys stay on disk. gpg's pinentry asks
for the passphrase and admin PIN; see
[`sca security_key openpgp_key`](commands/security_key.md#sca-security_key-openpgp_key) for the
options. The steps below do the same by hand.

#### 3.1 Create the master key

The master key only certifies (signs other keys and your own subkeys). It never
goes on the card.

```bash
export GNUPGHOME="$(mktemp -d)"

gpg --quick-generate-key "Alice Example <alice@example.com>" ed25519 cert never
```

Note the fingerprint it prints (40 hex characters) and use it for `<FPR>`
below. `gpg --list-keys` shows it again.

#### 3.2 Add the subkeys

```bash
gpg --quick-add-key <FPR> ed25519 sign 2y     # [S] signing
gpg --quick-add-key <FPR> cv25519 encr 2y     # [E] encryption
gpg --quick-add-key <FPR> ed25519 auth 2y     # [A] authentication (SSH)
```

Use `rsa4096` (or `rsa2048`) in place of `ed25519`/`cv25519` on firmware
before 5.2.3. An expiry date on the subkeys (here 2 years) means a lost key
stops being valid by itself; you can extend it from the master key at any time
(see [Rotate or extend subkeys](#rotate-or-extend-subkeys)).

```bash
gpg --list-secret-keys --keyid-format long
# sec   ed25519/... [C]
# ssb   ed25519/... [S]
# ssb   cv25519/... [E]
# ssb   ed25519/... [A]
```

#### 3.3 Back up

Do this **before** `keytocard`. After `save`, the subkeys are no longer on
disk.

```bash
gpg --armor --export-secret-keys <FPR>    > master-and-subkeys.asc
gpg --armor --export-secret-subkeys <FPR> > subkeys.asc
gpg --armor --export <FPR>                > public.asc
cp "$GNUPGHOME/openpgp-revocs.d/<FPR>.rev" revoke.asc
```

GnuPG creates the revocation certificate (`openpgp-revocs.d/<FPR>.rev`) when
the master key is made. Copy these files, together with the admin PIN and reset
code, to an encrypted USB drive (or two) that stays offline. Only `public.asc`
leaves the offline machine.

Keep a copy of the whole `$GNUPGHOME` too: you will need it to rotate subkeys
or extend expiry dates (`sca security_key openpgp_key extend`, see
[Rotate or extend subkeys](#rotate-or-extend-subkeys)). A backup YubiKey can be
loaded from the `.asc` files alone ([section 6](#6-backup-yubikey)).

#### 3.4 Move the subkeys to the card

```bash
gpg --edit-key <FPR>
# gpg> key 1          # select the [S] subkey (marked with *)
# gpg> keytocard      # choose (1) Signature key
# gpg> key 1          # deselect it
# gpg> key 2          # select the [E] subkey
# gpg> keytocard      # choose (2) Encryption key
# gpg> key 2
# gpg> key 3          # select the [A] subkey
# gpg> keytocard      # choose (3) Authentication key
# gpg> save
```

`keytocard` asks for the passphrase of the key and then the **admin PIN**.

**What `save` deletes.** `keytocard` writes the subkey to the card straight
away. `save` then replaces each moved subkey in your local keyring with a
*stub*: a pointer saying "this key is on the card with serial number N". The
secret subkey material is gone from `$GNUPGHOME`; the master key is not
touched. If you `quit` without saving instead, the keys are on the card *and*
still on disk. That is how the [backup YubiKey](#6-backup-yubikey) is loaded.

Check the result:

```bash
gpg --card-status
# Signature key ....: <fingerprint>
# Encryption key....: <fingerprint>
# Authentication key: <fingerprint>

gpg --list-secret-keys
# ssb>  ed25519 ...    (the ">" means the key is on a card)
```

Shut down the offline machine, or remove `$GNUPGHOME` if you made it on a
normal one, once the backup is stored.

## 4. Touch policies

With a touch policy set, the YubiKey only signs, decrypts or authenticates
after you touch it, so malware that knows your PIN still can't use the key
without you noticing.

**With sca:**

```bash
sca security_key openpgp_key touch all on       # asks for the admin PIN once
sca security_key openpgp_key touch dec cached   # one key: sig, dec, aut or att
sca security_key openpgp_key touch --show       # the policy of each key
```

`touch` sets the policy of one key, or of every key on the card (`all`), and
prints the new policies as the card reports them. It needs `ykman` and no `sca`
configuration. It asks for the admin PIN once, or reads it from
`--admin-pin-file FILE`, and sends it to `ykman` on its stdin, so it never
appears on a command line or in `~/.sca/log`. It stops at the first key that
fails, so a wrong admin PIN costs one try. A key whose policy is already
`fixed` or `cached-fixed` is refused before the PIN is asked for. `ykman` 5.6
and later shows a touch policy only for a key on the card, and never for the
attestation key (`att`), so move your keys to the card (section 3) first; `touch`
sets and shows only the keys `ykman openpgp info` lists. With more
than one YubiKey attached, pick one with `--device SERIAL`. See
[the command reference](commands/security_key.md#sca-security_key-openpgp_key).

**By hand:**

```bash
ykman openpgp keys set-touch sig on     # asks for the admin PIN
ykman openpgp keys set-touch dec on     # the encryption key is called dec
ykman openpgp keys set-touch aut on
ykman openpgp info                      # shows the touch policy of each key
```

Leave out `ykman`'s `-a`/`--admin-pin` option: it puts the admin PIN on the
command line, where other users of the machine can read it.

`ykman openpgp info` (ykman 5.x) prints a block per key, and calls the
encryption key the Decryption key:

```text
Signature key:
  Fingerprint:  ...
  Touch policy: On

Decryption key:
  Fingerprint:  ...
  Touch policy: On

Authentication key:
  Fingerprint:  ...
  Touch policy: On
```

| Policy | Meaning |
|--------|---------|
| `off` | No touch needed (default) |
| `on` | Touch for every operation |
| `fixed` | Like `on`, but can't be turned off again without [resetting the OpenPGP applet](#reset-the-openpgp-applet), which deletes the keys on the card. `ykman` only: `sca` does not set it |
| `cached` | Touch once, then no touch needed for 15 seconds |
| `cached-fixed` | `cached`, and can't be changed without a reset. `ykman` only |

`fixed` protects against someone who learns your admin PIN and switches touch
off. The price is that changing your mind means resetting the applet and
loading the keys again.

`cached` is handy for `dec` (the encryption key) if you decrypt many files at once, and for `sig`
during a `git rebase` that re-signs many commits.

## 5. Daily use

### 5.1 Set up a new machine

The card holds the private keys, but GnuPG on each machine also needs your
public key, the stubs that point at the card, and to know that the key is your
own. With the YubiKey plugged in:

```bash
sca security_key openpgp_key use_card --import public.asc   # the public.asc that create wrote
sca security_key openpgp_key use_card --fetch               # or: from the URL set on the card
```

It imports the public key only if it holds no secret key, exactly one primary
key, and every key on the card as a subkey of it. Otherwise it stops, and
your keyring and trust stay as they were. `--fetch` downloads the key into a
temporary `GNUPGHOME` first, so it gets the same checks. Then it sets the
key's trust to ultimate (the card proves it is yours), creates the stubs, and
prints which card and key gpg now uses. It needs no PIN and does not change
the card.

#### By hand

```bash
gpg --import public.asc      # or: gpg --card-edit, then "fetch" if you set "url"
gpg --card-status            # creates the stubs for the keys on the card
```

Tell GnuPG that it is your own key:

```bash
gpg --edit-key <FPR>
# gpg> trust          # choose 5 (ultimate)
# gpg> quit
```

### 5.2 Sign and verify files

```bash
gpg --armor --detach-sign report.pdf       # writes report.pdf.asc
gpg --verify report.pdf.asc report.pdf
```

### 5.3 Encrypt and decrypt files

```bash
gpg --encrypt --recipient alice@example.com secrets.txt     # writes secrets.txt.gpg
gpg --encrypt --sign --recipient bob@example.com secrets.txt   # encrypt to Bob and sign
gpg --output secrets.txt --decrypt secrets.txt.gpg          # needs the card
```

Add `--recipient` once per person, and include yourself if you want to be able
to read the file later.

### 5.4 Git commit and tag signing

With the card plugged in and its public key imported (5.1):

```bash
sca security_key openpgp_git setup --dry-run   # show what it would change
sca security_key openpgp_git setup             # every repository; --local for this one only
sca security_key openpgp_git public_key        # for the Git host's GPG keys page
```

`sca security_key openpgp_git setup` needs no `sca` configuration. It reads the
`[S]` key's fingerprint from the card and sets `user.signingkey <FPR>!`,
`commit.gpgsign true` and `tag.gpgSign true` (`--no-tags` skips the last one).
Settings that already have the right value are left alone. If one has another
value, or `gpg.format` is set to `ssh` or `x509`, it lists them with the
command that accepts each and changes nothing.

Add the output of `sca security_key openpgp_git public_key` to your account on
the Git host (GitHub: *Settings → SSH and GPG keys*; GitLab: *Preferences →
GPG Keys*) so commits show as verified. The key's user IDs must include your
`git config user.email`; `setup` warns when they don't.

If the PIN prompt does not appear, set `GPG_TTY` in your shell profile
(`setup` prints this line, but does not edit shell files):

```bash
export GPG_TTY="$(tty)"
```

Check it:

```bash
git commit --allow-empty -m "test"   # asks for the user PIN (and touch, if set)
git log --show-signature -1
git tag -s v1.0 -m "v1.0"
git verify-tag v1.0
```

**By hand.** This is what `setup` and `public_key` do:

```bash
gpg --list-secret-keys --keyid-format long     # find the ID of the [S] subkey

git config --global user.signingkey <SIGNING-SUBKEY-ID>!
git config --global commit.gpgsign true
git config --global tag.gpgSign true

gpg --armor --export <FPR>                     # for the Git host
```

The `!` tells GnuPG to use exactly that subkey. You can also give the master
key's fingerprint; GnuPG then picks the newest usable signing subkey. If `git`
can't find `gpg`, set `git config --global gpg.program gpg`.

### 5.5 SSH

The authentication subkey can also be used for SSH through `gpg-agent`. See
[OpenPGP (gpg-agent) SSH](ssh-yubikey-options.md#openpgp-gpg-agent-ssh); you
can skip its step 1, since the `[A]` subkey is already on the card.
In short:

```bash
sca security_key openpgp_ssh setup --shell-rc ~/.bashrc
sca security_key openpgp_ssh public_key      # for ~/.ssh/authorized_keys
```

## 6. Backup YubiKey

Loading the same subkeys onto a second YubiKey means either card can sign and
decrypt. Do this on the offline machine, with the backup from
[section 3.3](#33-back-up). Set up the second card's PINs and retries first
([section 2](#2-set-up-the-card)).

### With sca

Plug in only the second YubiKey, then:

```bash
sca security_key openpgp_key to_card --from-backup --device <serial2>
```

It imports `subkeys.asc` (or `master-and-subkeys.asc`) from
`~/.sca/keys/openpgp/<FPR>/` (or `--backup-dir DIR`; `--fingerprint FPR` if
there is more than one key there) into a temporary `GNUPGHOME`, moves the
three subkeys to the card with the same checks as `to_card`, and deletes the
temporary folder. Your keyring and the backup files are not changed.

**The stub-switching caveat.** Each stub records the serial number of the card
it was made for. When you plug in the other YubiKey, GnuPG asks you to
"insert the card with serial number ..." and fails. Point the stubs at the
card that is plugged in now:

```bash
sca security_key openpgp_key use_card --device <serial>
```

Run it each time you swap cards. It needs no PIN, does not change the card,
and prints which card and key gpg now uses.

### By hand

```bash
export GNUPGHOME="$(mktemp -d)"     # a throwaway home, not your own keyring
gpg --import subkeys.asc            # or master-and-subkeys.asc

# Insert the second YubiKey
gpg --edit-key <FPR>
# gpg> key 1
# gpg> keytocard      # (1) Signature key
# gpg> key 1
# gpg> key 2
# gpg> keytocard      # (2) Encryption key
# gpg> key 2
# gpg> key 3
# gpg> keytocard      # (3) Authentication key
# gpg> quit           # or save: this home is deleted below anyway

gpgconf --kill all
rm -rf "$GNUPGHOME"; unset GNUPGHOME
```

If you do this in a copy of your `$GNUPGHOME` that still has the secret
subkeys, `quit` without saving, so they stay on disk for next time.

To switch cards by hand:

```bash
gpg-connect-agent "scd serialno" "learn --force" /bye
```

If that doesn't help, delete the stubs and let
`gpg --card-status` create them again:

```bash
gpg --with-keygrip --list-secret-keys <FPR>    # note the keygrips of the ssb> lines
rm ~/.gnupg/private-keys-v1.d/<KEYGRIP>.key    # for each of those keygrips
gpg --card-status
```

Only remove keygrips of `ssb>` lines (keys on a card). A keygrip of a key that
is *not* on a card is a real secret key.

## 7. Recovery

### Blocked user PIN

`gpg --card-status` shows the remaining tries under "PIN retry counter" (user
PIN, reset code, admin PIN).

#### With sca

```bash
sca security_key openpgp_unblock_pin                # with the admin PIN
sca security_key openpgp_unblock_pin --reset-code   # with the reset code instead
```

It asks for the admin PIN (or the reset code) and a new user PIN, typed twice,
and prints the retry counters at the end. If the user PIN isn't blocked, or the
admin PIN has one try left, it asks before going on (`--yes` skips the
question). With no admin PIN or reset code tries left, it stops and changes
nothing: see [Blocked admin PIN](#blocked-admin-pin). The YubiKey puts the user
PIN retry counter back to 3; set it again as in [Retries](#retries) if you use
another value. For unattended use, `--admin-pin-file`, `--reset-code-file` and
`--user-pin-file` read the PINs from files, and `--device SERIAL` picks the key;
see [the command reference](commands/security_key.md#sca-security_key-openpgp_unblock_pin).

#### By hand

With the **admin PIN**:

```bash
gpg --card-edit
# gpg/card> admin
# gpg/card> passwd
#   2 - unblock PIN       # asks for the admin PIN, then a new user PIN
```

With the **reset code** (no admin PIN needed):

```bash
gpg --card-edit
# gpg/card> unblock       # asks for the reset code, then a new user PIN
```

`ykman openpgp access unblock-pin` does the same with either one.

### Blocked admin PIN

The admin PIN can't be unblocked. [Reset the applet](#reset-the-openpgp-applet)
with `sca security_key openpgp_reset` and load the subkeys again from your
offline backup (as in [section 6](#6-backup-yubikey)); the command prints the
steps. With keys generated on the card (option A), they are lost.

### Lost or stolen card

The card's PIN protects the keys, but treat them as exposed: revoke the
subkeys that were on it and replace them with new ones.

#### With sca

On the offline machine, with the master key (the `$GNUPGHOME` you kept in
section 3.3):

```bash
sca security_key openpgp_key rotate
```

It lists the subkeys it will revoke and asks first (`--yes` skips the
question; without a terminal it needs it). Then it revokes every subkey that
isn't revoked yet, with the reason "key has been compromised", adds a new
`[S]`, `[E]` and `[A]` subkey (the same algorithm as the old ones unless
`--algo` says otherwise, expiring in 2 years unless `--expire` does), and
writes `master-and-subkeys-<time>.asc`, `subkeys-<time>.asc` and
`public-<time>.asc` to the backup folder (`~/.sca/keys/openpgp/<FPR>/`). The
old backup files are not changed. It refuses, changing nothing, where only
stubs or the public key of the master key are. Then:

1. **Copy the new backup files** to your offline backup drives:
   `master-and-subkeys-<time>.asc` and `subkeys-<time>.asc` are secret.
2. **Move the new subkeys to a new card** (set its PINs first with
   `openpgp_init`, as in [section 2](#2-set-up-the-card)):

   ```bash
   sca security_key openpgp_key to_card --device <new serial>
   ```

3. **A backup YubiKey** still holds the revoked subkeys. Load the new ones
   from the backup, replacing them (`to_card --from-backup` picks the newest
   `subkeys-<time>.asc`):

   ```bash
   sca security_key openpgp_key to_card --from-backup --device <backup serial> --force
   ```

4. **Publish the updated public key**: copy `public-<time>.asc` off the
   offline machine, run `gpg --import public-<time>.asc` on each machine you
   use, and update the key on your Git host, the keyservers or URL you use,
   and with the people who encrypt to you.

Old signatures stay valid; files encrypted to the old `[E]` subkey can still
be decrypted from the backup. If `rotate` fails after it changed the keyring,
it says what it revoked, added and wrote. Once it has added a subkey, finish
by hand as below: running it again would revoke the new subkeys too. See
[the command reference](commands/security_key.md#sca-security_key-openpgp_key).

#### By hand

On the offline machine:

1. **Revoke the subkeys** that were on the card:

   ```bash
   gpg --edit-key <FPR>
   # gpg> key 1
   # gpg> key 2
   # gpg> key 3
   # gpg> revkey          # choose a reason, e.g. "Key has been compromised"
   # gpg> save
   ```

2. **Add new subkeys** ([section 3.2](#32-add-the-subkeys)), back them up
   ([section 3.3](#33-back-up)) and move them to a new card
   ([section 3.4](#34-move-the-subkeys-to-the-card)).
3. **Publish the updated public key** (`gpg --armor --export <FPR>`): to your
   Git host, to keyservers or URL you use, and to the people who encrypt to you.
   Old signatures stay valid; files encrypted to the old `[E]` subkey can still
   be decrypted from the backup.

If you have a backup YubiKey with the same subkeys, it holds keys you have
just revoked: load the new subkeys onto it as well.

### Lost or exposed master key

If the **master key** itself is lost or exposed, revoke it with the
revocation certificate from [section 3.3](#33-back-up), publish the revoked
key, and start again with a new key ([section 3](#3-keys)).
Revocation is permanent: once the revoked key is published, the key and all
its subkeys can't be used again.

#### With sca

On any machine with the key in its keyring (the public key is enough) and the
backup folder:

```bash
sca security_key openpgp_key revoke --fingerprint <FPR>
```

It takes `revoke.asc` from the backup folder (`~/.sca/keys/openpgp/<FPR>/`,
or `--backup-dir`, or the file `--revocation-file` names) and checks that it
is a revocation certificate of that key before importing anything. It says
the revocation is permanent and asks first (`--yes` skips the question;
without a terminal it needs it). It removes the `:` GnuPG puts in front of
the certificate in a temporary copy, so the file itself is not changed,
imports it, and checks that gpg lists the key as revoked. The certificate
carries the reason "no reason specified". It then writes the revoked public
key to `revoked-public-<FPR>.asc` in the backup folder (or `--output`), and
says where to publish it:

1. your Git host: replace the key there;
2. the keyservers you use, or the URL stored on the card (what
   `use_card --fetch` reads);
3. the people who encrypt to you or check your signatures;
4. every other machine with the key: `gpg --import revoked-public-<FPR>.asc`.

If the key isn't in the keyring, import it first:
`gpg --import ~/.sca/keys/openpgp/<FPR>/public.asc`. A key that is already
revoked is left as it is. See
[the command reference](commands/security_key.md#sca-security_key-openpgp_key).

#### By hand

GnuPG puts a `:` in front of the certificate so that it can't be imported by
accident; remove that character first (in a copy), then:

```bash
gpg --import revoke.asc
gpg --armor --export <FPR>    # publish this
```

### Rotate or extend subkeys

To see when the subkeys expire, on any machine with the public key:

```bash
sca security_key openpgp_key extend --show
#   [S] <SUBFPR> expires 2028-12-04 (730 days left)
```

To extend all subkeys to two years from now, run this on the offline machine,
with the master key (the `$GNUPGHOME` you kept in section 3.3):

```bash
sca security_key openpgp_key extend --expire 2y
```

It extends every subkey that isn't revoked, including ones that have already
expired, and leaves the master key alone. It writes the updated public key to a
new `public-<time>.asc` in the backup folder (`~/.sca/keys/openpgp/<FPR>/`);
`public.asc` is not changed. Copy that file off the offline machine, run
`gpg --import public-<time>.asc` on each machine you use, and update the key on
your Git host. The keys on the card don't change, so there is no need to run
`keytocard` (or `to_card`) again.

`master-and-subkeys.asc` and `subkeys.asc` still hold the old expiry dates: a
keyring or backup YubiKey loaded from them needs `extend` again.

For a planned rotation, replace the subkeys rather than extend them: on the
offline machine, `sca security_key openpgp_key rotate --reason superseded`
revokes them as superseded and adds new ones, then move those to the cards as
in [Lost or stolen card](#lost-or-stolen-card).

By hand, name the subkeys: `'*'` only changes subkeys that haven't expired
yet.

```bash
gpg --list-keys --with-subkey-fingerprints <FPR>   # the subkey fingerprints
gpg --quick-set-expire <FPR> 2y <SUBFPR> <SUBFPR> <SUBFPR>
gpg --armor --export <FPR> > public.asc     # publish the updated key
```

### Reset the OpenPGP applet

The last resort, when the admin PIN is blocked or forgotten, or the card is in
an unknown state:

```bash
sca security_key openpgp_reset [--device SERIAL]
```

It shows the key's serial, `ykman openpgp info` and the fingerprints of the
keys on the card, and asks for the serial to be typed (without a terminal it
needs `--yes`). Then it resets the applet and prints the next steps:

```bash
sca security_key openpgp_init --device SERIAL       # new PINs
sca security_key openpgp_key to_card --from-backup --fingerprint <FPR> --device SERIAL
sca security_key openpgp_key use_card --device SERIAL
sca security_key openpgp_key touch --device SERIAL sig on   # only if it was set
```

`to_card` is offered when a backup of the card's keys is found under
`~/.sca/keys/openpgp/<FPR>/`; otherwise keys generated on the card are lost,
and a backup kept elsewhere is loaded with `--backup-dir DIR`. It needs no sca
configuration; see
[the command reference](commands/security_key.md#sca-security_key-openpgp_reset).

By hand:

```bash
ykman openpgp reset
```

Either way, this deletes **all** OpenPGP keys on the card and puts the PINs, reset code,
retries and touch policies back to their defaults. It is the only way to clear
a `fixed` or `cached-fixed` touch policy. It does
**not** touch the PIV applet, so your SCA keys and certificates stay. Do not
confuse it with `ykman piv reset`, which deletes the SCA keys.

## 8. Coexistence with PIV and SCA

SCA and the PIV tools (`ykman`, OpenSC, `ykcs11`) reach the YubiKey through
`pcscd`. GnuPG's `scdaemon` talks to it directly over CCID by default, and only
one of them can hold the device at a time. Symptoms are `gpg --card-status`
saying "No such device", or `sca security_key` commands failing after you used
GnuPG.

The fix (`disable-ccid` and `pcsc-shared` in `~/.gnupg/scdaemon.conf`, or
`gpgconf --kill scdaemon` to release the card) is described in
[OpenPGP Troubleshooting](ssh-yubikey-options.md#troubleshooting).

Other things to keep in mind:

- The OpenPGP PINs and the PIV PIN are separate. Blocking one does not block
  the other.
- `ykman openpgp reset` (`sca security_key openpgp_reset`) and `ykman piv reset`
  (`sca security_key reset`) each reset only their own applet.
- Touch policies are set separately: `sca security_key openpgp_key touch`
  (or `ykman openpgp keys set-touch`) for OpenPGP, the slot's policy for PIV (see
  [YubiKey Setup](yubikey.md)).

## Tested On

| Step | YubiKey model / firmware | OS | GnuPG / ykman | Tested by |
|------|--------------------------|----|---------------|-----------|
| Card setup (PINs, retries) | YubiKey 5 NFC / 5.7.4 | Debian 13 (trixie) | GnuPG 2.4.7 / ykman 5.6.1 | [`tests/hw/openpgp.sh`](../tests/hw/openpgp.sh) |
| Offline master key + `keytocard`, with `sca security_key openpgp_key` | YubiKey 5 NFC / 5.7.4 | Debian 13 (trixie) | GnuPG 2.4.7 / ykman 5.6.1 | [`tests/hw/openpgp.sh`](../tests/hw/openpgp.sh) |
| Touch policies (`off` only) | YubiKey 5 NFC / 5.7.4 | Debian 13 (trixie) | GnuPG 2.4.7 / ykman 5.6.1 | [`tests/hw/openpgp.sh`](../tests/hw/openpgp.sh) |
| File sign/encrypt, Git signing with `sca security_key openpgp_git`, SSH with `sca security_key openpgp_ssh` | YubiKey 5 NFC / 5.7.4 | Debian 13 (trixie) | GnuPG 2.4.7 / ykman 5.6.1 | [`tests/hw/openpgp.sh`](../tests/hw/openpgp.sh) |
| Backup YubiKey with `sca security_key openpgp_key to_card --from-backup` and `use_card` | YubiKey 5 NFC / 5.7.4 | Debian 13 (trixie) | GnuPG 2.4.7 / ykman 5.6.1 | [`tests/hw/openpgp.sh`](../tests/hw/openpgp.sh) |
| Change a PIN with `sca security_key openpgp_change_pin` (user, admin, reset code) | YubiKey 5 NFC / 5.7.4 | Debian 13 (trixie) | GnuPG 2.4.7 / ykman 5.6.1 | [`tests/hw/openpgp_change_pin.sh`](../tests/hw/openpgp_change_pin.sh) |
| Recovery: unblock the user PIN with `sca security_key openpgp_unblock_pin` (admin PIN and reset code) | YubiKey 5 NFC / 5.7.4 | Debian 13 (trixie) | GnuPG 2.4.7 / ykman 5.6.1 | [`tests/hw/openpgp_unblock_pin.sh`](../tests/hw/openpgp_unblock_pin.sh) |
| Recovery: lost card, `sca security_key openpgp_key rotate` (revokes the old subkeys) onto a new card and a backup card | YubiKey 5 NFC / 5.7.4 | Debian 13 (trixie) | GnuPG 2.4.7 / ykman 5.6.1 | [`tests/hw/openpgp.sh`](../tests/hw/openpgp.sh) |
| Reset the OpenPGP applet with `sca security_key openpgp_reset` | YubiKey 5 NFC / 5.7.4 | Debian 13 (trixie) | GnuPG 2.4.7 / ykman 5.6.1 | [`tests/hw/openpgp_reset.sh`](../tests/hw/openpgp_reset.sh) |
| `sca security_key openpgp_key` `create`, `extend`, `rotate` (a wrong passphrase changes nothing) and `revoke`, and the stubbed card steps of every `openpgp_*` command: software keys, no YubiKey | none | Debian 12 (bookworm) | GnuPG 2.2.40 | `tests/test_security_key_openpgp_*.sh` |
| The same: software keys, no YubiKey | none | Ubuntu 22.04 (jammy) | GnuPG 2.2.27 | `tests/test_security_key_openpgp_*.sh` |

Nobody runs touch policies other than `off` on hardware: the test key is never
touched. No test runs the by-hand steps (`--edit-key keytocard` per card,
switching stubs by hand), or a blocked admin PIN. To rerun the rows that name `openpgp.sh` on a test key:

```bash
yubikey-fixture run --timeout 600 tests/hw/openpgp.sh "$(git rev-parse HEAD)" 4
```

It prints the key model, firmware, OS and tool versions to fill in here. The
other rows are `tests/hw/openpgp_change_pin.sh`,
`tests/hw/openpgp_unblock_pin.sh` and `tests/hw/openpgp_reset.sh`, run the same way; `make check-hw` runs them all
(see CONTRIBUTING.md).

The software-key rows are the unit tests `tests/test_security_key_openpgp_*.sh`,
whose real-gpg parts skip without gpg. `make check-gnupg` runs them under GnuPG 2.2 and 2.4
(`debian:bookworm` and `debian:trixie` containers; needs docker and the
network) and prints the GnuPG version with each result. To run one release
only: `make check-gnupg GNUPG_IMAGES=debian:bookworm`. See CONTRIBUTING.md
(Tests).

## References

- [GnuPG manual: OpenPGP key management (`--quick-generate-key`, `--quick-add-key`, `--quick-set-expire`, `--edit-key`: `keytocard`, `revkey`, `trust`)](https://www.gnupg.org/documentation/manuals/gnupg/OpenPGP-Key-Management.html)
- [GnuPG manual: Scdaemon options](https://www.gnupg.org/documentation/manuals/gnupg/Scdaemon-Options.html)
- [GnuPG: Smartcard HOWTO (`--card-edit`, `passwd`, `unblock`)](https://www.gnupg.org/howtos/card-howto/en/smartcard-howto-single.html)
- [Yubico: Using your YubiKey with OpenPGP](https://support.yubico.com/hc/en-us/articles/360013790259-Using-Your-YubiKey-with-OpenPGP)
- [`ykman openpgp` documentation](https://docs.yubico.com/software/yubikey/tools/ykman/OpenPGP_Commands.html)
- [Git: Signing your work](https://git-scm.com/book/en/v2/Git-Tools-Signing-Your-Work)

---

## See Also

- [SSH with a YubiKey: Choosing a Method](ssh-yubikey-options.md) - PIV vs OpenPGP vs FIDO2 for SSH
- [YubiKey Setup](yubikey.md) - PIV setup for SCA
- [Air-Gapped Operations](air-gapped-operations.md) - The offline environment for the master key
