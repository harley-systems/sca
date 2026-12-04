**What it does:**
- `public_key`: picks the YubiKey (`--device`, or the only one attached), maps the entity's `<entity>_pkcs11_id` to its PIV slot (`user` → `01` → `9a`), runs `ykman --device <serial> piv keys export <slot>` and converts the key with `ssh-keygen -i -m PKCS8`. The key gets the comment `piv:<serial>:<slot>`. `-o FILE` writes it to FILE instead of stdout, and never overwrites an existing file
- `setup`: prints the `PKCS11Provider <module>` line for `~/.ssh/config` with this machine's ykcs11 module path, but never edits `~/.ssh/config`
- `setup --agent`: runs `ssh-add -s <module>`. The PIN comes from the entity's PIN file through an `SSH_ASKPASS` helper (OpenSSH 8.4 or newer), or from the terminal when there is no PIN file. It is never on a command line or in the log, and a failed `ssh-add` is never retried
- `setup --agent` refuses while more than one YubiKey is attached, even with `--device`, because `ssh-add -s` would try the PIN on every card. It warns which other slots of the card hold keys: the agent can use all of them. `-n`, `--dry-run` prints the `ssh-add` command and runs nothing

**Example:**
```bash
sca install --yubikey-support                        # ykman, ykcs11, openssh-client
sca security_key piv_ssh public_key -o ~/.ssh/id_piv.pub
eval "$(ssh-agent)"
sca security_key piv_ssh setup --agent
ssh-add -L                                           # the card's keys
ssh user@host
```

Don't forward an agent that holds the card (`ForwardAgent no`), above all when the card also holds the CA or SubCA key. See [SSH Integration](../ssh-integration.md) and [SSH with a YubiKey](../ssh-yubikey-options.md) for when to choose PIV.
