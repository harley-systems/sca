#!/bin/bash
# security_key init --backup --device SERIAL: sets the pin, puk and management
# key that the entity's files hold on a second key that still has its factory
# defaults. it never changes a file or the config, puts no secret on a command
# line, in the output or in the log, and refuses before any value is set when
# anything is wrong.
#
# the tools are stubbed as exported shell functions, as in
# test_security_key_init.sh and test_security_key_secrets_argv.sh.
# shellcheck disable=SC2317 # the stubs are called by sca
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

default_key=010203040506070801020304050607080102030405060708
default_pin=123456
default_puk=12345678

# one yubikey in reader 0, serial 23456789: the backup key
opensc-tool() {
  echo "opensc-tool $*" >> "$HOME/argv"
  [ "$1" = "--list-readers" ] || return 1
  printf 'Nr.  Card  Features  Name\n'
  printf '0    Yes             Yubico YubiKey OTP+FIDO+CCID 00 00\n'
}
# piv info warns for each value still at its factory default, as ykman 5 does
# on firmware 5.3 and later (the wording was read from the test key, firmware
# 5.7.4). NO_METADATA is an older key that can't tell, PIV_INFO_FAIL a failed
# read.
ykman() {
  echo "ykman $*" >> "$HOME/argv"
  if [ "$1 $3 $4" = "--device piv info" ]; then
    [ -n "${PIV_INFO_FAIL:-}" ] && { echo "ERROR: Failed to connect to YubiKey." >&2; return 1; }
    echo "PIV version:              5.7.4"
    echo "PIN tries remaining:      3/3"
    echo "PUK tries remaining:      3/3"
    echo "Management key algorithm: AES192"
    if [ -z "${NO_METADATA:-}" ]; then
      [ "$(cat "$HOME/device/pin")" = 123456 ] && echo "WARNING: Using default PIN!"
      [ "$(cat "$HOME/device/puk")" = 12345678 ] && echo "WARNING: Using default PUK!"
      [ "$(cat "$HOME/device/key")" = 010203040506070801020304050607080102030405060708 ] && \
        echo "WARNING: Using default Management key!"
    fi
    echo "CHUID: No data available"
    return 0
  fi
  echo "Serial number: 23456789"
}
# a minimal PIV device kept in $HOME/device, reading what is not on the
# command line from stdin as the real tool does with --stdin-input. each
# action is appended to $HOME/actions, and each value it reads to
# $HOME/received as "<action> <what> <value>". an action named in PIV_FAIL
# fails.
yubico-piv-tool() {
  echo "yubico-piv-tool $*" >> "$HOME/argv"
  local key='' action='' old='' new='' stdin_input=false
  while [ $# -gt 0 ]; do
    case "$1" in
      --full-help )
        [ -n "${NO_STDIN_INPUT:-}" ] || echo '      --stdin-input        Read sensitive values from stdin'
        return 0 ;;
      --stdin-input ) stdin_input=true ;;
      -k ) key='-' ;;
      -a ) action=$2; shift ;;
      --reader ) shift ;;
    esac
    shift
  done
  echo "$action" >> "$HOME/actions"
  take() {
    if [ -z "${!1}" ] || [ "${!1}" = - ]; then
      [ "$stdin_input" = true ] || return 1
      read -r "$1" || return 1
      echo "$action $1 ${!1}" >> "$HOME/received"
    fi
  }
  [ "$action" = "${PIV_FAIL:-}" ] && return 1
  case "$action" in
    set-mgm-key )
      [ -z "$key" ] && key=$default_key
      take key && take new || return 1
      [ "$key" = "$(cat "$HOME/device/key")" ] || return 1
      printf '%s' "$new" > "$HOME/device/key" ;;
    change-pin | change-puk )
      local what=${action#change-}
      take old && take new || return 1
      [ "$old" = "$(cat "$HOME/device/$what")" ] || return 1
      printf '%s' "$new" > "$HOME/device/$what" ;;
    * ) return 1 ;;
  esac
}
export default_key
export -f opensc-tool ykman yubico-piv-tool

# factory_device - the backup key with its factory defaults
factory_device() {
  rm -rf "$HOME/device"
  mkdir -p "$HOME/device"
  printf '%s' "$default_key" > "$HOME/device/key"
  printf '%s' "$default_pin" > "$HOME/device/pin"
  printf '%s' "$default_puk" > "$HOME/device/puk"
}

