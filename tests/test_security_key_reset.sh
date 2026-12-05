#!/bin/bash
# security_key reset: the PIV application is reset only on the chosen key and
# only once confirmed, and the entity's pin, puk and management key files are
# moved aside, never deleted, so that init can start over. for a backup key
# (--device naming another key than the configured one) they are kept.
#
# the tools are stubbed as exported shell functions, as in
# tests/test_security_key_init.sh, with the PIV device kept in $HOME/device.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

# one yubikey in reader 0, or two (TWO_KEYS=true) in readers 0 and 1
opensc-tool() {
  [ "$1" = "--list-readers" ] || return 1
  printf 'Nr.  Card  Features  Name\n'
  printf '0    Yes             Yubico YubiKey OTP+FIDO+CCID 00 00\n'
  [ "${TWO_KEYS:-}" = true ] && \
    printf '1    Yes             Yubico YubiKey OTP+FIDO+CCID 01 00\n'
  return 0
}
# info by reader: 5414483 in reader 0, 7777777 in reader 1. every other call is
# logged with its arguments; piv reset restores the factory values on the
# device, and fails when YKMAN_FAIL=reset
ykman() {
  if [ "$1" = --reader ]; then
    case "$2" in
      *" 00 00" ) echo "Serial number: 5414483" ;;
      *" 01 00" ) echo "Serial number: 7777777" ;;
    esac
    return 0
  fi
  echo "$*" >> "$HOME/ykman.log"
  [ "$1" = --device ] || return 1
  case "$3 $4" in
    "piv info" ) echo "PIV version: 5.4.3"; echo "Slot 9C (SIGNATURE):" ;;
    "piv reset" )
      [ "${YKMAN_FAIL:-}" = reset ] && { echo "reset failed" >&2; return 1; }
      printf '%s' 010203040506070801020304050607080102030405060708 > "$HOME/device/key"
      printf '%s' 123456 > "$HOME/device/pin"
      printf '%s' 12345678 > "$HOME/device/puk" ;;
    * ) return 1 ;;
  esac
}
# the PIV device for init: set-mgm-key, change-pin and change-puk check the
# current value read from stdin, as in tests/test_security_key_init.sh
yubico-piv-tool() {
  local action='' value
  while [ $# -gt 0 ]; do
    case "$1" in
      --full-help ) echo '      --stdin-input        Read sensitive values from stdin'; return 0 ;;
      -a ) action=$2; shift ;;
    esac
    shift
  done
  case "$action" in
    set-mgm-key ) name=key ;;
    change-pin ) name=pin ;;
    change-puk ) name=puk ;;
    * ) return 1 ;;
  esac
  read -r value
  [ "$value" = "$(cat "$HOME/device/$name")" ] || return 1
  read -r value
  printf '%s' "$value" > "$HOME/device/$name"
}
export -f opensc-tool ykman yubico-piv-tool
# a wrong key would otherwise be waited for 10 s
export security_key_wait_timeout=1

reset_state() {
  rm -rf "$HOME/.sca" "$HOME/device" "$HOME/ykman.log"
  mkdir -p "$HOME/device"
  printf '%s' 010203040506070801020304050607080102030405060708 > "$HOME/device/key"
  printf '%s' 123456 > "$HOME/device/pin"
  printf '%s' 12345678 > "$HOME/device/puk"
  sca config create all >/dev/null 2>&1 || fail "config create all"
  unset YKMAN_FAIL TWO_KEYS
}

file_of() {
  find "$HOME/.sca" -name "*-subca-yubikey-$1.txt"
}

# a listing of every file under ~/.sca with its mode and content
sca_files() {
  local f
  find "$HOME/.sca" -type f | sort | while read -r f; do
    echo "$f $(stat -c '%a' "$f")"
    cat "$f"
    echo
  done
}

reset_calls() {
  cat "$HOME/ykman.log" 2>/dev/null | grep -c 'piv reset'
}

# --- without a terminal and --yes, nothing is reset or moved
reset_state
assert_succeeds sca security_key init subca
before="$(sca_files)"
stderr="$(sca security_key reset subca 2>&1 >/dev/null </dev/null)"
assert_eq 1 "$?" "no --yes exit code"
[[ "$stderr" == *"nothing was changed; rerun with --yes"* ]] || \
  fail "no --yes: stderr says what to do: '$stderr'"
[[ "$stderr" == *"Slot 9C"* ]] || fail "no --yes: stderr shows the PIV contents: '$stderr'"
[[ "$stderr" == *"OpenPGP, FIDO2 and OTP applications are not touched"* ]] || \
  fail "no --yes: stderr says what is not touched: '$stderr'"
assert_eq 0 "$(reset_calls)" "no --yes: piv reset not called"
assert_eq "$before" "$(sca_files)" "no --yes: ~/.sca unchanged"

# --- with --yes: reset once on the chosen serial, files renamed with content
# and mode 0600, and init then sets new files from the factory defaults
reset_state
assert_succeeds sca security_key init subca
old_files="$(for name in key pin puk; do cat "$(file_of "$name")"; echo; done)"
out="$(sca security_key reset --yes subca 2>/dev/null </dev/null)"
assert_eq 0 "$?" "--yes exit code"
assert_eq 1 "$(reset_calls)" "--yes: piv reset called once"
assert_eq "--device 5414483 piv reset --force" "$(grep 'piv reset' "$HOME/ykman.log")" \
  "--yes: piv reset names the serial"
