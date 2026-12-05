#!/bin/bash
# security_key piv_ssh: public_key prints the SSH key of the entity's PIV slot
# only, from the card --device or the only one attached picks, and never
# overwrites -o FILE; setup prints the PKCS11Provider line, and with --agent
# loads the card into ssh-agent with the PIN from the PIN file, handed over by
# an askpass helper, so that it is never on a command line or in the log.
# --agent refuses a second attached key even with --device, and never runs
# ssh-add with --dry-run, without an agent, or without a PIN file and a
# terminal.
#
# ykman, ssh-keygen and ssh-add are stubbed as exported shell functions, as in
# test_security_key_openpgp_ssh.sh. each stub appends its argv to $HOME/argv,
# and the PIN ssh-add gets from askpass to $HOME/received. they read the
# attached keys and the slots from files in $HOME/device.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

# list --serials prints $HOME/device/serials. a slot holds a key when
# $HOME/device/key-<slot> exists; its first line is the algorithm. piv info
# lists the slots with a certificate, $HOME/device/crt-<slot>.
# shellcheck disable=SC2317 # the stubs are called by sca
ykman() {
  echo "ykman $*" >> "$HOME/argv"
  [ "$1" = --device ] && shift 2
  case "$*" in
    "list --serials" ) cat "$HOME/device/serials" ;;
    "piv keys export "* )
      [ -f "$HOME/device/key-$4" ] || { echo "ERROR: No key stored in slot $4." >&2; return 1; }
      cp "$HOME/device/key-$4" "$5" ;;
    "piv keys info "* )
      [ -f "$HOME/device/key-$4" ] || return 1
      echo "Algorithm:  $(head -n 1 "$HOME/device/key-$4")" ;;
    "piv info" )
      echo "PIV version:              5.7.4"
      local f
      for f in "$HOME"/device/crt-*; do
        [ -e "$f" ] || continue
        echo "Slot ${f##*crt-} (SLOT):"
        echo "  Subject DN:       CN=test"
      done ;;
    * ) return 1 ;;
  esac
}
# converts a stub key file to a fake SSH key, and refuses an Ed25519 one
# shellcheck disable=SC2317 # the stubs are called by sca
ssh-keygen() {
  echo "ssh-keygen $*" >> "$HOME/argv"
  [ "$1 $2 $3 $4" = "-i -m PKCS8 -f" ] || return 1
  if grep -q ED25519 "$5"; then
    echo "do_convert_from_pkcs8: unsupported pubkey type 1087" >&2
    return 255
  fi
  echo "ecdsa-sha2-nistp256 AAAA$(tail -n 1 "$5")"
}
# -l fails with 2 when $HOME/device/no_agent exists. -s asks askpass for the
# PIN, as ssh-add does with SSH_ASKPASS_REQUIRE=force, and loads the card only
# with the right one.
# shellcheck disable=SC2317 # the stubs are called by sca
ssh-add() {
  echo "ssh-add $*" >> "$HOME/argv"
  case "$1" in
    -l )
      [ -f "$HOME/device/no_agent" ] && return 2
      return 1 ;;
    -s )
      local pin=''
      if [ "${SSH_ASKPASS_REQUIRE:-}" = force ] && [ -n "${SSH_ASKPASS:-}" ]; then
        pin=$("$SSH_ASKPASS" "Enter passphrase for PKCS#11: ")
      else
        read -r pin || return 1
      fi
      echo "ssh-add -s pin $pin" >> "$HOME/received"
      [ "$pin" = "$(cat "$HOME/device/pin")" ] || { echo "Could not add card \"$2\": agent refused operation" >&2; return 1; }
      touch "$HOME/device/loaded" ;;
    * ) return 1 ;;
  esac
}
export -f ykman ssh-keygen ssh-add

# sca writes the askpass helper to TMPDIR, so it is next to the built sca
# rather than in a TMPDIR that may be mounted noexec
export TMPDIR
TMPDIR="$(mktemp -d "$(dirname "${SCA}")/test-piv-ssh.XXXXXX")" || exit 2
test_cleanup+=("${TMPDIR}")

