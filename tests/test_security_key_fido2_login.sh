#!/bin/bash
# security_key fido2_login: register adds pamu2fcfg's credential to
# ~/.config/Yubico/u2f_keys (a new line for the first key, the same line with
# --backup), keeps every other line, and refuses a key sca registered already,
# --backup without a line, a second key without --backup, more than one key
# attached, a symlinked or foreign mapping file, and --pin without a terminal
# or a FIDO2 PIN; a failed pamu2fcfg changes nothing. enable sudo inserts one
# sca block before the first auth rule (Debian and Fedora), after a backup,
# and refuses with no key, no pam_u2f.so, a foreign pam_u2f line, no auth rule
# or no terminal without -f; disable sudo restores the file byte for byte, and
# leaves a hand-edited line alone.
#
# pamu2fcfg, ykman and sudo are executable shims first on PATH, so that they
# also reach the sca run under script(1) for the terminal cases. they log
# their argv to $HOME/stub/<name>.log. the key is the folder $HOME/stub:
# serials ('ykman list --serials'), pin (absent: no FIDO2 PIN), retries, and
# the flag files pamu2fcfg_fails and pamu2fcfg_garbage. pam.d and the pam
# module live under SCA_FIDO2_LOGIN_ROOT, a fake root.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

# next to the built sca rather than in TMPDIR, which may be mounted noexec
shim_dir="$(mktemp -d "$(dirname "${SCA}")/test-fido2-login.XXXXXX")" || exit 2
test_cleanup+=("${shim_dir}")

cat > "${shim_dir}/pamu2fcfg" <<'EOF'
#!/bin/bash
S="$HOME/stub"
printf '%s\n' "$*" >> "$S/pamu2fcfg.log"
if [ -f "$S/pamu2fcfg_fails" ]; then echo "error: fido_dev_make_cred (63) FIDO_ERR_USER_ACTION_TIMEOUT" >&2; exit 1; fi
if [ -f "$S/pamu2fcfg_garbage" ]; then echo "Something odd"; exit 0; fi
n=$(($(cat "$S/counter" 2>/dev/null || echo 0) + 1))
echo $n > "$S/counter"
options=+presence
user=''
while [ $# -gt 0 ]; do
  case "$1" in
    -u ) user=$2; shift ;;
    -n ) user='' ;;
    -N ) options=+presence+pin ;;
  esac
  shift
done
# pamu2fcfg prints no newline at the end
printf '%s:kh%sAbCdEfGhIjKlMnOpQrStUv+/w==,pub%sXyZ0123456789+/==,es256,%s' \
  "$user" "$n" "$n" "$options"
EOF
cat > "${shim_dir}/ykman" <<'EOF'
#!/bin/bash
S="$HOME/stub"
printf '%s\n' "$*" >> "$S/ykman.log"
if [ "$*" = "list --serials" ]; then cat "$S/serials"; exit 0; fi
if [ "$*" = "list" ]; then
  while read -r s; do echo "YubiKey 5 NFC (5.7.4) [OTP+FIDO+CCID] Serial: $s"; done < "$S/serials"
  exit 0
fi
[ "$1" = --device ] && shift 2
if [ "$*" = "fido info" ]; then
  if [ ! -f "$S/pin" ]; then echo "PIN:                          Not set"
  else echo "PIN:                          $(cat "$S/retries") attempt(s) remaining"
  fi
  echo "Minimum PIN length:           4"
  exit 0
fi
echo "Error: unexpected ykman call" >&2
exit 2
EOF
cat > "${shim_dir}/sudo" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >> "$HOME/stub/sudo.log"
exec "$@"
EOF
chmod +x "${shim_dir}/pamu2fcfg" "${shim_dir}/ykman" "${shim_dir}/sudo"

PATH="${shim_dir}:${PATH}"
# if bash skipped the shims (noexec mount), every check below would pass unseen
if [ "$(command -v pamu2fcfg)" != "${shim_dir}/pamu2fcfg" ]; then
  echo "error: can't run the shims in ${shim_dir} (noexec?)" >&2
  exit 2
fi

