**What it does:**
- Picks the YubiKey as `fido2_init` does: `ykman list --serials`, and `--device SERIAL` when more than one is attached. Every `ykman` call names it with `--device <serial>`. A key without a serial (Security Key series) is used when it is the only one plugged in
- Stops, with nothing changed, when more than one YubiKey is attached (`ykman list`): `ykman fido reset` refuses then
- Shows `ykman --device <serial> fido info` and the `~/.ssh/id_*_sk*` private key files, listed as possibly affected because a FIDO2 key can't be matched to a serial. If `fido info` fails, it says so and goes on
- Asks for the serial to be typed (`reset` for a key without one). At a terminal it always asks; without one it needs `-y`, `--yes`, and otherwise stops with nothing changed
- Runs `ykman --device <serial> fido reset --force`, showing its output as it comes: ykman asks you to unplug the key and plug it back in, then to touch it within a few seconds. **This deletes every passkey and FIDO2 SSH key on the key, and its FIDO2 PIN.** PIV, OpenPGP and OTP are not touched. No PIN is needed, asked for or logged
- If ykman fails (the key was not re-plugged in time, or not touched), reports its last line, and nothing else runs
- Prints the next steps: `fido2_init`, `fido2_ssh create`, `fido2_git`, and registering passkeys again on websites

**Example:**
```bash
sca security_key fido2_reset --device 12345678     # type the serial, re-plug the key, touch it
sca security_key fido2_init --device 12345678      # a new FIDO2 PIN
sca security_key fido2_ssh create                  # a new FIDO2 SSH key
```

To delete one passkey or resident SSH key, while the FIDO2 PIN still works, use `sca security_key fido2_credentials delete` instead.

By hand, with only that key plugged in: `ykman --device 12345678 fido reset`. See [YubiKey Setup](../yubikey.md#fido2-and-passkeys).