# reset_state - a sub-CA whose own key (87654321) was initialised, and a
# factory-fresh backup key 23456789 attached
reset_state() {
  rm -rf "$HOME/.sca" "$HOME/argv" "$HOME/actions" "$HOME/received" "$HOME/output"
  unset PIV_FAIL NO_METADATA PIV_INFO_FAIL NO_STDIN_INPUT
  factory_device
  sca config create all >/dev/null 2>&1 || fail "config create all"
  sca config set subca security_key_id 87654321 >/dev/null 2>&1 || fail "set id"
  # the files, as init on the sub-CA's own key wrote them
  sca security_key init --device 23456789 subca >/dev/null 2>&1 || fail "init"
  [ "$(cat "$HOME/device/pin")" != "$default_pin" ] || fail "init set no pin"
  factory_device
  : > "$HOME/argv"
  : > "$HOME/actions"
  : > "$HOME/received"
}

file_of() {
  find "$HOME/.sca" -name "*-subca-yubikey-$1.txt"
}

# every file under ~/.sca but the log, with its mode and content
files_state() {
  find "$HOME/.sca" -path "$HOME/.sca/log*" -prune -o -type f -print | sort | \
    while read -r f; do echo "$f $(stat -c '%a' "$f") $(sha256sum < "$f")"; done
}

device_state() {
  local name
  for name in key pin puk; do cat "$HOME/device/$name"; echo; done
}

# run_backup ARGS... - sca -d security_key init ARGS, its output in
# $HOME/output (appended) and in $out, its exit code in $status
run_backup() {
  out="$(sca -d security_key init "$@" 2>&1)"
  status=$?
  printf '%s\n' "$out" >> "$HOME/output"
}

# assert_refused MESSAGE EXPECTED - the last run failed with EXPECTED in its
# output, set nothing on the key, and changed no file
assert_refused() {
  assert_eq 1 "$status" "$1: exit code"
  [[ "$out" == *"$2"* ]] || fail "$1: output has '$2': '$out'"
  [[ "$out" == *"nothing was changed"* ]] || fail "$1: says nothing was changed: '$out'"
  grep -E '^(set-mgm-key|change-pin|change-puk)$' "$HOME/actions" && \
    fail "$1: a value was set on the key"
  assert_eq "$default_key
$default_pin
$default_puk" "$(device_state)" "$1: the key still has its factory defaults"
  assert_eq "$before" "$(files_state)" "$1: files unchanged"
}

# assert_no_secrets_leaked MESSAGE - no value from the files, nor a default, on
# a command line, in the output or in the log
assert_no_secrets_leaked() {
  local secret
  [ -s "$HOME/argv" ] || fail "$1: no tool was run"
  while read -r secret; do
    [ -n "$secret" ] || continue
    grep -qF -- "$secret" "$HOME/argv" && fail "$1: '$secret' on a command line"
    grep -qF -- "$secret" "$HOME/output" && fail "$1: '$secret' in the output"
    grep -qF -- "$secret" "$HOME/.sca/log" 2>/dev/null && fail "$1: '$secret' in the log"
  done < <(printf '%s\n' "$default_key" "$default_pin" "$default_puk" \
    "$(cat "$(file_of key)")" "$(cat "$(file_of pin)")" "$(cat "$(file_of puk)")" | sort -u)
}

# --- success: the factory values, then the file values, in yubico-piv-tool's
# order; the key ends up with the file values; no file or config changes
reset_state
key_value="$(cat "$(file_of key)")"
pin_value="$(cat "$(file_of pin)")"
puk_value="$(cat "$(file_of puk)")"
before="$(files_state)"
run_backup --backup --device 23456789 subca
assert_eq 0 "$status" "backup: exit code ($out)"
assert_eq "set-mgm-key
change-pin
change-puk" "$(cat "$HOME/actions")" "backup: the actions, in order"
assert_eq "set-mgm-key key $default_key
set-mgm-key new $key_value
change-pin old $default_pin
change-pin new $pin_value
change-puk old $default_puk
change-puk new $puk_value" "$(cat "$HOME/received")" "backup: values received on stdin"
assert_eq "$key_value
$pin_value
$puk_value" "$(device_state)" "backup: the key has the values of the files"
assert_eq "$before" "$(files_state)" "backup: files and config unchanged"
grep -q '^ykman --device 23456789 piv info$' "$HOME/argv" || fail "backup: piv info of the backup key"
grep -q -- '--reader' "$HOME/argv" || fail "backup: yubico-piv-tool not given the reader"
assert_no_secrets_leaked "backup"
for expected in 'restore ' 'sca security_key upload --device 23456789 subca key' \
  'sca security_key upload --device 23456789 subca crt' \
  'sca security_key verify --device 23456789 subca' 'then delete '; do
  [[ "$out" == *"$expected"* ]] || fail "backup: next steps have '$expected': '$out'"
