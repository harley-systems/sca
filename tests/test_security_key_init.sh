#!/bin/bash
# security_key init: the pin, puk and management key files must always match
# what is on the key, and must be readable by their owner only.
#
# the tools init calls are stubbed as exported shell functions rather than
# scripts on PATH: they reach the sca child process just the same, and work
# where the temporary folder is mounted noexec.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

# one yubikey in reader 0, serial 12345678
opensc-tool() {
  echo opensc-tool >> "$HOME/calls"
  [ "$1" = "--list-readers" ] || return 1
  printf 'Nr.  Card  Features  Name\n'
  printf '0    Yes             Yubico YubiKey OTP+FIDO+CCID 00 00\n'
}
ykman() {
  echo ykman >> "$HOME/calls"
  echo "Serial number: ${STUB_SERIAL-12345678}"
}
# a minimal PIV device kept in $HOME/device. an action fails if it is named in
# PIV_FAIL, or if the management key, pin or puk given does not match. like
# the real tool, it reads a value that is not on the command line from stdin
# when given --stdin-input, in the order the action asks for it, and a bare -k
# means "read the management key".
yubico-piv-tool() {
  echo yubico-piv-tool >> "$HOME/calls"
  local key='' action='' old='' new='' slot='' input='' stdin_input=false
  while [ $# -gt 0 ]; do
    case "$1" in
      --full-help ) echo '      --stdin-input        Read sensitive values from stdin'; return 0 ;;
      --stdin-input ) stdin_input=true ;;
      -k ) key='-' ;;
      --key=* ) key=${1#--key=} ;;
      -a ) action=$2; shift ;;
      -s ) slot=$2; shift ;;
      -i ) input=$2; shift ;;
      -P ) old=$2; shift ;;
      -n | -N ) new=$2; shift ;;
      --reader ) shift ;;
      --pin-policy=* | --touch-policy=* ) ;;
    esac
    shift
  done
  # read_value VAR: the value of VAR from stdin, if it was not given
  read_value() {
    [ -n "${!1}" ] && [ "${!1}" != - ] && return 0
    [ $stdin_input = true ] || return 1
    read -r "$1"
  }
  [ "$action" = "${PIV_FAIL:-}" ] && return 1
  case "$action" in
    set-mgm-key | import-key )
      # with no -k, the real tool uses the default management key
      [ -z "$key" ] && key=010203040506070801020304050607080102030405060708
      read_value key || return 1
      [ "$key" = "$(cat "$HOME/device/key")" ] || return 1 ;;
  esac
  case "$action" in
    set-mgm-key )
      read_value new || return 1
      printf '%s' "$new" > "$HOME/device/key" ;;
    change-pin )
      read_value old && read_value new || return 1
      [ "$old" = "$(cat "$HOME/device/pin")" ] || return 1
      printf '%s' "$new" > "$HOME/device/pin" ;;
    change-puk )
      read_value old && read_value new || return 1
      [ "$old" = "$(cat "$HOME/device/puk")" ] || return 1
      printf '%s' "$new" > "$HOME/device/puk" ;;
    import-key ) cat "${input:--}" > "$HOME/device/imported-$slot" ;;
    * ) return 1 ;;
  esac
}
export -f opensc-tool ykman yubico-piv-tool
# init generates its values with od from /dev/urandom, not hexdump, which
# minimal systems may lack. this hexdump shadows any real one and leaves a mark
# if it is ever called.
hexdump() {
  touch "$HOME/hexdump-called"
  return 1
}
export -f hexdump

# reset to a factory-fresh key and an empty ~/.sca with the default config
reset_state() {
  rm -rf "$HOME/.sca" "$HOME/device" "$HOME/calls"
  mkdir -p "$HOME/device"
  printf '%s' 010203040506070801020304050607080102030405060708 > "$HOME/device/key"
  printf '%s' 123456 > "$HOME/device/pin"
  printf '%s' 12345678 > "$HOME/device/puk"
  sca config create all >/dev/null 2>&1 || fail "config create all"
  unset PIV_FAIL STUB_SERIAL
}