assert_succeeds sca config create all
export ykcs11_module="$HOME/lib/libykcs11.so"
mkdir -p "$HOME/lib"
: > "$ykcs11_module"
pin_file="$HOME/.sca/keys/example/example-subca/users/example-user/private/example-example-subca-example-user-yubikey-pin.txt"
pin=246810

# one key, 1111, with an ECC P-256 key in 9a (user) and 83 (host), and the PIN
# file in place
reset_state() {
  rm -rf "$HOME/device" "$HOME/argv" "$HOME/received" "$HOME/out"
  mkdir -p "$HOME/device" "$HOME/out" "$(dirname "$pin_file")"
  : > "$HOME/argv"
  : > "$HOME/received"
  echo 1111 > "$HOME/device/serials"
  printf 'ECCP256\nkey9a\n' > "$HOME/device/key-9a"
  printf 'ECCP256\nkey83\n' > "$HOME/device/key-83"
  printf '%s' "$pin" > "$HOME/device/pin"
  printf '%s\n' "$pin" > "$pin_file"
  export SSH_AUTH_SOCK="$HOME/agent.sock"
}
ssh_add_s_count() {
  grep -c '^ssh-add -s' "$HOME/argv"
}

# --- -h
reset_state
output="$(sca security_key piv_ssh -h 2>&1)" || fail "piv_ssh -h: $output"
[[ "$output" == *"piv_ssh setup"* ]] || fail "piv_ssh -h prints no syntax: $output"
assert_succeeds sca security_key piv_ssh setup -h
assert_succeeds sca security_key piv_ssh public_key -h
assert_fails sca security_key piv_ssh other

# --- public_key: the user (9a) by default, only that slot, and only the key on stdout
reset_state
stdout="$(sca security_key piv_ssh public_key 2>/dev/null)"
assert_eq 0 "$?" "public_key exit code"
assert_eq "ecdsa-sha2-nistp256 AAAAkey9a piv:1111:9a" "$stdout" "public_key stdout"
grep -q '^ykman --device 1111 piv keys export 9a ' "$HOME/argv" || fail "public_key does not export 9a: $(cat "$HOME/argv")"
grep -q 'piv keys export 83' "$HOME/argv" && fail "public_key reads another slot"
# host: pkcs11 id 06, slot 83
stdout="$(sca security_key piv_ssh public_key host 2>/dev/null)"
assert_eq "ecdsa-sha2-nistp256 AAAAkey83 piv:1111:83" "$stdout" "public_key host"

# --- entity and argument checks
reset_state
output="$(sca security_key piv_ssh public_key nobody 2>&1)" && fail "an invalid entity is accepted"
[[ "$output" == *"invalid value 'nobody'"*"-h"* ]] || fail "invalid entity message: $output"
output="$(sca security_key piv_ssh setup user extra 2>&1)" && fail "an extra argument is accepted"
[[ "$output" == *"unexpected argument 'extra'"* ]] || fail "extra argument message: $output"
assert_eq 0 "$(grep -c '^ykman' "$HOME/argv")" "ykman calls after rejected arguments"

# --- card selection
reset_state
printf '1111\n2222\n' > "$HOME/device/serials"
output="$(sca security_key piv_ssh public_key 2>&1)" && fail "public_key with two keys and no --device"
[[ "$output" == *"more than one"*"1111, 2222"*"--device"* ]] || fail "two keys message: $output"
grep -q 'piv keys export' "$HOME/argv" && fail "public_key reads a card with two attached"
stdout="$(sca security_key piv_ssh public_key --device 2222 2>/dev/null)"
assert_eq "ecdsa-sha2-nistp256 AAAAkey9a piv:2222:9a" "$stdout" "public_key --device 2222"
output="$(sca security_key piv_ssh public_key --device 3333 2>&1)" && fail "an unknown --device is accepted"
[[ "$output" == *"'3333'"*"1111, 2222"* ]] || fail "unknown device message: $output"
output="$(sca security_key piv_ssh setup 2>&1)" && fail "setup with two keys and no --device"
: > "$HOME/device/serials"
output="$(sca security_key piv_ssh public_key 2>&1)" && fail "public_key with no key attached"
[[ "$output" == *"no YubiKey found"* ]] || fail "no key message: $output"