done

# --- run again: the key no longer has its defaults, so it is refused
: > "$HOME/actions"
run_backup --backup --device 23456789 subca
assert_eq 1 "$status" "second run: exit code"
[[ "$out" == *"factory pin, puk, management key"* ]] || fail "second run: names all three: '$out'"
[[ "$out" == *"sca security_key reset --device 23456789 subca"* ]] || fail "second run: gives the reset: '$out'"
assert_eq "" "$(cat "$HOME/actions")" "second run: nothing set"
assert_eq "$before" "$(files_state)" "second run: files unchanged"

# --- the key file is still there: no restore step
reset_state
mkdir -p "$(dirname "$(file_of pin)")"
touch "$(dirname "$(file_of pin)")/$(basename "$(file_of pin)" yubikey-pin.txt)key.pem"
run_backup --backup --device 23456789 subca
assert_eq 0 "$status" "with the key file: exit code"
[[ "$out" == *"restore "* ]] && fail "with the key file: says to restore it: '$out'"
[[ "$out" == *"sca security_key upload --device 23456789 subca key"* ]] || \
  fail "with the key file: next steps: '$out'"

# --- option refusals, before anything is touched
reset_state
before="$(files_state)"
run_backup --backup subca
assert_refused "no --device" "--backup needs --device SERIAL"
run_backup --backup --device 87654321 subca
assert_refused "--device is the configured key" "87654321 is the key configured for 'subca'"
run_backup --backup --roll-keys --device 23456789 subca
assert_refused "--roll-keys too" "can't be combined"
run_backup -b --device 12a45 subca
assert_refused "--device not a serial" "'12a45' is not a YubiKey serial"
assert_eq "" "$(cat "$HOME/argv")" "option refusals: no tool run"

# --- each file missing, empty or malformed: refused, named, value never shown
for name in key pin puk; do
  for bad in missing empty malformed; do
    reset_state
    file="$(file_of "$name")"
    case "$bad" in
      missing ) rm "$file"; expected="does not exist" ;;
      empty ) : > "$file"; expected="is empty" ;;
      malformed )
        case "$name" in
          key ) printf '%s' 0102030405060708010203040506070801020304050607ZZ > "$file" ;;
          pin ) printf '%s' '12 456' > "$file" ;;
          puk ) printf '%s' 123456789 > "$file" ;;
        esac
        expected="does not hold" ;;
    esac
    before="$(files_state)"
    run_backup --backup --device 23456789 subca
    assert_refused "$name file $bad" "$expected"
    [[ "$out" == *"'$file'"* ]] || fail "$name file $bad: names the file: '$out'"
    for value in 0102030405060708010203040506070801020304050607ZZ '12 456' 123456789; do
      [[ "$out" == *"$value"* ]] && fail "$name file $bad: output has the value"
    done
    grep -q '^yubico-piv-tool\|^ykman' "$HOME/argv" && fail "$name file $bad: a tool was run"
  done
done

# --- other malformed pins: too short, a newline in it
for value in 12345 $'123456\n7890'; do
  reset_state
  printf '%s' "$value" > "$(file_of pin)"
  before="$(files_state)"
  run_backup --backup --device 23456789 subca
  assert_refused "pin '$value'" "does not hold a pin"
done