# the subca security key id saved in sca.config, as the next sca run reads it
saved_subca_id() {
  # shellcheck disable=SC1091,SC2154 # set by the config just written
  (. "$HOME/.sca/config/sca.config" && printf '%s' "$subca_security_key_id_default")
}

credential_files() {
  find "$HOME/.sca" -name '*yubikey-*.txt*' | sort
}

file_of() {
  find "$HOME/.sca" -name "*-subca-yubikey-$1.txt"
}

# assert_files_match_device MESSAGE
assert_files_match_device() {
  local name
  for name in key pin puk; do
    assert_eq "$(cat "$HOME/device/$name")" "$(cat "$(file_of "$name")" 2>/dev/null)" \
      "$1: $name file matches the key"
  done
}

subca_key_files() {
  find "$HOME/.sca" -name '*-subca-key.pem*'
}

perm() {
  stat -c '%a' "$1"
}

# assert_file_format MESSAGE - the pin is 6 digits, the puk 8 digits and the
# management key 48 uppercase hex characters, with no newline
assert_file_format() {
  [[ "$(cat "$(file_of pin)")" =~ ^[0-9]{6}$ ]] || fail "$1: pin is 6 digits"
  [[ "$(cat "$(file_of puk)")" =~ ^[0-9]{8}$ ]] || fail "$1: puk is 8 digits"
  [[ "$(cat "$(file_of key)")" =~ ^[0-9A-F]{48}$ ]] || \
    fail "$1: management key is 48 hex characters"
  assert_eq 6 "$(wc -c < "$(file_of pin)" | tr -d ' ')" "$1: no newline in the pin file"
}

# --- init before create key: folder is created, files are 0600, folder 0700
reset_state
assert_succeeds sca security_key init subca
private_folder="$(dirname "$(file_of pin)")"
assert_eq 700 "$(perm "$private_folder")" "private folder mode"
for name in key pin puk; do
  assert_file_exists "$(file_of "$name")" "$name file after init"
  assert_eq 600 "$(perm "$(file_of "$name")")" "$name file mode"
done
assert_files_match_device "after init"
assert_file_format "after init"
assert_eq 3 "$(credential_files | wc -l)" "no temporary files left after init"

# --- a successful --roll-keys keeps the old files as backups
assert_succeeds sca security_key init --roll-keys subca
assert_files_match_device "after roll"
assert_file_format "after roll"
assert_eq 6 "$(credential_files | wc -l)" "three files and three backups after roll"

# --- the new values can not be generated: nothing is written or set
reset_state
od() { return 1; }
export -f od
stderr="$(sca security_key init subca 2>&1 >/dev/null)"
assert_eq 1 "$?" "init exit code when od fails"
unset -f od
[[ "$stderr" == *"is od installed"* ]] || fail "stderr names od: '$stderr'"
assert_eq "" "$(credential_files)" "no files when the values can not be generated"
assert_eq 123456 "$(cat "$HOME/device/pin")" "pin on the key unchanged when od fails"

# --- files left empty by an older sca (#89): init stops before any tool is
# called, names the files and says they can be deleted
files_state() {
  local f
  for f in $(credential_files); do echo "$f"; cat "$f"; echo; done
}
# the paths init uses, from a run that writes them
reset_state
sca security_key init subca >/dev/null 2>&1
key_file="$(file_of key)"
pin_file="$(file_of pin)"
puk_file="$(file_of puk)"
[ -n "$key_file" ] && [ -n "$pin_file" ] && [ -n "$puk_file" ] || fail "credential paths"
reset_state
mkdir -p "$(dirname "$pin_file")"
touch "$key_file" "$pin_file" "$puk_file"
rm -f "$HOME/calls"
stderr="$(sca security_key init subca 2>&1 >/dev/null)"
assert_eq 1 "$?" "empty files: exit code"
assert_eq "" "$(cat "$HOME/calls" 2>/dev/null)" "empty files: no tool called"
for f in "$key_file" "$pin_file" "$puk_file"; do
  [[ "$stderr" == *"'$f'"* ]] || fail "empty files: stderr names '$f': '$stderr'"
  assert_file_exists "$f" "empty files: $f kept"
  [ -s "$f" ] && fail "empty files: $f still empty"