S="$HOME/stub"
root="$HOME/root"
export SCA_FIDO2_LOGIN_ROOT="$root"
unset XDG_CONFIG_HOME
user=$(id -un)
keys="$HOME/.config/Yubico/u2f_keys"
records="$HOME/.sca/fido2_login/registered"
pam="$root/etc/pam.d/sudo"
module="$root/usr/lib/x86_64-linux-gnu/security/pam_u2f.so"
marker='# added by sca security_key fido2_login enable sudo'
line='auth       sufficient   pam_u2f.so cue'
first=11111111
second=22222222

debian_sudo='#%PAM-1.0

# Set up user limits from /etc/security/limits.conf.
session    required   pam_limits.so

session    required   pam_env.so readenv=1 user_readenv=0
session    required   pam_env.so readenv=1 envfile=/etc/default/locale user_readenv=0

@include common-auth
@include common-account
@include common-session-noninteractive
'
fedora_sudo='#%PAM-1.0
auth       include      system-auth
account    include      system-auth
password   include      system-auth
session    optional     pam_keyinit.so revoke
session    required     pam_limits.so
session    include      system-auth
'

# one key attached with a FIDO2 PIN, nothing registered, a Debian sudo file
# and pam_u2f.so installed
reset_state() {
  rm -rf "$S" "$root" "$HOME/.config" "$HOME/.sca"
  mkdir -p "$S" "$root/etc/pam.d" "${module%/*}"
  echo $first > "$S/serials"
  echo 8 > "$S/retries"
  echo 4711 > "$S/pin"
  printf '%s' "$debian_sudo" > "$pam"
  : > "$module"
}

# register_ok WHAT ARGS... - register succeeds
register_ok() {
  local what=$1
  shift
  output="$(sca security_key fido2_login register "$@" 2>&1)" \
    || fail "$what: register $*: ${output}"
}

# assert_no_pamu2fcfg WHAT - pamu2fcfg never ran
assert_no_pamu2fcfg() {
  [ -s "$S/pamu2fcfg.log" ] && fail "$1: pamu2fcfg ran: $(cat "$S/pamu2fcfg.log")"
  return 0
}

# creds - the number of credentials of the user in the mapping file
creds() {
  awk -F: -v u="$user" '$1 == u { print NF - 1; exit }' "$keys"
}

# --- register -----------------------------------------------------------------

# the first key: a new line, the folder 0700, the file 0600, a record
reset_state
register_ok "first key"
assert_eq "-u $user" "$(cat "$S/pamu2fcfg.log")" "first key: pamu2fcfg args"
assert_eq "$user:kh1AbCdEfGhIjKlMnOpQrStUv+/w==,pub1XyZ0123456789+/==,es256,+presence" \
  "$(cat "$keys")" "first key: the mapping file"
