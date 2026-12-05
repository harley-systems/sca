#!/bin/bash
# security_key fido2_git: the key is found (--key or the single
# ~/.ssh/id_*_sk*.pub) and must be a FIDO2 key, setup sets the signing
# settings and the allowed signers line once and never overwrites or
# half-applies them, --local, --no-tags and --dry-run do what they say, old
# git and OpenSSH are refused before anything is written, public_key prints
# the .pub line, and neither mode needs the sca configuration.
#
# git is the real one, with its global config in $HOME/gitconfig and no
# system config. the .pub files are written by hand: no device is needed. the
# version checks use exported git and ssh functions that answer --version and
# -V from $HOME/versions/git and $HOME/versions/ssh when those exist.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

export GIT_CONFIG_GLOBAL="$HOME/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
# HOME is a temporary folder, so this is outside any repository unless a
# case runs git init
GIT_CEILING_DIRECTORIES="$(dirname "$HOME")"
export GIT_CEILING_DIRECTORIES

# shellcheck disable=SC2317 # the stubs are called by sca
git() {
  if [ "$1" = --version ] && [ -f "$HOME/versions/git" ]; then
    cat "$HOME/versions/git"
    return
  fi
  command git "$@"
}
# shellcheck disable=SC2317
ssh() {
  if [ "$1" = -V ] && [ -f "$HOME/versions/ssh" ]; then
    cat "$HOME/versions/ssh" >&2
    return
  fi
  command ssh "$@"
}
export -f git ssh
# sca must never run ssh-keygen: this one only records that it was called
mkdir -p "$HOME/bin"
printf '#!/bin/sh\necho "ssh-keygen $*" >> "%s/keygen_calls"\nexit 1\n' "$HOME" > "$HOME/bin/ssh-keygen"
chmod +x "$HOME/bin/ssh-keygen"
PATH="$HOME/bin:$PATH"

gitconfig="$HOME/gitconfig"
config_file="$HOME/.sca/config/sca.config"
signers="$HOME/.ssh/allowed_signers"
ed_blob=AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAIEdvb2Q=
ec_blob=AAAAInNrLWVjZHNhLXNoYTItbmlzdHAyNTZAb3BlbnNzaC5jb20=
ed_key="$HOME/.ssh/id_ed25519_sk"

# one FIDO2 key in ~/.ssh, no git config, no allowed signers file, git and
# OpenSSH new enough, user.email set, and the current folder outside any
# repository
reset_state() {
  cd "$HOME" || exit 2
  rm -rf "$HOME/.ssh" "$HOME/versions" "$gitconfig" "$HOME/out" "$HOME/repo" "$HOME/keys"
  mkdir -p "$HOME/.ssh" "$HOME/versions" "$HOME/out"
  echo "sk-ssh-ed25519@openssh.com $ed_blob ssh:sca" > "$ed_key.pub"
  : > "$ed_key"
  echo "git version 2.43.0" > "$HOME/versions/git"
  echo "OpenSSH_9.6p1 Ubuntu-3ubuntu13, OpenSSL 3.0.13 30 Jan 2024" > "$HOME/versions/ssh"
  git config --global user.email test@example.org
}

checksum() {
  md5sum "$1" | cut -d' ' -f1
}

# everything below runs with no sca configuration
[ ! -e "$config_file" ] || fail "the test starts with a sca config"

# --- -h works without config
output="$(sca security_key fido2_git -h 2>&1)" || fail "fido2_git -h fails without config: $output"
[[ "$output" == *"fido2_git setup"* ]] || fail "fido2_git -h prints no syntax: $output"
output="$(sca security_key fido2_git setup -h 2>&1)" || fail "setup -h fails: $output"
output="$(sca security_key fido2_git public_key -h 2>&1)" || fail "public_key -h fails: $output"