done
[[ "$stderr" == *"rm '$key_file' '$pin_file' '$puk_file'"* ]] || \
  fail "empty files: stderr gives the rm: '$stderr'"
[[ "$stderr" == *"sca security_key init subca"* ]] || \
  fail "empty files: stderr gives init: '$stderr'"
[[ "$stderr" == *"--roll-keys"* ]] && fail "empty files: suggests --roll-keys: '$stderr'"
[[ "$stderr" == *"security_key reset"* ]] && fail "empty files: suggests reset: '$stderr'"

# --- only an empty pin file: only that file is named
reset_state
mkdir -p "$(dirname "$pin_file")"
touch "$pin_file"
stderr="$(sca security_key init subca 2>&1 >/dev/null)"
assert_eq 1 "$?" "empty pin file: exit code"
assert_eq "" "$(cat "$HOME/calls" 2>/dev/null)" "empty pin file: no tool called"
[[ "$stderr" == *"rm '$pin_file'"$'\n'* ]] || fail "empty pin file: rm of the pin file only: '$stderr'"
[[ "$stderr" == *"$key_file"* || "$stderr" == *"$puk_file"* ]] && \
  fail "empty pin file: names a missing file: '$stderr'"

# --- files holding values: init stops before any tool is called, offers
# --roll-keys, reset and moving them by hand, and never prints a value
reset_state
mkdir -p "$(dirname "$pin_file")"
printf '%s' 987654 > "$pin_file"
printf '%s' 13572468 > "$puk_file"
printf '%s' A1B2C3D4E5F6A1B2C3D4E5F6A1B2C3D4E5F6A1B2C3D4E5F6 > "$key_file"
before="$(files_state)"
stderr="$(sca security_key init subca 2>&1)"
assert_eq 1 "$?" "files with values: exit code"
assert_eq "" "$(cat "$HOME/calls" 2>/dev/null)" "files with values: no tool called"
assert_eq "$before" "$(files_state)" "files with values: unchanged"
for f in "$key_file" "$pin_file" "$puk_file"; do
  [[ "$stderr" == *"'$f'"* ]] || fail "files with values: output names '$f': '$stderr'"
done
for expected in 'sca security_key init --roll-keys subca' 'sca security_key reset subca' \
  'erases every PIV key' 'sca security_key init subca'; do
  [[ "$stderr" == *"$expected"* ]] || fail "files with values: output has '$expected': '$stderr'"
done
for value in 987654 13572468 A1B2C3D4E5F6A1B2C3D4E5F6A1B2C3D4E5F6A1B2C3D4E5F6; do
  [[ "$stderr" == *"$value"* ]] && fail "files with values: output has a secret value"
done

# --- --roll-keys on a backup key (--device naming another key than the
# configured one) is refused before any tool is called: the files are the
# configured key's too
reset_state
sca security_key init subca >/dev/null 2>&1 || fail "init before the backup roll"
sca config set subca security_key_id 87654321 >/dev/null 2>&1 || fail "set id"
before="$(files_state)"
config_before="$(cat "$HOME/.sca/config/sca.config")"
rm -f "$HOME/calls"
stderr="$(sca security_key init --roll-keys --device 12345678 subca 2>&1 >/dev/null)"
assert_eq 1 "$?" "backup roll: exit code"
assert_eq "" "$(cat "$HOME/calls" 2>/dev/null)" "backup roll: no tool called"
assert_eq "$before" "$(files_state)" "backup roll: files unchanged"
assert_eq "$config_before" "$(cat "$HOME/.sca/config/sca.config")" "backup roll: config unchanged"
for expected in 'configured key 87654321' 'sca security_key init --roll-keys subca' \
  'sca security_key init --backup --device 12345678 subca' 'nothing was changed'; do
  [[ "$stderr" == *"$expected"* ]] || fail "backup roll: stderr has '$expected': '$stderr'"
done
[[ "$stderr" == *wait_for* ]] && fail "backup roll: error names wait_for: '$stderr'"
# --device naming the configured key rolls as before
export STUB_SERIAL=87654321
assert_succeeds sca security_key init --roll-keys --device 87654321 subca
assert_eq 6 "$(credential_files | wc -l)" "roll on the configured key with --device"