assert_eq "" "$(file_of key)$(file_of pin)$(file_of puk)" "--yes: no credential files left"
backups=()
for name in key pin puk; do
  backup="$(find "$HOME/.sca" -name "*-subca-yubikey-$name.txt.reset-*.bak")"
  [[ "$backup" =~ \.reset-[0-9]{8}T[0-9]{6}Z\.bak$ ]] || fail "--yes: $name backup name: '$backup'"
  [ -f "$backup" ] && assert_eq 600 "$(stat -c '%a' "$backup")" "--yes: $name backup mode"
  backups+=("$backup")
done
assert_eq "$old_files" "$(for b in "${backups[@]}"; do cat "$b"; echo; done)" \
  "--yes: backups hold the old values"
[[ "$out" == *"sca security_key init subca"* ]] || fail "--yes: names the next step: '$out'"
[[ "$out" == *"sca create key --force subca"* ]] || fail "--yes: no key file: names create key: '$out'"
subca_key_file="$(find "$HOME/.sca" -name '*-subca-yubikey-key.txt.reset-*.bak')"
subca_key_file="${subca_key_file%yubikey-key.txt.reset-*}key.pem"
[[ "$out" == *"restore $subca_key_file from your backup"*"sca security_key upload subca key"*"then delete $subca_key_file again"*"sca create key --force subca"* ]] || \
  fail "--yes: no key file: names the restore and upload before create key: '$out'"
[[ "$out" != *"upload subca crt"* ]] || fail "--yes: no key or crt file: no crt upload: '$out'"
[[ "$out" != *"the old key is gone"* ]] || fail "--yes: no key file: says the key is gone: '$out'"
[[ "$out" == *"sca revoke subca before you approve"* ]] || fail "--yes: subca: names the revoke: '$out'"
assert_succeeds sca security_key init subca
for name in key pin puk; do
  assert_eq "$(cat "$HOME/device/$name")" "$(cat "$(file_of "$name")" 2>/dev/null)" \
    "init after reset: $name file matches the key"
done
assert_eq 3 "$(find "$HOME/.sca" -name '*.reset-*.bak' | wc -l)" "init after reset: backups kept"

# --- the entity's key file is still there: the next steps put the same key
# and certificate back, with no new csr
reset_state
assert_succeeds sca security_key init subca
key_file="$(find "$HOME/.sca" -name '*-subca-yubikey-key.txt')"
key_file="${key_file%yubikey-key.txt}key.pem"
crt_file="$(dirname "$(dirname "$key_file")")/$(basename "${key_file%key.pem}")crt.pem"
echo key > "$key_file"
echo crt > "$crt_file"
out="$(sca security_key reset --yes subca 2>/dev/null </dev/null)"
assert_eq 0 "$?" "key file kept exit code"
[[ "$out" == *"sca security_key upload subca key"*"sca security_key upload subca crt"* ]] || \
  fail "key file kept: names upload key and crt: '$out'"
[[ "$out" == *"no new csr or revoke is needed"* ]] || fail "key file kept: no new csr: '$out'"
[[ "$out" != *"  sca create key"* ]] || fail "key file kept: no create key step: '$out'"
assert_eq "key" "$(cat "$key_file")" "key file kept: left in place"

# --- a second reset in the same second does not overwrite the first backups
reset_state
assert_succeeds sca security_key init subca
date() { echo 20261204T120000Z; }
export -f date
sca security_key reset --yes subca >/dev/null 2>&1 </dev/null
assert_succeeds sca security_key init subca
assert_succeeds sca security_key reset --yes subca </dev/null
unset -f date
assert_eq 6 "$(find "$HOME/.sca" -name '*.reset-*.bak' | wc -l)" "same second: six backups"

# --- two keys attached and none configured or chosen: refused before a reset
reset_state
export TWO_KEYS=true
sca config set subca security_key_id '' >/dev/null 2>&1
stderr="$(sca security_key reset --yes subca 2>&1 >/dev/null </dev/null)"
assert_eq 1 "$?" "two keys exit code"
[[ "$stderr" == *"more than one security key is attached"* ]] || \
  fail "two keys: stderr says why: '$stderr'"
assert_eq 0 "$(reset_calls)" "two keys: piv reset not called"

# --- two keys attached and --device: the named one is reset
assert_succeeds sca security_key reset --yes --device 7777777 subca </dev/null
assert_eq "--device 7777777 piv reset --force" "$(grep 'piv reset' "$HOME/ykman.log")" \
  "--device: piv reset names that serial"