# --- --agent refuses a second key even with --device, before anything else
reset_state
printf '1111\n2222\n' > "$HOME/device/serials"
output="$(sca security_key piv_ssh setup --agent --device 1111 2>&1)" && fail "--agent with two keys"
[[ "$output" == *"exactly one YubiKey"*"unplug all but 1111"* ]] || fail "--agent two keys message: $output"
grep -q '^ssh-add' "$HOME/argv" && fail "ssh-add runs with two keys attached"

# --- empty slot and an unsupported key type
reset_state
rm "$HOME/device/key-9a"
output="$(sca security_key piv_ssh public_key 2>&1)" && fail "public_key with an empty slot"
[[ "$output" == *"slot 9a of the YubiKey 1111"* ]] || fail "empty slot message: $output"
printf 'ED25519\nkeyed\n' > "$HOME/device/key-9a"
output="$(sca security_key piv_ssh public_key 2>&1)" && fail "public_key with an Ed25519 key"
[[ "$output" == *"ED25519 key in slot 9a"*"RSA and ECC P-256/P-384"* ]] || fail "key type message: $output"

# --- -o: a new file gets the key, mode 644; an existing one is never overwritten
reset_state
output="$(sca security_key piv_ssh public_key -o "$HOME/out/id.pub" 2>&1)"
assert_eq 0 "$?" "public_key -o exit code"
assert_eq "ecdsa-sha2-nistp256 AAAAkey9a piv:1111:9a" "$(cat "$HOME/out/id.pub")" "-o file content"
assert_eq 644 "$(stat -c %a "$HOME/out/id.pub")" "-o file mode"
[[ "$output" == *"written to '$HOME/out/id.pub'"* ]] || fail "-o message: $output"
echo keep > "$HOME/out/old.pub"
: > "$HOME/argv"
output="$(sca security_key piv_ssh public_key -o "$HOME/out/old.pub" 2>&1)" && fail "-o overwrites"
[[ "$output" == *"already exists"* ]] || fail "-o existing message: $output"
assert_eq keep "$(cat "$HOME/out/old.pub")" "existing -o file"
grep -q 'piv keys export' "$HOME/argv" && fail "-o with an existing file reads the card"
assert_eq "id.pub old.pub" "$(find "$HOME/out" -mindepth 1 -printf '%f\n' | sort | tr '\n' ' ' | sed 's/ $//')" \
  "files left next to -o"

# --- setup without --agent: the PKCS11Provider line, nothing run
reset_state
output="$(sca security_key piv_ssh setup 2>&1)"
assert_eq 0 "$?" "setup exit code"
[[ "$output" == *"PKCS11Provider $ykcs11_module"* ]] || fail "setup does not print the module: $output"
[[ "$output" == *"slot 9a of the YubiKey 1111"* ]] || fail "setup does not name the slot: $output"
grep -q '^ssh-add' "$HOME/argv" && fail "setup without --agent runs ssh-add"
[ ! -e "$HOME/.ssh/config" ] || fail "setup writes ~/.ssh/config"

# --- setup --agent: the PIN from the file through askpass, never in argv or the log
reset_state
output="$(sca -d security_key piv_ssh setup --agent < /dev/null 2>&1)"
assert_eq 0 "$?" "setup --agent exit code"
[ -f "$HOME/device/loaded" ] || fail "setup --agent does not load the card: $output"
assert_eq "ssh-add -s $ykcs11_module" "$(grep '^ssh-add -s' "$HOME/argv")" "ssh-add command"
assert_eq "ssh-add -s pin $pin" "$(cat "$HOME/received")" "PIN handed over by askpass"
grep -qF -- "$pin" "$HOME/argv" && fail "the PIN is on a command line: $(cat "$HOME/argv")"
log_file="$HOME/.sca/log"
assert_file_exists "$log_file" "the -d log"
grep -qF -- "$pin" "$log_file" && fail "the PIN is in the log"
grep -qF -- "$pin_file" "$log_file" || fail "the log does not name the PIN file"
[[ "$output" == *"$pin"* ]] && fail "the PIN is in the output"
[[ "$output" == *"loaded in ssh-agent"* ]] || fail "setup --agent success message: $output"
assert_eq "" "$(ls -A "$TMPDIR")" "files left in TMPDIR"
# a user PIN policy of never still uses the PIN file: ssh-add always logs in
reset_state
user_yubikey_pin_policy=never sca security_key piv_ssh setup --agent < /dev/null > /dev/null 2>&1 \
  || fail "setup --agent with PIN policy never"