# --- --roll-keys with a file that can not hold the value on the key stops
# before any tool is called, names every such file and prints no value
for bad in empty-pin empty-puk-short-key nonhex-key; do
  reset_state
  sca security_key init subca >/dev/null 2>&1 || fail "$bad: init"
  case $bad in
    empty-pin ) : > "$pin_file"; named=("$pin_file") ;;
    empty-puk-short-key )
      : > "$puk_file"
      printf '%s' 0102030405 > "$key_file"
      named=("$puk_file" "$key_file") ;;
    nonhex-key )
      printf '%s' ZZ0203040506070801020304050607080102030405060708 > "$key_file"
      named=("$key_file") ;;
  esac
  before="$(files_state)"
  rm -f "$HOME/calls"
  stderr="$(sca security_key init --roll-keys subca 2>&1)"
  assert_eq 1 "$?" "$bad: exit code"
  assert_eq "" "$(cat "$HOME/calls" 2>/dev/null)" "$bad: no tool called"
  assert_eq "$before" "$(files_state)" "$bad: files unchanged"
  for f in "${named[@]}"; do
    [[ "$stderr" == *"'$f'"* ]] || fail "$bad: stderr names '$f': '$stderr'"
  done
  for f in "$key_file" "$pin_file" "$puk_file"; do
    [[ " ${named[*]} " == *" $f "* ]] && continue
    [[ "$stderr" == *"'$f'"* ]] && fail "$bad: stderr names the good file '$f': '$stderr'"
  done
  for f in "$key_file" "$pin_file" "$puk_file"; do
    [ -s "$f" ] && [[ "$stderr" == *"$(cat "$f")"* ]] && fail "$bad: a value in the output"
  done
done
[[ "$stderr" == *"not 48 hex characters"* ]] || fail "nonhex-key: says why: '$stderr'"

# --- only a pin file with a value: --roll-keys would fail, so only reset and
# moving it aside are offered
reset_state
mkdir -p "$(dirname "$pin_file")"
printf '%s' 987654 > "$pin_file"
stderr="$(sca security_key init subca 2>&1)"
assert_eq 1 "$?" "pin file with a value: exit code"
assert_eq "" "$(cat "$HOME/calls" 2>/dev/null)" "pin file with a value: no tool called"
[[ "$stderr" == *"'$pin_file'"* ]] || fail "pin file with a value: names it: '$stderr'"
[[ "$stderr" == *"--roll-keys"* ]] && fail "pin file with a value: suggests --roll-keys: '$stderr'"
[[ "$stderr" == *"sca security_key reset subca"* ]] || \
  fail "pin file with a value: suggests reset: '$stderr'"
[[ "$stderr" == *"987654"* ]] && fail "pin file with a value: output has the pin"
assert_eq 987654 "$(cat "$pin_file")" "pin file with a value: unchanged"

# --- the first step fails on a fresh key: no files are left behind
reset_state
export PIV_FAIL=set-mgm-key
assert_fails sca security_key init subca
assert_eq "" "$(credential_files)" "no files after a failed init"

# --- the first step fails on --roll-keys: the files are unchanged
reset_state
sca security_key init subca >/dev/null 2>&1
before="$(for f in $(credential_files); do echo "$f"; cat "$f"; echo; done)"
export PIV_FAIL=set-mgm-key
assert_fails sca security_key init --roll-keys subca
after="$(for f in $(credential_files); do echo "$f"; cat "$f"; echo; done)"
assert_eq "$before" "$after" "files unchanged after a failed roll"
assert_files_match_device "after a failed roll"

# --- a later step fails: the files record what is on the key, stderr says so
for step in change-pin change-puk; do
  reset_state
  export PIV_FAIL=$step
  stderr="$(sca security_key init subca 2>&1 >/dev/null)"
  assert_eq 1 "$?" "$step failure exit code"
  assert_files_match_device "after $step failed"
  assert_eq 3 "$(credential_files | wc -l)" "no temporary files left after $step failed"
  case "$step" in
    change-pin ) expected='Changed on the key: management key.' ;;
    change-puk ) expected='Changed on the key: management key, pin.' ;;
  esac
  [[ "$stderr" == *"$expected"* ]] || fail "$step: stderr names what changed: '$stderr'"
