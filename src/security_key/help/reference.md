### Choosing a key: `--device SERIAL`

Every `security_key` subcommand except `fido2_git`, `fido2_ssh`, `openpgp_ssh`, `openpgp_git` and `openpgp_key create` accepts `--device SERIAL`, the YubiKey's hardware serial as printed by `sca security_key id` (or `ykman list --serials`). The serial is passed on to the tools: `yubico-piv-tool` is pointed at that key's reader, and `pkcs11-tool` at its `YubiKey PIV #<serial>` token.

- `info` and `verify`: with one key attached, `--device` is optional and nothing changes. With more than one attached and no `--device`, the command prints the attached serials and exits non-zero rather than pick one.
- `change_pin`, `get_crt`, `init`, `reset`, `unblock_pin`, `upload` and `wait_for`: these wait for the entity's configured key (`<entity>_security_key_id`). `--device` waits for the named key instead, which is how a second (backup) key of the same entity is reached. If no key is configured and more than one is attached, they refuse in the same way.
- `id`: lists only the named key, and fails if it is not attached.
- `openpgp_init`: finds the keys with `ykman list --serials` alone, and refuses, as `info` does, when more than one is attached and no `--device` is given. It then makes gpg act on that key, and refuses if it can not.
- `fido2_init`: picks the key with `ykman list --serials`, as `openpgp_init` does, and passes `--device <serial>` to every `ykman` call. A key with no serial (Security Key series keys are FIDO-only and often have none) is used without `--device` when `ykman list` shows it as the only key plugged in.
- `fido2_reset`: picks the key as `fido2_init` does, and passes `--device <serial>` to every `ykman` call. `ykman fido reset` works only with one YubiKey connected, so it stops when another is attached.
- `openpgp_change_pin` and `openpgp_unblock_pin`: pick the key and make gpg act on it as `openpgp_init` does.
- `openpgp_reset`: picks the key as `openpgp_init` does, and passes `--device <serial>` to every `ykman` call. gpg only reads the card's fingerprints, before the reset.
- `openpgp_key to_card`: gpg writes to whichever OpenPGP card it finds, so `--device` is not passed on; `to_card` refuses unless that card has the given serial. Without `--device`, it refuses when more than one key is attached.
- `openpgp_key touch`: picks the key as `openpgp_init` does, and passes `--device <serial>` to every `ykman` call.
- `oath`: picks the key as `fido2_init` does, and passes `--device <serial>` to every `ykman` call. `add --backup-device SERIAL` also writes to a second key, which must be attached and differ from `--device`; `--device` is then required.
- `otp_chalresp`: talks to the OTP application over USB HID, so it picks the key from `ykman list --serials` rather than the PC/SC readers, and passes `--device <serial>` to every `ykman` call. With more than one key attached it needs `--device`, as `info` does.

```bash
sca security_key id                         # 12345678 0
                                            # 87654321 1
sca security_key info --device 87654321
sca security_key upload --device 87654321 subca crt
```

If one attached reader's name is contained in another's, `yubico-piv-tool` cannot tell those two keys apart. In that case `sca` refuses and asks you to attach only the key you want to use.