# --- the backup key does not have one of its defaults, or can't tell
for changed in pin puk key metadata; do
  reset_state
  case "$changed" in
    key ) printf '%s' AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA > "$HOME/device/key"; expected="factory management key" ;;
    metadata ) export NO_METADATA=1; expected="factory pin, puk, management key" ;;
    * ) printf '%s' 999999 > "$HOME/device/$changed"; expected="factory $changed (" ;;
  esac
  device_before="$(device_state)"
  before="$(files_state)"
  run_backup --backup --device 23456789 subca
  assert_eq 1 "$status" "not default ($changed): exit code"
  [[ "$out" == *"$expected"* ]] || fail "not default ($changed): output has '$expected': '$out'"
  # reset --device on a backup key keeps the entity's files
  [[ "$out" == *"sca security_key reset --device 23456789 subca"* ]] || \
    fail "not default ($changed): gives the reset: '$out'"
  assert_eq "" "$(cat "$HOME/actions")" "not default ($changed): nothing set"
  assert_eq "$device_before" "$(device_state)" "not default ($changed): key unchanged"
  assert_eq "$before" "$(files_state)" "not default ($changed): files unchanged"
done

# --- no configured id: reset --device would move the files aside, so ykman is
# named instead
reset_state
sca config set subca security_key_id '' >/dev/null 2>&1 || fail "clear id"
printf '%s' 999999 > "$HOME/device/pin"
before="$(files_state)"
run_backup --backup --device 23456789 subca
assert_eq 1 "$status" "not default, no id: exit code"
[[ "$out" == *"ykman --device 23456789 piv reset"* ]] || fail "not default, no id: gives ykman: '$out'"
[[ "$out" == *"sca security_key reset"* ]] && fail "not default, no id: names sca security_key reset: '$out'"
assert_eq "" "$(cat "$HOME/actions")" "not default, no id: nothing set"

# --- ykman can't read the key
reset_state
before="$(files_state)"
export PIV_INFO_FAIL=1
run_backup --backup --device 23456789 subca
assert_refused "piv info fails" "ykman could not read the PIV application of the key 23456789"

# --- no ykman: refused before anything is touched (only where none is
# installed: a real one would see the real keys)
if ! (unset -f ykman; command -v ykman >/dev/null 2>&1); then
  reset_state
  before="$(files_state)"
  out="$(unset -f ykman; sca security_key init --backup --device 23456789 subca 2>&1)"
  status=$?
  assert_refused "no ykman" "--backup needs ykman"
  grep -q '^yubico-piv-tool\|^opensc-tool' "$HOME/argv" && fail "no ykman: a tool was run"
fi

# --- a yubico-piv-tool without --stdin-input: refused before the key is read
reset_state
before="$(files_state)"
export NO_STDIN_INPUT=1
run_backup --backup --device 23456789 subca
assert_eq 1 "$status" "no --stdin-input: exit code"
[[ "$out" == *"--stdin-input"* ]] || fail "no --stdin-input: names it: '$out'"
grep -q '^ykman --device' "$HOME/argv" && fail "no --stdin-input: the key was read"
assert_eq "" "$(cat "$HOME/actions")" "no --stdin-input: nothing set"
assert_eq "$before" "$(files_state)" "no --stdin-input: files unchanged"

# --- a step fails: nothing set, or what was set is named, with the way back
for step in set-mgm-key change-pin change-puk; do
  reset_state
  before="$(files_state)"
  export PIV_FAIL=$step
  run_backup --backup --device 23456789 subca
  assert_eq 1 "$status" "$step fails: exit code"
  case "$step" in
    set-mgm-key ) expected="Nothing was changed on it" ;;
    change-pin ) expected="Set on it from the files of 'subca': management key. The rest" ;;
    change-puk ) expected="Set on it from the files of 'subca': management key, pin. The rest" ;;
  esac
  [[ "$out" == *"$expected"* ]] || fail "$step fails: output has '$expected': '$out'"
  if [ "$step" != set-mgm-key ]; then
    [[ "$out" == *"sca security_key reset --device 23456789 subca"* ]] || fail "$step fails: gives the reset: '$out'"
  fi
  assert_eq "$before" "$(files_state)" "$step fails: files unchanged"
  assert_no_secrets_leaked "$step fails"
done

# --- pkcs11 keeps its refusal
reset_state
sca config set subca security_key_type pkcs11 >/dev/null 2>&1 || fail "set type pkcs11"
before="$(files_state)"
run_backup --backup --device 23456789 subca
assert_refused "pkcs11" "security_key_type 'pkcs11'"

test_done
