**What it does:**
- Both modes find the key the same way: `--key FILE` (a `.pub` file, or the key file next to it, whose `FILE.pub` is used), or else the single `~/.ssh/id_*_sk*.pub`, the names `fido2_ssh create` and `restore` write. With none or several, they stop and list the candidates. A `.pub` whose type is not `sk-ssh-ed25519@openssh.com` or `sk-ecdsa-sha2-nistp256@openssh.com` is refused
- `setup` checks that git is 2.34 or later and the OpenSSH client (`ssh -V`) 8.2 or later, and names the version it found when one is too old
- `setup` then sets `gpg.format ssh`, `user.signingkey <absolute path of the .pub>`, `commit.gpgsign true` and `tag.gpgSign true` (not with `--no-tags`) with `git config --global`, which honours `GIT_CONFIG_GLOBAL`, or with `git config --local` given `--local`. Only that scope is read and written
- `gpg.ssh.allowedSignersFile` is set to `~/.ssh/allowed_signers` when that scope has none; one already set is kept and used. `setup` appends `<email> <type> <base64>` to the file (creating its folder with mode 700) unless a line already lists the email for that key. The email is `--email`, or else `git config user.email`; one with a space or any of `, * ? " !` is refused, since the file reads those as lists and patterns
- Settings already right are left alone (`yes`, `on` and `1` count as true; `gpg.format` is compared ignoring case). If any setting has another value (e.g. `gpg.format openpgp`, or another `user.signingkey`), `setup` lists them all with the `git config` command that accepts each, writes nothing (the allowed signers file included) and exits 1. `-n`, `--dry-run` prints what would change and changes nothing
- `public_key` prints the `.pub` line as it is. `-o FILE` writes it to FILE instead of stdout, and never overwrites an existing file
- Neither mode needs `sca config` or the YubiKey. sca never asks for or sees the FIDO2 PIN, and never runs `ssh-keygen`: git runs `ssh-keygen -Y sign` for each signature, which needs a touch (and the FIDO2 PIN for a verify-required key). Keys served by an agent (`key::` signing keys) are not supported

**Example:**
```bash
sca install --fido2                           # openssh-client, libfido2-1, yubikey-manager
sca security_key fido2_ssh create             # or restore, on another machine
sca security_key fido2_git setup --dry-run
sca security_key fido2_git setup
sca security_key fido2_git public_key -o ~/git-signing.pub   # for GitHub or GitLab, as a Signing key
git commit --allow-empty -m test && git log --show-signature -1
```

See [FIDO2 SSH › Git commit signing](../ssh-yubikey-options.md#4-git-commit-signing) for the manual steps.
