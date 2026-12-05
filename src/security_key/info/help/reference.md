**Example output:**
```
YubiKey PIV Slot Information
============================

Slot 9c (Digital Signature):
  Subject:   MyCompany SubCA - admin
  Expires:   Jan 21 19:16:13 2036 GMT
  Algorithm: rsaEncryption

Slot 82 (Retired Key 1 (CA)):
  Subject:   MyCompany CA
  Expires:   Jan 21 19:44:49 2036 GMT
  Algorithm: rsaEncryption

Note: Use 'sca security_key verify <entity>' to test if private keys are present.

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

OTP
===

Slot 1: programmed
Slot 2: empty
set up challenge-response in slot 2 with: sca security_key otp_chalresp setup --device 38263298
```

The PIV part comes first and is unchanged, so scripts that read it keep
working.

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
  PIN: it points to `sca security_key fido2_credentials list`.
- **OTP:** an empty slot 2 points to `sca security_key otp_chalresp setup`.

An application that is disabled is reported with the
`ykman --device SERIAL config usb --enable APP` command that turns it on; one
the key doesn't have is reported as not available. If ykman can't read an
application (for example while gpg's scdaemon holds the card, or without the
FIDO udev rules), its section says `could not read:` with ykman's message and
a hint, and the command still exits 0.