# --- fresh setup sets every key and the allowed signers line, a second run
# changes nothing
reset_state
output="$(sca security_key fido2_git setup 2>&1)"
assert_eq 0 "$?" "first setup exit code: $output"
assert_eq ssh "$(git config --global gpg.format)" "gpg.format"
assert_eq "$ed_key.pub" "$(git config --global user.signingkey)" "user.signingkey"
assert_eq true "$(git config --global commit.gpgsign)" "commit.gpgsign"
assert_eq true "$(git config --global tag.gpgSign)" "tag.gpgSign"
assert_eq "$signers" "$(git config --global gpg.ssh.allowedSignersFile)" "gpg.ssh.allowedSignersFile"
assert_eq "test@example.org sk-ssh-ed25519@openssh.com $ed_blob" "$(cat "$signers" 2>/dev/null)" "allowed signers file"
[[ "$output" == *"set: git config --global user.signingkey $ed_key.pub"* ]] || fail "setup does not say what it set: $output"
[[ "$output" == *"append to: $signers"* ]] || fail "setup does not say it appended: $output"
[[ "$output" == *"sca security_key fido2_git public_key"* ]] || fail "setup does not point to public_key: $output"
[[ "$output" == *"Signing key"* ]] || fail "setup does not say to add a Signing key: $output"
[[ "$output" == *"git log --show-signature -1"* ]] || fail "setup does not print a test command: $output"
[[ "$output" == *"touch"* ]] || fail "setup does not mention the touch: $output"
[ ! -e "$config_file" ] || fail "setup creates a sca config"
before="$(checksum "$gitconfig")"
signers_before="$(checksum "$signers")"
output="$(sca security_key fido2_git setup 2>&1)"
assert_eq 0 "$?" "second setup exit code"
assert_eq "$before" "$(checksum "$gitconfig")" "git config after the second setup"
assert_eq "$signers_before" "$(checksum "$signers")" "allowed signers after the second setup"
[[ "$output" == *"already set: git config --global user.signingkey $ed_key.pub"* ]] || fail "second setup does not say already set: $output"
[[ "$output" == *"already present: 'test@example.org' in $signers"* ]] || fail "second setup, allowed signers: $output"
printf '%s\n' "$output" | grep -qE '^(set|append to): ' && fail "second setup changes something: $output"

# --- equivalent values are already set: SSH for ssh, yes for true
reset_state
git config --global gpg.format SSH
git config --global commit.gpgsign yes
before="$(checksum "$gitconfig")"
output="$(sca security_key fido2_git setup --no-tags 2>&1)"
assert_eq 0 "$?" "setup with equivalent values exit code"
[[ "$output" == *"already set: git config --global gpg.format ssh"* ]] || fail "gpg.format SSH is not already set: $output"
[[ "$output" == *"already set: git config --global commit.gpgsign true"* ]] || fail "commit.gpgsign yes is not already set: $output"
assert_eq SSH "$(git config --global gpg.format)" "gpg.format is not rewritten"

# --- the key: auto-detection with none, one ecdsa-sk, several
reset_state
rm "$ed_key.pub"
output="$(sca security_key fido2_git setup 2>&1)" && fail "setup exits 0 with no key"
[[ "$output" == *"no FIDO2 SSH key found"*"fido2_ssh create"*"fido2_ssh restore"*"--key"* ]] || fail "no key message: $output"
[ ! -e "$gitconfig.lock" ] && [ -z "$(git config --global gpg.format)" ] || fail "setup with no key writes the git config"
output="$(sca security_key fido2_git public_key 2>&1)" && fail "public_key exits 0 with no key"
echo "sk-ecdsa-sha2-nistp256@openssh.com $ec_blob ssh:sca" > "$HOME/.ssh/id_ecdsa_sk_rk_sca.pub"
output="$(sca security_key fido2_git setup 2>&1)" || fail "setup with one ecdsa-sk key: $output"
assert_eq "$HOME/.ssh/id_ecdsa_sk_rk_sca.pub" "$(git config --global user.signingkey)" "the one ecdsa-sk key"
echo "sk-ssh-ed25519@openssh.com $ed_blob" > "$ed_key.pub"
before="$(checksum "$gitconfig")"
output="$(sca security_key fido2_git setup 2>&1)" && fail "setup exits 0 with two keys"
[[ "$output" == *"$HOME/.ssh/id_ecdsa_sk_rk_sca.pub"*"$ed_key.pub"*"2 FIDO2 SSH keys found"*"--key"* ]] || \
  [[ "$output" == *"$ed_key.pub"*"$HOME/.ssh/id_ecdsa_sk_rk_sca.pub"*"2 FIDO2 SSH keys found"*"--key"* ]] || \
  fail "two keys message does not list both: $output"