# --- --device names a backup key (not the configured one): only that key is
# reset, and the entity's files, which the configured key still matches, are
# kept as they are
for key_file_there in false true; do
  reset_state
  assert_succeeds sca security_key init subca
  export TWO_KEYS=true
  sca config set subca security_key_id 5414483 >/dev/null 2>&1 || fail "set id"
  if [ $key_file_there = true ]; then
    key_file="$(file_of key)"
    key_file="${key_file%yubikey-key.txt}key.pem"
    echo key > "$key_file"
  fi
  before="$(sca_files)"
  out="$(sca security_key reset --yes --device 7777777 subca 2>"$HOME/stderr" </dev/null)"
  assert_eq 0 "$?" "backup ($key_file_there): exit code"
  stderr="$(cat "$HOME/stderr")"
  assert_eq "--device 7777777 piv reset --force" "$(grep 'piv reset' "$HOME/ykman.log")" \
    "backup ($key_file_there): piv reset names the backup serial only"
  assert_eq "$before" "$(sca_files)" "backup ($key_file_there): ~/.sca unchanged"
  assert_eq "" "$(find "$HOME/.sca" -name '*.reset-*.bak')" "backup ($key_file_there): no .bak files"
  [[ "$stderr" == *"7777777 is a backup key of 'subca' (its configured key is"*"5414483): the pin, puk and management key files of 'subca' are"*"kept"* ]] || \
    fail "backup ($key_file_there): stderr says the files are kept: '$stderr'"
  [[ "$out" == *"files of 'subca' were kept: they still hold the values of 5414483"* ]] || \
    fail "backup ($key_file_there): stdout says the files were kept: '$out'"
  [[ "$out" == *"sca security_key init --backup --device 7777777 subca"*"sca security_key upload --device 7777777 subca key"*"sca security_key verify --device 7777777 subca"* ]] || \
    fail "backup ($key_file_there): names init --backup, upload and verify: '$out'"
  [[ "$out" == *"restore "* ]] && [ $key_file_there = true ] && \
    fail "backup ($key_file_there): no restore with the key file there: '$out'"
  [[ "$out" == *"restore "*"from your offline backup"*"then delete "* ]] || [ $key_file_there = true ] || \
    fail "backup ($key_file_there): names the restore: '$out'"
  [[ "$out" == *"create key"* || "$out" == *"revoke"* || "$out" == *"  sca security_key init subca"* ]] && \
    fail "backup ($key_file_there): no new key, revoke or plain init step: '$out'"
done

# --- --device names a key that is not attached: refused before a reset
reset_state
assert_fails sca security_key reset --yes --device 1234567 subca </dev/null
assert_eq 0 "$(reset_calls)" "unknown --device: piv reset not called"

# --- other entities on the same key are listed, and their files left alone
reset_state
sca config set ca use_security_key true >/dev/null 2>&1
sca config set ca security_key_type yubikey >/dev/null 2>&1
sca config set ca security_key_id 5414483 >/dev/null 2>&1
assert_succeeds sca security_key init subca
stderr="$(sca security_key reset --yes subca 2>&1 >/dev/null </dev/null)"
[[ "$stderr" == *"configured for ca as well"* ]] || \
  fail "other entities: ca is listed: '$stderr'"

# --- ykman piv reset fails: the files are unchanged
reset_state
assert_succeeds sca security_key init subca
before="$(sca_files)"
export YKMAN_FAIL=reset
stderr="$(sca security_key reset --yes subca 2>&1 >/dev/null </dev/null)"
assert_eq 1 "$?" "failed reset exit code"
[[ "$stderr" == *"reset failed"* ]] || fail "failed reset: stderr has ykman's message: '$stderr'"
assert_eq "$before" "$(sca_files)" "failed reset: ~/.sca unchanged"

# --- refused with nothing changed: another type, an invalid entity, no ykman
reset_state
assert_succeeds sca security_key init subca
before="$(sca_files)"
sca config set subca security_key_type pkcs11 >/dev/null 2>&1 || fail "set type pkcs11"
stderr="$(sca security_key reset --yes subca 2>&1 >/dev/null </dev/null)"
assert_eq 1 "$?" "pkcs11 exit code"
[[ "$stderr" == *"'yubikey' only"*"nothing was changed"* ]] || fail "pkcs11: stderr: '$stderr'"
assert_file_exists "$(file_of pin)" "pkcs11: pin file left in place"
sca config set subca security_key_type yubikey >/dev/null 2>&1
before="$(sca_files)"
for entity in '' bogus; do
  stderr="$(sca security_key reset --yes $entity 2>&1 >/dev/null </dev/null)"
  assert_eq 1 "$?" "entity '$entity' exit code"
  [[ "$stderr" == *"security_key reset"*"nothing was changed"* ]] || \
    fail "entity '$entity': stderr: '$stderr'"
done
# skipped where a real ykman is installed
if ! (unset -f ykman; command -v ykman >/dev/null); then
  stderr="$(unset -f ykman; sca security_key reset --yes subca 2>&1 >/dev/null </dev/null)"
  assert_eq 1 "$?" "no ykman exit code"
  [[ "$stderr" == *"ykman not found"*"nothing was changed"* ]] || \
    fail "no ykman: stderr: '$stderr'"
fi
assert_eq 0 "$(reset_calls)" "refused: piv reset not called"
assert_eq "$before" "$(sca_files)" "refused: ~/.sca unchanged"

test_done