[ "$(tail -c 1 "$keys" | od -An -c | tr -d ' ')" = '\n' ] || fail "first key: the line ends with a newline"
assert_eq 700 "$(stat -c %a "${keys%/*}")" "first key: the folder mode"
assert_eq 600 "$(stat -c %a "$keys")" "first key: the file mode"
assert_eq "$first $user kh1AbCdEfGhIjKlM" "$(cat "$records")" "first key: the record"
[[ "$output" == *"registered the YubiKey $first for $user in $keys: 1 key(s) now."* ]] \
  || fail "first key: the result: $output"
[[ "$output" == *"sca security_key fido2_login enable sudo"* ]] \
  || fail "first key: the next step: $output"
[ -n "$(find "${keys%/*}" -mindepth 1 ! -name u2f_keys)" ] && fail "first key: a temporary file is left"

# the same key again, with or without --backup: refused by its record
for extra in '' --backup; do
  : > "$S/pamu2fcfg.log"
  cp "$keys" "$HOME/keys.before"
  # shellcheck disable=SC2086 # an empty extra adds no argument
  output="$(sca security_key fido2_login register $extra 2>&1)" \
    && fail "same key $extra: register succeeds"
  [[ "$output" == *"the YubiKey $first is registered for $user already (key handle kh1AbCdEfGhIjKlM...)"* ]] \
    || fail "same key $extra: the message: $output"
  assert_no_pamu2fcfg "same key $extra"
  cmp -s "$keys" "$HOME/keys.before" || fail "same key $extra: the mapping file changed"
done

# another key without --backup: refused
echo $second > "$S/serials"
output="$(sca security_key fido2_login register 2>&1)" && fail "second key without --backup succeeds"
[[ "$output" == *"$user already has 1 key(s) registered in $keys; add another one with --backup"* ]] \
  || fail "second key without --backup: the message: $output"
assert_no_pamu2fcfg "second key without --backup"

# with --backup: on the same line, -n, a second record
register_ok "backup key" --backup
assert_eq "-n" "$(cat "$S/pamu2fcfg.log")" "backup key: pamu2fcfg args"
assert_eq "$user:kh1AbCdEfGhIjKlMnOpQrStUv+/w==,pub1XyZ0123456789+/==,es256,+presence:kh2AbCdEfGhIjKlMnOpQrStUv+/w==,pub2XyZ0123456789+/==,es256,+presence" \
  "$(cat "$keys")" "backup key: the mapping file"
assert_eq 2 "$(wc -l < "$records" | tr -d ' ')" "backup key: two records"
[[ "$output" == *"2 key(s) now."* ]] || fail "backup key: the count: $output"

# status lists both, with their serials
output="$(sca security_key fido2_login status 2>&1)" || fail "status: $output"
[[ "$output" == *"2 key(s) registered for $user:"* ]] || fail "status: the count: $output"
[[ "$output" == *"  kh1AbCdEfGhIjKlM...  +presence  YubiKey $first"* ]] || fail "status: the first key: $output"
[[ "$output" == *"  kh2AbCdEfGhIjKlM...  +presence  YubiKey $second"* ]] || fail "status: the second key: $output"
[[ "$output" == *"sudo: does not use pam_u2f"* ]] || fail "status: sudo: $output"
[[ "$output" == *"pam_u2f.so: $module"* ]] || fail "status: the module: $output"

# a record whose credential was removed by hand is stale: the key registers
# again, and the stale record is dropped
awk -F: -v OFS=: '{ $2 = ""; sub(/::/, ":") } 1' "$keys" > "$HOME/keys.new" && mv "$HOME/keys.new" "$keys"
assert_eq 1 "$(creds)" "stale: the first credential was removed"
echo $first > "$S/serials"
register_ok "stale record" --backup
assert_eq 2 "$(creds)" "stale: registered again"
assert_eq 0 "$(grep -c 'kh1AbCdEfGhIjKlM' "$records")" "stale: the old record is dropped"
assert_eq 1 "$(grep -c "^$first $user kh3AbCdEfGhIjKlM\$" "$records")" "stale: the new record"

# --backup with no line for the user: refused
reset_state
output="$(sca security_key fido2_login register --backup 2>&1)" && fail "--backup without a line succeeds"
[[ "$output" == *"$user has no key registered in $keys yet"* ]] || fail "--backup without a line: $output"
assert_no_pamu2fcfg "--backup without a line"
[ -e "$keys" ] && fail "--backup without a line: a mapping file was written"

# other users' lines are kept byte for byte, a last line without a newline too
reset_state
mkdir -p "${keys%/*}"
printf 'alice:a1,b1,es256,+presence\n\n# a comment\nbob:c1,d1' > "$keys"
chmod 600 "$keys"
register_ok "other users"
assert_eq "$(printf 'alice:a1,b1,es256,+presence\n\n# a comment\nbob:c1,d1\n%s:kh1AbCdEfGhIjKlMnOpQrStUv+/w==,pub1XyZ0123456789+/==,es256,+presence\n' "$user"; echo x)" \
  "$(cat "$keys"; echo x)" "other users: the new line is added"
echo $second > "$S/serials"
printf 'carol:e1,f1' >> "$keys"
register_ok "other users backup" --backup
assert_eq "$(printf 'alice:a1,b1,es256,+presence\n\n# a comment\nbob:c1,d1\n%s:kh1AbCdEfGhIjKlMnOpQrStUv+/w==,pub1XyZ0123456789+/==,es256,+presence:kh2AbCdEfGhIjKlMnOpQrStUv+/w==,pub2XyZ0123456789+/==,es256,+presence\ncarol:e1,f1' "$user")x" \
  "$(cat "$keys"; echo x)" "other users: the backup is added on the user's line"

# pamu2fcfg fails, or prints no credential: nothing changes
for flag in pamu2fcfg_fails pamu2fcfg_garbage; do
  reset_state
  touch "$S/$flag"
  output="$(sca security_key fido2_login register 2>&1)" && fail "$flag: register succeeds"
  [ -e "$keys" ] && fail "$flag: a mapping file was written"
  [ -e "$records" ] && fail "$flag: a record was written"
  [ -n "$(find "${keys%/*}" -mindepth 1 2>/dev/null)" ] && fail "$flag: a temporary file is left"
  [[ "$output" == *"nothing was changed."* ]] || fail "$flag: the message: $output"
done
[[ "$output" == *"pamu2fcfg printed no credential: Something odd."* ]] \
  || fail "garbage: pamu2fcfg's line is shown: $output"

# more than one key attached: refused before pamu2fcfg
reset_state
printf '%s\n' $first $second > "$S/serials"
output="$(sca security_key fido2_login register 2>&1)" && fail "two keys: register succeeds"
[[ "$output" == *"2 YubiKeys are attached, and pamu2fcfg can't choose one"* ]] || fail "two keys: $output"
assert_no_pamu2fcfg "two keys"

# no key attached
: > "$S/serials"
sca security_key fido2_login register >/dev/null 2>&1 && fail "no key: register succeeds"
assert_no_pamu2fcfg "no key"

# a symlinked mapping file, or folder, is refused
reset_state
mkdir -p "${keys%/*}" "$HOME/elsewhere"
: > "$HOME/elsewhere/u2f_keys"
ln -s "$HOME/elsewhere/u2f_keys" "$keys"
output="$(sca security_key fido2_login register 2>&1)" && fail "symlinked file: register succeeds"
[[ "$output" == *"$keys is a symlink"* ]] || fail "symlinked file: $output"
assert_no_pamu2fcfg "symlinked file"
rm -rf "${keys%/*}"
ln -s "$HOME/elsewhere" "${keys%/*}"
output="$(sca security_key fido2_login register 2>&1)" && fail "symlinked folder: register succeeds"
[[ "$output" == *"${keys%/*} is a symlink"* ]] || fail "symlinked folder: $output"
assert_no_pamu2fcfg "symlinked folder"
[ -s "$HOME/elsewhere/u2f_keys" ] && fail "symlinked folder: written through"
output="$(sca security_key fido2_login status 2>&1)" || fail "status, symlinked folder: $output"
[[ "$output" == *"warning: ${keys%/*} is a symlink"* ]] || fail "status warns of the symlink: $output"

# --pin: refused without a terminal, before the key is looked at
reset_state
output="$(sca security_key fido2_login register --pin 2>&1)" && fail "--pin without a terminal succeeds"
[[ "$output" == *"stdin is not a terminal"* ]] || fail "--pin without a terminal: $output"
assert_no_pamu2fcfg "--pin without a terminal"

# a FIDO2 PIN with one try left: pamu2fcfg is not run
reset_state
echo 1 > "$S/retries"
output="$(sca security_key fido2_login register 2>&1)" && fail "one try left: register succeeds"
[[ "$output" == *"1 try left"* ]] || fail "one try left: $output"
assert_no_pamu2fcfg "one try left"

# no FIDO2 PIN: fine without --pin
reset_state
rm "$S/pin"
register_ok "no FIDO2 PIN"
assert_eq 1 "$(creds)" "no FIDO2 PIN: registered"

if command -v script >/dev/null 2>&1; then
  # --pin at a terminal: -N, and +pin in the credential
  reset_state
  script -qec "bash '${SCA}' security_key fido2_login register --pin" /dev/null \
    < /dev/null > "$HOME/tty.out" 2>&1 || fail "--pin at a terminal: $(cat "$HOME/tty.out")"
  assert_eq "-u $user -N" "$(cat "$S/pamu2fcfg.log" 2>/dev/null)" "--pin: pamu2fcfg args"
  grep -q ',es256,+presence+pin$' "$keys" 2>/dev/null || fail "--pin: +pin: $(cat "$keys" 2>/dev/null)"
  # --pin with no FIDO2 PIN set: refused
  reset_state
  rm "$S/pin"
  script -qec "bash '${SCA}' security_key fido2_login register --pin" /dev/null \
    < /dev/null > "$HOME/tty.out" 2>&1 && fail "--pin with no FIDO2 PIN succeeds"
  grep -q "none is set on the YubiKey $first" "$HOME/tty.out" || fail "--pin, no PIN: $(cat "$HOME/tty.out")"
  assert_no_pamu2fcfg "--pin, no PIN"
fi

# XDG_CONFIG_HOME elsewhere: a warning, and ~/.config is still used
reset_state
output="$(XDG_CONFIG_HOME="$HOME/xdg" sca security_key fido2_login register 2>&1)" \
  || fail "XDG_CONFIG_HOME: $output"
[[ "$output" == *"warning: XDG_CONFIG_HOME is $HOME/xdg, but sca uses $keys"* ]] \
  || fail "XDG_CONFIG_HOME: the warning: $output"
assert_eq 1 "$(creds)" "XDG_CONFIG_HOME: written to ~/.config"

# no pamu2fcfg: refused, pointing at sca install
reset_state
no_pamu2fcfg="$(mktemp -d "$(dirname "${SCA}")/test-fido2-login-bin.XXXXXX")" || exit 2
test_cleanup+=("${no_pamu2fcfg}")
cp "${shim_dir}/ykman" "${shim_dir}/sudo" "${no_pamu2fcfg}/"
output="$(PATH="${no_pamu2fcfg}:${PATH#"${shim_dir}:"}"
  command -v pamu2fcfg >/dev/null && echo "pamu2fcfg is installed on this host"
  sca security_key fido2_login register 2>&1)"
if [[ "$output" != "pamu2fcfg is installed on this host"* ]]; then
  [[ "$output" == *"pamu2fcfg not found"*"sca"*"install --fido2"* ]] || fail "no pamu2fcfg: $output"
fi

# --- enable and disable -------------------------------------------------------

# enable_ok WHAT - enable sudo -f succeeds
enable_ok() {
  output="$(sca security_key fido2_login enable -f sudo 2>&1)" || fail "$1: enable: $output"
}
# disable_ok WHAT - disable sudo -f succeeds
disable_ok() {
  output="$(sca security_key fido2_login disable -f sudo 2>&1)" || fail "$1: disable: $output"
}
# backups - the backup files of the sudo file
backups() {
  find "$root/etc/pam.d" -name 'sudo.sca-backup-*' | sort
}

# no key registered: refused
reset_state
output="$(sca security_key fido2_login enable -f sudo 2>&1)" && fail "no key: enable succeeds"
[[ "$output" == *"no key is registered for $user"* ]] || fail "no key: $output"
assert_eq "${debian_sudo}x" "$(cat "$pam"; echo x)" "no key: the file is unchanged"
[ -z "$(backups)" ] || fail "no key: a backup was made"
output="$(SUDO_USER=someone sca security_key fido2_login enable -f sudo 2>&1)"
[[ "$output" == *"run sca as someone, without sudo"* ]] || fail "no key under sudo: the hint: $output"

# Debian: the block goes right before @include common-auth, after a backup
register_ok "enable"
enable_ok "debian"
assert_eq "$(printf '%s' "$debian_sudo" | sed "s/^@include common-auth\$/$marker\n$line\n&/")" \
  "$(cat "$pam")" "debian: the block is before @include common-auth"
assert_eq 1 "$(grep -c pam_u2f "$pam")" "debian: one pam_u2f line"
assert_eq 1 "$(backups | wc -l | tr -d ' ')" "debian: one backup"
backup=$(backups)
assert_eq "${debian_sudo}x" "$(cat "$backup"; echo x)" "debian: the backup is the original"
[[ "$output" == *"+$line"* ]] || fail "debian: the diff is shown: $output"
[[ "$output" == *"the old one is $backup"* ]] || fail "debian: the backup is named: $output"
if [ "$(id -u)" -ne 0 ]; then
  grep -q "^cp -p $pam $backup\$" "$S/sudo.log" 2>/dev/null || fail "debian: backed up with sudo: $(cat "$S/sudo.log" 2>/dev/null)"
  grep -q "^cp .* $pam\$" "$S/sudo.log" 2>/dev/null || fail "debian: written with sudo"
fi
output="$(sca security_key fido2_login status 2>&1)"
[[ "$output" == *"sudo: uses pam_u2f (sca's line in $pam)"* ]] || fail "status after enable: $output"

# enable again: nothing to do, exit 0
enable_ok "again"
[[ "$output" == *"already has sca's pam_u2f line: nothing to do."* ]] || fail "again: $output"
assert_eq 1 "$(grep -c pam_u2f "$pam")" "again: still one pam_u2f line"
assert_eq 1 "$(backups | wc -l | tr -d ' ')" "again: no new backup"

# disable: byte for byte the original, and a second backup
disable_ok "debian"
assert_eq "${debian_sudo}x" "$(cat "$pam"; echo x)" "debian: disable restores the original"
assert_eq 2 "$(backups | wc -l | tr -d ' ')" "debian: disable makes a backup too"
disable_ok "disable again"
[[ "$output" == *"has no pam_u2f line: nothing to do."* ]] || fail "disable again: $output"

# Fedora: the block goes before the first auth line; a file without a final
# newline round-trips byte for byte
for content in "$fedora_sudo" "${fedora_sudo%$'\n'}"; do
  reset_state
  printf '%s' "$content" > "$pam"
  chmod 640 "$pam"
  register_ok "fedora"
  enable_ok "fedora"
  assert_eq "$marker" "$(sed -n 2p "$pam")" "fedora: the marker is line 2"
  assert_eq "$line" "$(sed -n 3p "$pam")" "fedora: the pam line is line 3"
  assert_eq "auth       include      system-auth" "$(sed -n 4p "$pam")" "fedora: then system-auth"
  assert_eq 640 "$(stat -c %a "$pam")" "fedora: the mode is kept"
  disable_ok "fedora"
  assert_eq "${content}x" "$(cat "$pam"; echo x)" "fedora: disable restores the original"
done

# no pam_u2f.so: refused
reset_state
register_ok "no module"
rm "$module"
output="$(sca security_key fido2_login enable -f sudo 2>&1)" && fail "no module: enable succeeds"
[[ "$output" == *"pam_u2f.so is not installed"* ]] || fail "no module: $output"
assert_eq "${debian_sudo}x" "$(cat "$pam"; echo x)" "no module: the file is unchanged"
[ -z "$(backups)" ] || fail "no module: a backup was made"
output="$(sca security_key fido2_login status 2>&1)"
[[ "$output" == *"pam_u2f.so: not installed"* ]] || fail "status, no module: $output"

# pam_u2f.so straight in /lib/security is found too
mkdir -p "$root/lib/security"
: > "$root/lib/security/pam_u2f.so"
enable_ok "lib/security"

# a pam_u2f line sca didn't add: enable refuses, disable refuses and prints it
reset_state
register_ok "foreign"
foreign="$(printf '%s' "$debian_sudo" | sed 's/^@include common-auth$/auth required pam_u2f.so\n&/')"
printf '%s\n' "$foreign" > "$pam"
output="$(sca security_key fido2_login enable -f sudo 2>&1)" && fail "foreign: enable succeeds"
[[ "$output" == *"a pam_u2f line that sca didn't add:"*"  auth required pam_u2f.so"* ]] || fail "foreign: enable: $output"
output="$(sca security_key fido2_login disable -f sudo 2>&1)" && fail "foreign: disable succeeds"
[[ "$output" == *"remove this line by hand"*"  auth required pam_u2f.so"* ]] || fail "foreign: disable: $output"
assert_eq "$foreign" "$(cat "$pam")" "foreign: the file is unchanged"
[ -z "$(backups)" ] || fail "foreign: a backup was made"

# sca's block edited by hand: disable refuses
reset_state
register_ok "edited"
enable_ok "edited"
sed -i 's/pam_u2f.so cue$/pam_u2f.so cue nouserok/' "$pam"
cp "$pam" "$HOME/pam.before"
output="$(sca security_key fido2_login disable -f sudo 2>&1)" && fail "edited: disable succeeds"
[[ "$output" == *"  auth       sufficient   pam_u2f.so cue nouserok"* ]] || fail "edited: the line is printed: $output"
cmp -s "$pam" "$HOME/pam.before" || fail "edited: the file is unchanged"

# no auth rule: refused
reset_state
register_ok "no auth"
printf 'session required pam_limits.so\n# auth required pam_unix.so\n' > "$pam"
output="$(sca security_key fido2_login enable -f sudo 2>&1)" && fail "no auth: enable succeeds"
[[ "$output" == *"has no auth rule sca knows where to put pam_u2f before"* ]] || fail "no auth: $output"
[ -z "$(backups)" ] || fail "no auth: a backup was made"

# only sudo, no terminal without -f, no missing service
reset_state
register_ok "services"
output="$(sca security_key fido2_login enable -f login 2>&1)" && fail "login: enable succeeds"
[[ "$output" == *"'login' is not supported: only 'sudo' is"*"docs/yubikey.md"* ]] || fail "login: $output"
sca security_key fido2_login enable -f >/dev/null 2>&1 && fail "no service: enable succeeds"
for mode in enable disable; do
  output="$(sca security_key fido2_login $mode sudo 2>&1)" && fail "$mode without -f, no terminal succeeds"
  [[ "$output" == *"stdin is not a terminal"*"rerun with -f"* ]] || fail "$mode without -f: $output"
done
assert_eq "${debian_sudo}x" "$(cat "$pam"; echo x)" "services: the file is unchanged"
[ -z "$(backups)" ] || fail "services: a backup was made"

if command -v script >/dev/null 2>&1; then
  # at a terminal: n changes nothing, y applies
  printf '%s\n' n | script -qec "bash '${SCA}' security_key fido2_login enable sudo" /dev/null \
    > "$HOME/tty.out" 2>&1
  grep -q "apply it? \[y/N\]" "$HOME/tty.out" || fail "no question at the terminal: $(cat "$HOME/tty.out")"
  grep -q "not confirmed. nothing was changed." "$HOME/tty.out" || fail "n at the terminal: $(cat "$HOME/tty.out")"
  assert_eq "${debian_sudo}x" "$(cat "$pam"; echo x)" "n at the terminal: the file is unchanged"
  [ -z "$(backups)" ] || fail "n at the terminal: a backup was made"
  printf '%s\n' y | script -qec "bash '${SCA}' security_key fido2_login enable sudo" /dev/null \
    > "$HOME/tty.out" 2>&1
  assert_eq 1 "$(grep -c pam_u2f "$pam")" "y at the terminal: $(cat "$HOME/tty.out")"
fi

# --- the rest -----------------------------------------------------------------

# status needs no key, no root and no sca config
reset_state
rm -rf "$HOME/.sca"
output="$(sca security_key fido2_login status 2>&1)" || fail "status, nothing set up: $output"
[[ "$output" == *"mapping file: $keys"* ]] || fail "status: the mapping file: $output"
[[ "$output" == *"no key registered for $user"* ]] || fail "status: no key: $output"
[ -s "$S/ykman.log" ] && fail "status runs ykman: $(cat "$S/ykman.log")"
[ -e "$HOME/.sca" ] && fail "status creates ~/.sca"

# bad modes and arguments
sca security_key fido2_login >/dev/null 2>&1 && fail "no mode succeeds"
sca security_key fido2_login frobnicate >/dev/null 2>&1 && fail "a bad mode succeeds"
sca security_key fido2_login status extra >/dev/null 2>&1 && fail "status with an argument succeeds"
sca security_key fido2_login register --device 1 >/dev/null 2>&1 && fail "register --device succeeds"
for mode in register status enable disable; do
  output="$(sca security_key fido2_login $mode -h 2>&1)" || fail "$mode -h: $output"
  [[ "$output" == *"fido2_login command help"* ]] || fail "$mode -h prints the help: $output"
done

test_done