assert_eq "$before" "$(checksum "$gitconfig")" "git config with two keys"
output="$(sca security_key fido2_git public_key 2>&1)" && fail "public_key exits 0 with two keys"
[[ "$output" == *"2 FIDO2 SSH keys found"* ]] || fail "public_key, two keys message: $output"
# a non-sk id_* key is not a candidate
reset_state
echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA== me" > "$HOME/.ssh/id_ed25519.pub"
assert_succeeds sca security_key fido2_git setup

# --- --key: the .pub, the private key next to it, a relative path, a missing one
reset_state
mkdir -p "$HOME/keys/with space"
key2="$HOME/keys/with space/signing"
echo "sk-ecdsa-sha2-nistp256@openssh.com $ec_blob" > "$key2.pub"
output="$(sca security_key fido2_git setup --key "$key2" 2>&1)" || fail "setup --key with the private key path: $output"
assert_eq "$key2.pub" "$(git config --global user.signingkey)" "--key private key path"
assert_eq "test@example.org sk-ecdsa-sha2-nistp256@openssh.com $ec_blob" "$(cat "$signers")" "allowed signers with --key"
reset_state
mkdir -p "$HOME/keys"
echo "sk-ecdsa-sha2-nistp256@openssh.com $ec_blob" > "$HOME/keys/k.pub"
cd "$HOME/keys" || exit 2
output="$(sca security_key fido2_git setup --key k.pub 2>&1)" || fail "setup --key relative: $output"
assert_eq "$HOME/keys/k.pub" "$(git config --global user.signingkey)" "--key relative path is made absolute"
cd "$HOME" || exit 2
reset_state
output="$(sca security_key fido2_git setup --key "$HOME/keys/missing" 2>&1)" && fail "setup exits 0 with a missing --key"
[[ "$output" == *"'$HOME/keys/missing.pub' does not exist"* ]] || fail "missing --key message: $output"
[ -z "$(git config --global gpg.format)" ] || fail "setup with a missing key writes the git config"

# --- a key that is not a FIDO2 key is refused
reset_state
mkdir -p "$HOME/keys"
echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA== me" > "$HOME/keys/plain.pub"
output="$(sca security_key fido2_git setup --key "$HOME/keys/plain.pub" 2>&1)" && fail "setup exits 0 with an ssh-ed25519 key"
[[ "$output" == *"'ssh-ed25519' key, not a FIDO2 SSH key"* ]] || fail "non-sk key message: $output"
[ -z "$(git config --global gpg.format)" ] || fail "setup with a non-sk key writes the git config"
[ ! -e "$signers" ] || fail "setup with a non-sk key writes the allowed signers file"
assert_fails sca security_key fido2_git public_key --key "$HOME/keys/plain.pub"
echo "sk-ssh-ed25519@openssh.com" > "$HOME/keys/short.pub"
assert_fails sca security_key fido2_git setup --key "$HOME/keys/short.pub"
cp "$HOME/keys/plain.pub" "$HOME/.ssh/id_ed25519_sk.pub"
assert_fails sca security_key fido2_git setup

