**Example output:**
```
YubiKey PIV Slot Information
============================

PIN tries left: 3 of 3
PUK tries left: 3 of 3

Slot 9c (Digital Signature) - subca:
  Subject:   MyCompany SubCA - admin
  Expires:   Jan 21 19:16:13 2036 GMT
  Algorithm: rsaEncryption
  Key:       present, RSA2048
  Policies:  PIN once, touch always

Slot 82 (Retired Key 1) - ca:
  Subject:   MyCompany CA
  Expires:   Jan 21 19:44:49 2036 GMT
  Algorithm: rsaEncryption
  Key:       present, RSA4096
  Policies:  PIN once, touch always

Slot 95 (Retired Key 20):
  Certificate: none
  Key:       present, ECCP256
  Policies:  PIN never, touch never

YubiKey 38263298
================

Model:    YubiKey 5 NFC
Serial:   38263298
Firmware: 5.7.4
Applications (USB):
  OTP:          enabled
  FIDO U2F:     enabled
  FIDO2:        enabled
  OATH:         enabled
  PIV:          enabled
  OpenPGP:      enabled
  YubiHSM Auth: enabled

OpenPGP
=======

PIN tries left: user 3, reset code 0, admin 3
Keys on the card:
  signature:      (empty)
  encryption:     (empty)
  authentication: (empty)
no OpenPGP keys on the card: set the PINs with sca security_key openpgp_init --device 38263298, then create or move keys with sca security_key openpgp_key

FIDO2
=====

PIN: set, 8 tries left
list the credentials with: sca security_key fido2_credentials list --device 38263298 (asks for the FIDO2 PIN)
sudo with a touch: off. set it up with: sca security_key fido2_login register

OTP
===

Slot 1: programmed
Slot 2: empty
set up challenge-response in slot 2 with: sca security_key otp_chalresp setup --device 38263298
```

The PIV part comes first. It reads the key with `ykman --device SERIAL piv
info` and `piv keys info SLOT`, and with `yubico-piv-tool -a status` and
`-a read-certificate`, all of which need no PIN and spend no try.

- **Tries and hints:** `PIN tries left:` and `PUK tries left:` show
  `N of M`, or `blocked`. A PIN, PUK or management key still at its factory
  default is named, with `sca security_key init`. A blocked PIN points to
  `sca security_key unblock_pin`; a blocked PUK to `sca security_key reset`,
  which erases every PIV key and certificate. The commands name the entity
  when one entity is configured for the key's slots, else `<entity>`.
- **Slots:** every slot of 9a, 9c, 9d, 9e and 82 to 95 that holds a key or a
  certificate, `Slot 82 (Retired Key 1)` to `Slot 95 (Retired Key 20)` for
  the retired ones. The header ends with ` - <entity>` for each sca entity
  that uses a YubiKey, is configured for this key (or for none), and whose
  `pkcs11_id` maps to the slot, such as `- ca, user`. A slot without a
  certificate says `Certificate: none`; a key that is absent, `Key: none`.
  An empty PIV application says `No keys or certificates in the PIV slots.`
- **Policies:** from firmware 5.3 on, `Key:` and `Policies:` come from
  `ykman piv keys info`. On older firmware, which doesn't report them, both
  say `(not reported by this firmware)`, and the PUK tries too.
- **Without ykman,** or when `ykman piv info` fails (a
  `PIV details: could not read:` line says why), only the PIN tries and the
  slots with a certificate are shown.

The `Subject:`, `Expires:` and `Algorithm:` lines of a slot with a
certificate keep their format, so scripts that read them keep working. What
changed in the PIV part: the summary lines before the slots, the
` - <entity>` suffix on a slot header, slot 82 named `Retired Key 1` (no
longer `Retired Key 1 (CA)`), the `Key:` and `Policies:` lines, and the
`Note: Use 'sca security_key verify <entity>'...` line, which is gone.

When PIV can't be read, the PIV section gives the reason in a
`PIV: not read:` line instead of the slots, and the other sections follow as
usual. This is the case without `yubico-piv-tool` or `opensc-tool` (an
`sca install --fido2` or `--openpgp` setup), on a Security Key series key or a
key with CCID turned off, which PC/SC doesn't list, or when the PIV
application can't be reached:
```
YubiKey PIV Slot Information
============================

PIV: not read: yubico-piv-tool not found (install it with sca install --yubikey-support)

YubiKey 38263298
================
...
```
The key is then picked with ykman, `--device SERIAL` included. A key without
a serial, as some Security Key series keys are, is read when it is the only
key attached: its section is headed `YubiKey (no serial)` and the commands
suggested have no `--device`. The command exits 1 only when neither PC/SC
nor `ykman list` sees a key. The sections after it read only what needs no PIN, with
`ykman --device SERIAL info`, `openpgp info`, `fido info` and `otp info`;
gpg is not used.

- **OpenPGP:** ykman 5.6 and later lists the keys on the card with their
  fingerprints and touch policies, and `(empty)` for a slot without one. Older
  ykman lists only the touch policies; the section then says which slots hold
  a key is listed from ykman 5.6 on, and `gpg --card-status` shows it. A
  blocked user PIN points to `sca security_key openpgp_unblock_pin` (with
  `--reset-code` when the admin PIN is blocked too and the reset code has
  tries left), a blocked admin PIN to `sca security_key openpgp_reset`, which
  deletes the OpenPGP keys. Whether the admin PIN is still the default is not
  shown: ykman doesn't report it.
- **FIDO2:** with no PIN set, it points to `sca security_key fido2_init`. A
  blocked PIN is recovered only by `sca security_key fido2_reset`, which
  deletes the passkeys. The credentials are not listed, because that needs the
  PIN: it points to `sca security_key fido2_credentials list`. A last line,
  `sudo with a touch:`, says whether sudo takes a touch of this key: `on for
  this key`, `registered, not on` (with `sca security_key fido2_login enable
  sudo`), or `off` (with `sca security_key fido2_login register`, and
  `sca install --fido2` first when pam_u2f is missing). It reads only this
  computer's files: no PIN, touch or sudo. When the mapping file is a symlink
  or not yours, or the key has no serial, it points to
  `sca security_key fido2_login status`.
- **OTP:** an empty slot 2 points to `sca security_key otp_chalresp setup`.

An application that is disabled is reported with the
`ykman --device SERIAL config usb --enable APP` command that turns it on; one
the key doesn't have is reported as not available. If ykman can't read an
application (for example while gpg's scdaemon holds the card, or without the
FIDO udev rules), its section says `could not read:` with ykman's message and
a hint, and the command still exits 0.