done

# --- a later step fails on --roll-keys: same, and the old files are backed up
reset_state
sca security_key init subca >/dev/null 2>&1
export PIV_FAIL=change-pin
assert_fails sca security_key init --roll-keys subca
assert_files_match_device "after change-pin failed on roll"
assert_eq 6 "$(credential_files | wc -l)" "three files and three backups after partial roll"

# --- create key before init: it stops without touching anything, then works
# once init has run
reset_state
stderr="$(sca create key subca 2>&1 >/dev/null)"
assert_eq 1 "$?" "create key before init exit code"
[[ "$stderr" == *"run 'sca security_key init subca' first"* ]] || \
  fail "create key before init: stderr points to init: '$stderr'"
assert_eq "" "$(credential_files)" "no credential files after create key before init"
assert_eq "" "$(subca_key_files)" "no subca key after create key before init"
assert_succeeds sca security_key init subca
assert_succeeds sca create key subca
assert_file_exists "$HOME/device/imported-9c" "subca key imported to slot 9c"
assert_files_match_device "after init then create key"

# --- init before create key: the credential files are left as they are
reset_state
sca security_key init subca >/dev/null 2>&1
before="$(for f in $(credential_files); do echo "$f"; cat "$f"; echo; done)"
assert_succeeds sca create key subca
after="$(for f in $(credential_files); do echo "$f"; cat "$f"; echo; done)"
assert_eq "$before" "$after" "credential files unchanged by create key"
assert_eq 700 "$(perm "$(dirname "$(file_of key)")")" "private folder mode after create key"

# --- create key --force without credentials keeps the existing key
reset_state
sca security_key init subca >/dev/null 2>&1
sca create key subca >/dev/null 2>&1
assert_file_exists "$(subca_key_files)" "subca key file"
key_before="$(cat "$(subca_key_files)")"
find "$HOME/.sca" -name '*yubikey-*.txt*' -delete
assert_fails sca create key --force subca
assert_eq "$key_before" "$(cat "$(subca_key_files)")" "subca key kept after create key --force before init"
assert_eq "" "$(find "$HOME/.sca" -name '*.bak')" "no key backup after create key --force before init"

# --- an entity without a security key needs no init, and its folder is 0700
reset_state
assert_succeeds sca create key service
service_key_file="$(find "$HOME/.sca/keys" -name '*-key.pem')"
assert_file_exists "$service_key_file" "service key file"
assert_eq 700 "$(perm "$(dirname "$service_key_file")")" "service private folder mode"
assert_eq "" "$(credential_files)" "no credential files for a service key"

# --- a missing or invalid entity names the right command
reset_state
for entity in '' bogus; do
  stderr="$(sca security_key init $entity 2>&1 >/dev/null)"
  [[ "$stderr" == *"security_key init"* ]] || \
    fail "entity '$entity': error names security_key init: '$stderr'"
  [[ "$stderr" == *"wait_for"* ]] && fail "entity '$entity': error names wait_for: '$stderr'"
done

# --- pkcs11 is refused before the key is waited for, and nothing is written
reset_state
sca config set subca security_key_type pkcs11 >/dev/null 2>&1 || fail "set type pkcs11"
for roll in '' --roll-keys; do
  stderr="$(sca security_key init $roll subca 2>&1 >/dev/null)"
  assert_eq 1 "$?" "pkcs11 init $roll exit code"
  [[ "$stderr" == *"security_key_type 'pkcs11'"* ]] || \
    fail "pkcs11 init $roll: stderr names the type: '$stderr'"
  [[ "$stderr" == *"wait_for"* ]] && fail "pkcs11 init $roll: error names wait_for: '$stderr'"
  assert_eq "" "$(credential_files)" "no files after pkcs11 init $roll"
done

# --- pkcs11 --roll-keys leaves the existing files and the key as they were
reset_state
sca security_key init subca >/dev/null 2>&1
before="$(for f in $(credential_files); do echo "$f"; cat "$f"; echo; done)"
sca config set subca security_key_type pkcs11 >/dev/null 2>&1 || fail "set type pkcs11"
assert_fails sca security_key init --roll-keys subca
after="$(for f in $(credential_files); do echo "$f"; cat "$f"; echo; done)"
assert_eq "$before" "$after" "files unchanged after a pkcs11 roll"
assert_files_match_device "after a pkcs11 roll"