# --- conflicts: listed, nothing written, exit 1
reset_state
git config --global gpg.format openpgp
git config --global user.signingkey 0123456789ABCDEF
git config --global commit.gpgsign false
before="$(checksum "$gitconfig")"
output="$(sca security_key fido2_git setup 2>&1)"
assert_eq 1 "$?" "setup exit code with conflicts"
assert_eq "$before" "$(checksum "$gitconfig")" "git config after a conflict"
[ ! -e "$signers" ] || fail "a conflict still writes the allowed signers file"
[ -z "$(git config --global tag.gpgSign)" ] || fail "a conflict still writes tag.gpgSign"
[[ "$output" == *"current: openpgp"*"wanted:  ssh"*"git config --global gpg.format 'ssh'"* ]] || fail "gpg.format openpgp is no conflict: $output"
[[ "$output" == *"current: 0123456789ABCDEF"*"git config --global user.signingkey '$ed_key.pub'"* ]] || fail "user.signingkey is no conflict: $output"
[[ "$output" == *"current: false"* ]] || fail "commit.gpgsign false is no conflict: $output"
[[ "$output" == *"3 conflicting"*"docs/ssh-yubikey-options.md"* ]] || fail "conflicts are not counted, or no docs pointer: $output"

# --- an allowed signers file already set is reused, ~ expanded, and appended to
reset_state
printf '%s' "other@example.org ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA==" > "$HOME/trusted"
# shellcheck disable=SC2088 # git expands the ~
git config --global gpg.ssh.allowedSignersFile '~/trusted'
output="$(sca security_key fido2_git setup 2>&1)" || fail "setup with an allowed signers file set: $output"
# shellcheck disable=SC2088
assert_eq '~/trusted' "$(git config --global gpg.ssh.allowedSignersFile)" "the allowed signers setting is kept"
assert_eq "$(printf '%s\n' "other@example.org ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA==" "test@example.org sk-ssh-ed25519@openssh.com $ed_blob")" \
  "$(cat "$HOME/trusted")" "the key is appended on a line of its own"
[ ! -e "$signers" ] || fail "setup writes ~/.ssh/allowed_signers when another file is set"
# a line listing the email among others, with options, counts as present
reset_state
echo "a@example.org,test@example.org namespaces=\"git\" sk-ssh-ed25519@openssh.com $ed_blob c" > "$signers"
signers_before="$(checksum "$signers")"
output="$(sca security_key fido2_git setup 2>&1)" || fail "setup with the line present: $output"
assert_eq "$signers_before" "$(checksum "$signers")" "allowed signers with the line present"
[[ "$output" == *"already present"* ]] || fail "setup does not say the line is present: $output"
# the same key for another email, or a commented line, is not
reset_state
printf '%s\n' "# test@example.org sk-ssh-ed25519@openssh.com $ed_blob" \
  "other@example.org sk-ssh-ed25519@openssh.com $ed_blob" > "$signers"
sca security_key fido2_git setup >/dev/null 2>&1 || fail "setup with the key for another email"
assert_eq 1 "$(grep -c "^test@example.org " "$signers")" "the line for test@example.org"

# --- email: --email wins, none is an error, patterns are refused
reset_state
sca security_key fido2_git setup --email me@example.org >/dev/null 2>&1 || fail "setup --email"
assert_eq "me@example.org sk-ssh-ed25519@openssh.com $ed_blob" "$(cat "$signers")" "--email in the allowed signers file"
reset_state
git config --global --unset user.email
output="$(sca security_key fido2_git setup 2>&1)" && fail "setup exits 0 with no email"
[[ "$output" == *"--email"*"user.email"* ]] || fail "no email message: $output"
[ -z "$(git config --global gpg.format)" ] || fail "setup with no email writes the git config"
for bad in '*@example.org' 'a@example.org,b@example.org' 'a b@example.org' 'a?@example.org' '!a@example.org' 'a"@example.org'; do
  output="$(sca security_key fido2_git setup --email "$bad" 2>&1)" && fail "setup accepts the email '$bad'"
  [[ "$output" == *"plain address"* ]] || fail "bad email '$bad' message: $output"
done
[ ! -e "$signers" ] || fail "a refused email writes the allowed signers file"

# --- --no-tags leaves tag.gpgSign alone
reset_state
sca security_key fido2_git setup --no-tags >/dev/null 2>&1 || fail "setup --no-tags"
assert_eq true "$(git config --global commit.gpgsign)" "commit.gpgsign with --no-tags"
[ -z "$(git config --global tag.gpgSign)" ] || fail "setup --no-tags sets tag.gpgSign"