assert_eq "ssh-add -s pin $pin" "$(cat "$HOME/received")" "PIN file with PIN policy never"

# --- the other slots holding keys are named in a warning: a certificate
# piv info lists (9D), and keys in the slots of the other sca entities (host
# 83, subca 9c) without one
reset_state
printf 'RSA2048\nkey9c\n' > "$HOME/device/key-9c"
: > "$HOME/device/crt-9D"
output="$(sca security_key piv_ssh setup --agent < /dev/null 2>&1)"
[[ "$output" == *"warning: ssh-agent loads every key"*"slots 83, 9c, 9d"*"ForwardAgent no"* ]] \
  || fail "no warning about the other slots: $output"
reset_state
rm "$HOME/device/key-83"
output="$(sca security_key piv_ssh setup --agent < /dev/null 2>&1)"
[[ "$output" == *"warning"* ]] && fail "a warning with no other slot in use: $output"

# --- a wrong PIN: one try, never retried, with the causes listed
reset_state
printf '000000\n' > "$pin_file"
output="$(sca security_key piv_ssh setup --agent < /dev/null 2>&1)" && fail "setup --agent with a wrong PIN"
assert_eq 1 "$(ssh_add_s_count)" "ssh-add -s runs after a wrong PIN"
[[ "$output" == *"wrong PIN"*"ssh-add -e $ykcs11_module"*"/usr/lib*/*"* ]] || fail "ssh-add failure message: $output"

# --- no PIN file and no terminal: stop before ssh-add
reset_state
rm "$pin_file"
output="$(sca security_key piv_ssh setup --agent < /dev/null 2>&1)" && fail "setup --agent with no PIN file and no terminal"
[[ "$output" == *"no PIN file"*"no terminal"* ]] || fail "no terminal message: $output"
grep -q '^ssh-add' "$HOME/argv" && fail "ssh-add runs with no PIN file and no terminal"
# an empty PIN file counts as none
: > "$pin_file"
assert_fails sca security_key piv_ssh setup --agent < /dev/null
grep -q '^ssh-add' "$HOME/argv" && fail "ssh-add runs with an empty PIN file and no terminal"

# --- --dry-run never calls ssh-add
reset_state
output="$(sca security_key piv_ssh setup --agent --dry-run < /dev/null 2>&1)"
assert_eq 0 "$?" "--dry-run exit code"
[[ "$output" == *"would run ssh-add -s $ykcs11_module"* ]] || fail "--dry-run message: $output"
grep -q '^ssh-add' "$HOME/argv" && fail "--dry-run runs ssh-add"
[ -s "$HOME/received" ] && fail "--dry-run reads the PIN"

# --- no agent
reset_state
unset SSH_AUTH_SOCK
output="$(sca security_key piv_ssh setup --agent < /dev/null 2>&1)" && fail "setup --agent with SSH_AUTH_SOCK unset"
[[ "$output" == *"no ssh-agent"*"ssh-agent"* ]] || fail "no SSH_AUTH_SOCK message: $output"
grep -q '^ssh-add' "$HOME/argv" && fail "ssh-add runs with SSH_AUTH_SOCK unset"
reset_state
touch "$HOME/device/no_agent"
output="$(sca security_key piv_ssh setup --agent < /dev/null 2>&1)" && fail "setup --agent with no agent"
[[ "$output" == *"could not reach ssh-agent"* ]] || fail "unreachable agent message: $output"
assert_eq 0 "$(ssh_add_s_count)" "ssh-add -s runs with no agent"

test_done