# --- an empty or unknown type is refused before anything is written
for type in '' bogus; do
  reset_state
  sca config set subca security_key_type "$type" >/dev/null 2>&1
  stderr="$(sca security_key init subca 2>&1 >/dev/null)"
  assert_eq 1 "$?" "type '$type' init exit code"
  [[ "$stderr" == *"unsupported security_key_type '$type' for 'subca'"* ]] || \
    fail "type '$type': stderr names the type and entity: '$stderr'"
  assert_eq "" "$(credential_files)" "no files after init with type '$type'"
done

# --- the default config names no key, and init records the one it initialised
reset_state
assert_eq "" "$(saved_subca_id)" "fresh config: no subca security_key_id"
grep -q '^export [a-z]*_security_key_id_default=""$' "$HOME/.sca/config/sca.config" || \
  fail "fresh config: security_key_id defaults are empty"
grep '^export [a-z]*_security_key_id_default=' "$HOME/.sca/config/sca.config" | \
  grep -v '=""$' && fail "fresh config: a security_key_id default is not empty"
stderr="$(sca security_key init subca 2>&1 >/dev/null)"
assert_eq 0 "$?" "init on a fresh config: exit code"
assert_eq 12345678 "$(saved_subca_id)" "init records the key's serial"
[[ "$stderr" == *"subca_security_key_id=12345678"* ]] || \
  fail "init says it recorded the serial: '$stderr'"
assert_eq 12345678 "$(sca config set subca algo ec-p256 >/dev/null 2>&1; saved_subca_id)" \
  "the recorded serial survives the next config set"

# --- a configured id is never changed, by init or by --roll-keys
reset_state
sca config set subca security_key_id 12345678 >/dev/null 2>&1 || fail "set id"
stderr="$(sca security_key init subca 2>&1 >/dev/null)"
assert_eq 0 "$?" "init with an id set: exit code"
assert_eq 12345678 "$(saved_subca_id)" "init with an id set: unchanged"
[[ "$stderr" == *"recorded"* ]] && fail "init with an id set: says it recorded: '$stderr'"
assert_succeeds sca security_key init --roll-keys subca
assert_eq 12345678 "$(saved_subca_id)" "roll with an id set: unchanged"

# --- --device does not replace a configured id
reset_state
sca config set subca security_key_id 87654321 >/dev/null 2>&1 || fail "set id"
assert_succeeds sca security_key init --device 12345678 subca
assert_eq 87654321 "$(saved_subca_id)" "--device with an id set: unchanged"

# --- with no id configured, --device names the serial that is recorded
reset_state
assert_succeeds sca security_key init --device 12345678 subca
assert_eq 12345678 "$(saved_subca_id)" "--device: its serial is recorded"

# --- a failed init records nothing
for step in set-mgm-key change-pin change-puk; do
  reset_state
  export PIV_FAIL=$step
  assert_fails sca security_key init subca
  assert_eq "" "$(saved_subca_id)" "no id recorded after $step failed"
done
reset_state
sca config set subca security_key_type pkcs11 >/dev/null 2>&1 || fail "set type pkcs11"
assert_fails sca security_key init subca
assert_eq "" "$(saved_subca_id)" "no id recorded after pkcs11 was refused"

# --- a serial that is not a yubikey serial (without ykman, security_key_id
# gives opensc's hex serial instead) is not recorded, and init says how to set
# one
reset_state
export STUB_SERIAL=4C-35-1D-D2-5B-DE
stderr="$(sca security_key init subca 2>&1 >/dev/null)"
status=$?
assert_eq 0 "$status" "init without ykman: exit code"
assert_eq "" "$(saved_subca_id)" "init without ykman: nothing recorded"
[[ "$stderr" == *"sca config set subca security_key_id SERIAL"* ]] || \
  fail "init without ykman: says how to set the id: '$stderr'"

[ -f "$HOME/hexdump-called" ] && fail "init called hexdump"

test_done