# --- --dry-run creates and changes nothing, and still checks conflicts
reset_state
before="$(checksum "$gitconfig")"
output="$(sca security_key fido2_git setup --dry-run 2>&1)"
assert_eq 0 "$?" "setup --dry-run exit code"
assert_eq "$before" "$(checksum "$gitconfig")" "git config after --dry-run"
[ ! -e "$signers" ] || fail "setup --dry-run creates the allowed signers file"
[[ "$output" == *"would set: git config --global gpg.format ssh"* ]] || fail "setup --dry-run does not say what it would do: $output"
[[ "$output" == *"would append to: $signers"* ]] || fail "setup --dry-run, allowed signers: $output"
rm -rf "$HOME/.ssh/nested"
git config --global gpg.ssh.allowedSignersFile "$HOME/.ssh/nested/signers"
assert_succeeds sca security_key fido2_git setup -n
[ ! -e "$HOME/.ssh/nested" ] || fail "setup -n creates the allowed signers folder"
git config --global commit.gpgsign false
before="$(checksum "$gitconfig")"
assert_fails sca security_key fido2_git setup -n
assert_eq "$before" "$(checksum "$gitconfig")" "git config after setup -n with a conflict"
# without -n, the folder is created with mode 700
git config --global commit.gpgsign true
sca security_key fido2_git setup >/dev/null 2>&1 || fail "setup with a nested allowed signers file"
assert_eq 700 "$(stat -c %a "$HOME/.ssh/nested" 2>/dev/null)" "mode of the allowed signers folder"
assert_file_exists "$HOME/.ssh/nested/signers" "the nested allowed signers file"

# --- --local writes the repository's config, and reads only it
reset_state
git init -q "$HOME/repo"
git config --global user.signingkey 0123456789ABCDEF
before="$(checksum "$gitconfig")"
cd "$HOME/repo" || exit 2
output="$(sca security_key fido2_git setup --local 2>&1)"
assert_eq 0 "$?" "setup --local exit code: $output"
assert_eq ssh "$(git config --local gpg.format)" "local gpg.format"
assert_eq "$ed_key.pub" "$(git config --local user.signingkey)" "local user.signingkey"
assert_eq true "$(git config --local commit.gpgsign)" "local commit.gpgsign"
assert_eq true "$(git config --local tag.gpgSign)" "local tag.gpgSign"
assert_eq "$signers" "$(git config --local gpg.ssh.allowedSignersFile)" "local gpg.ssh.allowedSignersFile"
assert_eq "$before" "$(checksum "$gitconfig")" "the global config after setup --local"
[[ "$output" == *"set: git config --local user.signingkey"* ]] || fail "setup --local output: $output"
cd "$HOME" || exit 2
output="$(sca security_key fido2_git setup --local 2>&1)" && fail "setup --local exits 0 outside a repository"
[[ "$output" == *"--local must be run inside a git repository"* ]] || fail "setup --local outside a repository: $output"

# --- git and OpenSSH versions, checked before anything is written
reset_state
echo "git version 2.33.8" > "$HOME/versions/git"
output="$(sca security_key fido2_git setup 2>&1)" && fail "setup exits 0 with git 2.33"
[[ "$output" == *"git 2.33 is too old"*"2.34 or later"* ]] || fail "old git message: $output"
[ -z "$(git config --global gpg.format)" ] && [ ! -e "$signers" ] || fail "setup with old git writes something"
echo "git version 2.34.1 (Apple Git-1)" > "$HOME/versions/git"
assert_succeeds sca security_key fido2_git setup
reset_state
echo "git version unknown" > "$HOME/versions/git"
output="$(sca security_key fido2_git setup 2>&1)" && fail "setup exits 0 with an unknown git version"
[[ "$output" == *"could not tell the git version"* ]] || fail "unknown git version message: $output"
reset_state
echo "OpenSSH_8.1p1, OpenSSL 1.1.1" > "$HOME/versions/ssh"
output="$(sca security_key fido2_git setup 2>&1)" && fail "setup exits 0 with OpenSSH 8.1"
[[ "$output" == *"OpenSSH 8.1 is too old"*"8.2 or later"* ]] || fail "old OpenSSH message: $output"
[ -z "$(git config --global gpg.format)" ] && [ ! -e "$signers" ] || fail "setup with old OpenSSH writes something"
echo "OpenSSH_8.2p1 Ubuntu-4, OpenSSL 1.1.1f" > "$HOME/versions/ssh"
assert_succeeds sca security_key fido2_git setup
reset_state
echo "Sun_SSH_1.1" > "$HOME/versions/ssh"
output="$(sca security_key fido2_git setup 2>&1)" && fail "setup exits 0 with an unknown OpenSSH"
[[ "$output" == *"could not tell the OpenSSH version"* ]] || fail "unknown OpenSSH message: $output"
# public_key needs neither
assert_succeeds sca security_key fido2_git public_key

# --- public_key prints the .pub line as it is, alone on stdout
reset_state
stdout="$(sca security_key fido2_git public_key 2>/dev/null)"
assert_eq 0 "$?" "public_key exit code"
assert_eq "sk-ssh-ed25519@openssh.com $ed_blob ssh:sca" "$stdout" "public_key stdout"
assert_eq "sk-ssh-ed25519@openssh.com $ed_blob ssh:sca" \
  "$(sca security_key fido2_git public_key --key "$ed_key" 2>/dev/null)" "public_key --key"
[ ! -e "$config_file" ] || fail "public_key creates a sca config"

# --- public_key -o writes the file, and never overwrites one
reset_state
output_file="$HOME/out/signing key.pub"
sca security_key fido2_git public_key -o "$output_file" >/dev/null 2>&1 || fail "public_key -o"
assert_eq "sk-ssh-ed25519@openssh.com $ed_blob ssh:sca" "$(cat "$output_file" 2>/dev/null)" "public_key -o file"
assert_eq 644 "$(stat -c %a "$output_file")" "mode of the -o file"
echo "keep me" > "$output_file"
output="$(sca security_key fido2_git public_key --output "$output_file" 2>&1)" \
  && fail "public_key -o onto an existing file exits 0"
[[ "$output" == *"already exists"* ]] || fail "public_key -o onto an existing file: $output"
assert_eq "keep me" "$(cat "$output_file")" "existing -o file is untouched"
assert_eq "signing key.pub" "$(ls -A "$HOME/out")" "public_key -o leaves no temporary file"

# --- sca never runs ssh-keygen
[ ! -e "$HOME/keygen_calls" ] || fail "sca runs ssh-keygen: $(cat "$HOME/keygen_calls")"

# --- bad options and arguments are refused
assert_fails sca security_key fido2_git
assert_fails sca security_key fido2_git frobnicate
assert_fails sca security_key fido2_git setup --no-such-option
assert_fails sca security_key fido2_git setup extra
assert_fails sca security_key fido2_git public_key extra

# --- missing git or ssh-keygen names what to install
reset_state
notools_path="$HOME/bin-notools"
mkdir -p "$notools_path"
for tool in bash cat dirname getopt grep mkdir mktemp mv rm sed awk tail chmod; do
  ln -s "$(command -v "$tool")" "$notools_path/$tool"
done
export -n -f git ssh
output="$(PATH="$notools_path" sca security_key fido2_git setup 2>&1)" && fail "setup exits 0 without git"
[[ "$output" == *"git not found"*"2.34 or later"* ]] || fail "setup, missing git message: $output"
ln -s "$(type -P git)" "$notools_path/git"
output="$(PATH="$notools_path" sca security_key fido2_git setup 2>&1)" && fail "setup exits 0 without ssh-keygen"
[[ "$output" == *"ssh-keygen not found"*"sca install --fido2"* ]] || fail "setup, missing ssh-keygen message: $output"
[ -z "$(command git config --global gpg.format)" ] || fail "setup without its tools changes something"

test_done
