#!/bin/bash
# security_key fido2_init: with no FIDO2 PIN set it sets one; with one set it
# changes nothing unless --change; --change refuses a blocked PIN or one with a
# single try left, and names the tries left after a wrong current PIN; every
# bad PIN is refused before ykman sees it; ykman 4 and ykman 5 'fido info'
# output both parse; and no PIN reaches a command line, the log or the output.
#
# ykman is an executable shim first on PATH, not an exported function, so that
# its argv is what ps would show. it logs its argv to $HOME/device/argv.log and
# the lines change-pin reads on stdin to $HOME/device/stdin.log. the key is the
# folder $HOME/device: pin (absent: none set), retries, min_length, format (4
# or 5, the ykman version whose output it prints), serials ('ykman list
# --serials') and list ('ykman list').
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

# next to the built sca rather than in TMPDIR, which may be mounted noexec
shim_dir="$(mktemp -d "$(dirname "${SCA}")/test-fido2-init.XXXXXX")" || exit 2
test_cleanup+=("${shim_dir}")

cat > "${shim_dir}/ykman" <<'EOF'
#!/bin/bash
# the flag files in $HOME/device: info_fails (fido info fails), power_cycle (3
# wrong PINs in a row: info says so, change-pin refuses), change_pin_blocked
# (only change-pin refuses so), policy (change-pin refuses every new PIN as too
# simple)
D="$HOME/device"
printf '%s\n' "$(printf '%q ' ykman "$@")" >> "$D/argv.log"
if [ "$*" = "list --serials" ]; then cat "$D/serials"; exit 0; fi
if [ "$*" = "list" ]; then cat "$D/list"; exit 0; fi
if [ "$1" = --device ]; then
  grep -qxF -- "$2" "$D/serials" || { echo "Error: Failed to connect to YubiKey $2." >&2; exit 1; }
  shift 2
fi
retries=$(cat "$D/retries")
case "$*" in
  "fido info" )
    [ -f "$D/info_fails" ] && { echo "Error: No YubiKey found with the given interface(s)" >&2; exit 1; }
    if [ "$(cat "$D/format")" = 4 ]; then
      if [ ! -f "$D/pin" ]; then echo "PIN is not set."
      elif [ -f "$D/power_cycle" ]; then echo "PIN is temporarily blocked. Remove and re-insert the YubiKey to unblock."
      elif [ "$retries" = 0 ]; then echo "PIN is set, but has been blocked."
      else echo "PIN is set, with $retries attempt(s) remaining."
      fi
    else
      echo "AAGUID:                       d7781e5d-e353-46aa-afe2-3ca49f13332a"
      if [ ! -f "$D/pin" ]; then echo "PIN:                          Not set"
      elif [ "$retries" = 0 ]; then echo "PIN:                          Blocked"
      else echo "PIN:                          $retries attempt(s) remaining"
      fi
      echo "Minimum PIN length:           $(cat "$D/min_length")"
      [ -f "$D/pin" ] && [ -f "$D/power_cycle" ] && \
        echo "PIN is temporarily blocked. Remove and re-insert the YubiKey to unblock."
      echo "Always Require UV:            Off"
    fi
    exit 0
    ;;
  "fido access change-pin" )
    next() {
      IFS= read -r line || { echo "Error: end of input at a prompt" >&2; exit 1; }
      printf '%s\n' "$line" >> "$D/stdin.log"
    }
    if [ -f "$D/pin" ]; then
      printf 'Enter your current PIN: ' >&2
      next
      if [ -f "$D/power_cycle" ] || [ -f "$D/change_pin_blocked" ]; then
        echo "Error: PIN authentication is currently blocked. Remove and re-insert the YubiKey." >&2
        exit 1
      fi
      if [ "$line" != "$(cat "$D/pin")" ]; then
        echo $((retries - 1)) > "$D/retries"
        echo "Error: Wrong PIN." >&2
        exit 1
      fi
    fi
    printf 'Enter your new PIN: ' >&2
    next
    [ -f "$D/policy" ] && { echo "Error: New PIN doesn't meet complexity requirements." >&2; exit 1; }
    printf '%s' "$line" > "$D/pin"
    echo 8 > "$D/retries"
    echo "FIDO2 PIN was set." >&2
    exit 0
    ;;
esac
echo "Error: unexpected ykman call" >&2
exit 2
EOF
chmod +x "${shim_dir}/ykman"

PATH="${shim_dir}:${PATH}"
# if bash skipped the shim (noexec mount), every check below would pass unseen
if [ "$(command -v ykman)" != "${shim_dir}/ykman" ]; then
  echo "error: can't run the ykman shim in ${shim_dir} (noexec?)" >&2
  exit 2
fi

D="$HOME/device"
serial=38263298
other=11111111

# one ykman 5 key attached, with no FIDO2 PIN set, and the PIN files
reset_state() {
  rm -rf "$D" "$HOME/pins" "$HOME/.sca"
  mkdir -p "$D" "$HOME/pins" "$HOME/.sca"
  echo 8 > "$D/retries"
  echo 4 > "$D/min_length"
  echo 5 > "$D/format"
  echo $serial > "$D/serials"
  echo "YubiKey 5 NFC (5.7.4) [OTP+FIDO+CCID] Serial: $serial" > "$D/list"
  : > "$D/argv.log"
  : > "$D/stdin.log"
  printf '%s\n' "$new_pin" > "$HOME/pins/new"
  printf '%s\n' "$current_pin" > "$HOME/pins/current"
}

# a FIDO2 PIN set on the key
set_pin() {
  printf '%s' "$1" > "$D/pin"
}

current_pin="fido-current-4711"
new_pin="fido-new-0815"

# assert_untouched WHAT [PIN] - change-pin never ran, and the PIN is PIN (or
# none is set)
assert_untouched() {
  grep -q 'change-pin' "$D/argv.log" && fail "$1: change-pin ran: $(cat "$D/argv.log")"
  [ -s "$D/stdin.log" ] && fail "$1: PINs were sent to ykman"
  if [ -n "${2:-}" ]; then
    assert_eq "$2" "$(cat "$D/pin")" "$1: PIN"
  else
    [ -e "$D/pin" ] && fail "$1: a PIN was set"
  fi
  return 0
}

config_file="$HOME/.sca/config/sca.config"

# --- -h works without config
output="$(sca security_key fido2_init -h 2>&1)" || fail "fido2_init -h fails: $output"
[[ "$output" == *"--new-pin-file FILE"* ]] || fail "fido2_init -h prints no options: $output"

# --- no PIN set: it is set, the new PIN alone on ykman's stdin
reset_state
output="$(sca security_key fido2_init --new-pin-file "$HOME/pins/new" 2>&1)"
assert_eq 0 "$?" "set exit code: $output"
assert_eq "$new_pin" "$(cat "$D/pin")" "the PIN set"
assert_eq "$new_pin" "$(cat "$D/stdin.log")" "ykman's stdin when no PIN is set"
grep -qx "ykman --device $serial fido access change-pin " "$D/argv.log" || \
  fail "change-pin is not run with --device and nothing else: $(cat "$D/argv.log")"
[[ "$output" == *"the FIDO2 PIN of the YubiKey $serial is set."* ]] || fail "set message: $output"
[[ "$output" == *"sca does not store the FIDO2 PIN"*"8 wrong tries"*"'sca security_key fido2_reset'"*"deletes"*"every passkey"* ]] || \
  fail "no reminder after setting the PIN: $output"
[ ! -e "$config_file" ] || fail "fido2_init creates a sca config"

# --- a PIN set, no --change: exit 0, nothing asked for or read, nothing changed
reset_state
set_pin "$current_pin"
output="$(sca security_key fido2_init --new-pin-file "$HOME/pins/missing" < /dev/null 2>&1)"
assert_eq 0 "$?" "already set exit code: $output"
[[ "$output" == *"a FIDO2 PIN is already set on the YubiKey $serial (8 tries left)"*"--change"* ]] || \
  fail "already set message: $output"
assert_untouched "a PIN already set" "$current_pin"
assert_eq 8 "$(cat "$D/retries")" "retries after the no-op"

# --- --change: the current PIN, then the new one
reset_state
set_pin "$current_pin"
output="$(sca security_key fido2_init --change --current-pin-file "$HOME/pins/current" \
  --new-pin-file "$HOME/pins/new" 2>&1)"
assert_eq 0 "$?" "--change exit code: $output"
assert_eq "$new_pin" "$(cat "$D/pin")" "the PIN after --change"
assert_eq "$current_pin
$new_pin" "$(cat "$D/stdin.log")" "ykman's stdin with --change"
[[ "$output" == *"the FIDO2 PIN of the YubiKey $serial is changed."* ]] || fail "--change message: $output"

# --- --change with a wrong current PIN: the tries left named, nothing changed
reset_state
set_pin "$current_pin"
printf '%s\n' "wrong-current-pin" > "$HOME/pins/wrong"
output="$(sca security_key fido2_init --change --current-pin-file "$HOME/pins/wrong" \
  --new-pin-file "$HOME/pins/new" 2>&1)" && fail "a wrong current PIN exits 0"
[[ "$output" == *"rejected the current FIDO2 PIN (7 tries left). nothing was changed."* ]] || \
  fail "wrong current PIN message: $output"
assert_eq "$current_pin" "$(cat "$D/pin")" "the PIN after a wrong current PIN"

# --- --change with no PIN set
reset_state
output="$(sca security_key fido2_init --change --current-pin-file "$HOME/pins/current" \
  --new-pin-file "$HOME/pins/new" 2>&1)" && fail "--change with no PIN set exits 0"
[[ "$output" == *"no FIDO2 PIN is set"*"run without --change to set one"* ]] || \
  fail "--change with no PIN set message: $output"
assert_untouched "--change with no PIN set"

# --- bad options are refused before any ykman call
reset_state
assert_fails sca security_key fido2_init --current-pin-file "$HOME/pins/current" --new-pin-file "$HOME/pins/new"
output="$(sca security_key fido2_init --current-pin-file "$HOME/pins/current" 2>&1)"
[[ "$output" == *"--current-pin-file is only used with --change"* ]] || \
  fail "--current-pin-file without --change message: $output"
assert_fails sca security_key fido2_init extra --new-pin-file "$HOME/pins/new"
assert_fails sca security_key fido2_init --no-such-option
assert_eq "" "$(cat "$D/argv.log")" "bad options calls"
# getopt takes --new-pin for --new-pin-file: the value is a file name, never a
# PIN
assert_fails sca security_key fido2_init --new-pin "$new_pin"
assert_untouched "--new-pin VALUE"

# --- bad PINs are refused before ykman sees them
check_refused() {
  local what="$1" expected="$2"
  shift 2
  local output
  output="$(sca security_key fido2_init "$@" 2>&1)" && fail "$what exits 0"
  [[ "$output" == *"$expected"*"nothing was changed"* ]] || fail "$what message: $output"
  assert_untouched "$what" "${refused_pin:-}"
}
reset_state
printf '%s\n' 123 > "$HOME/pins/short"
check_refused "a 3-character PIN" "at least 4 characters" --new-pin-file "$HOME/pins/short"
echo 6 > "$D/min_length"
printf '%s\n' 12345 > "$HOME/pins/short"
check_refused "a PIN under the key's minimum" "at least 6 characters" --new-pin-file "$HOME/pins/short"
echo 4 > "$D/min_length"
printf '%064d\n' 0 > "$HOME/pins/long"
check_refused "a 64-byte PIN" "at most 63 bytes" --new-pin-file "$HOME/pins/long"
# 32 characters, but 64 bytes in UTF-8
printf 'é%.0s' {1..32} > "$HOME/pins/long"
LC_ALL=C.UTF-8 check_refused "a 64-byte PIN of 32 characters" "at most 63 bytes" --new-pin-file "$HOME/pins/long"
printf 'line-one-1\nline-two-2\n' > "$HOME/pins/twolines"
check_refused "a two-line PIN" "single line" --new-pin-file "$HOME/pins/twolines"
check_refused "a missing PIN file" "can't read" --new-pin-file "$HOME/pins/none"
check_refused "no PIN file and no terminal" "stdin is not a terminal" < /dev/null
refused_pin="$current_pin"
set_pin "$current_pin"
check_refused "the new PIN is the current one" "same as the current one" --change \
  --current-pin-file "$HOME/pins/current" --new-pin-file "$HOME/pins/current"
printf '%s\n' 123 > "$HOME/pins/short3"
check_refused "a 3-character current PIN" "current FIDO2 PIN must be at least 4" --change \
  --current-pin-file "$HOME/pins/short3" --new-pin-file "$HOME/pins/new"
check_refused "--change with no current PIN file and no terminal" "stdin is not a terminal" \
  --change --new-pin-file "$HOME/pins/new" < /dev/null
# a 63-byte PIN is taken
printf '%063d\n' 7 > "$HOME/pins/max"
sca security_key fido2_init --change --current-pin-file "$HOME/pins/current" \
  --new-pin-file "$HOME/pins/max" >/dev/null 2>&1 || fail "a 63-byte PIN is refused"
assert_eq "$(printf '%063d' 7)" "$(cat "$D/pin")" "the 63-byte PIN"
refused_pin=''

# --- blocked, one try left, unplug needed: --change tries nothing
reset_state
refused_pin="$current_pin"
set_pin "$current_pin"
echo 0 > "$D/retries"
check_refused "a blocked PIN" "is blocked (no tries left). only 'sca security_key fido2_reset'" --change \
  --current-pin-file "$HOME/pins/current" --new-pin-file "$HOME/pins/new"
output="$(sca security_key fido2_init --change --current-pin-file "$HOME/pins/current" \
  --new-pin-file "$HOME/pins/new" 2>&1)"
[[ "$output" == *"deletes every passkey"*"touch within seconds of plugging the key in"* ]] || \
  fail "the blocked message doesn't explain the reset: $output"
echo 4 > "$D/format"
check_refused "a blocked PIN (ykman 4)" "is blocked (no tries left)" --change \
  --current-pin-file "$HOME/pins/current" --new-pin-file "$HOME/pins/new"
echo 5 > "$D/format"
echo 1 > "$D/retries"
check_refused "one try left" "1 try left" --change \
  --current-pin-file "$HOME/pins/current" --new-pin-file "$HOME/pins/new"
assert_eq 1 "$(cat "$D/retries")" "retries after refusing with one try left"
output="$(sca security_key fido2_init --change --current-pin-file "$HOME/pins/current" \
  --new-pin-file "$HOME/pins/new" 2>&1)"
[[ "$output" == *"otherwise only 'sca security_key fido2_reset' clears it"* ]] || \
  fail "one try left: fido2_reset is not named: $output"
echo 8 > "$D/retries"
echo 4 > "$D/format"
: > "$D/power_cycle"
check_refused "3 wrong in a row (ykman 4)" "unplug it, plug it back in" --change \
  --current-pin-file "$HOME/pins/current" --new-pin-file "$HOME/pins/new"
echo 5 > "$D/format"
check_refused "3 wrong in a row (ykman 5)" "unplug it, plug it back in" --change \
  --current-pin-file "$HOME/pins/current" --new-pin-file "$HOME/pins/new"
refused_pin=''

# --- ykman failures are told apart. change_pin_blocked: change-pin finds the
# PIN blocked until a replug, which 'fido info' didn't show yet
reset_state
set_pin "$current_pin"
: > "$D/change_pin_blocked"
output="$(sca security_key fido2_init --change --current-pin-file "$HOME/pins/current" \
  --new-pin-file "$HOME/pins/new" 2>&1)" && fail "PIN auth blocked exits 0"
[[ "$output" == *"unplug it, plug it back in and retry. nothing was changed."* ]] || \
  fail "PIN auth blocked message: $output"
rm "$D/change_pin_blocked"
: > "$D/policy"
output="$(sca security_key fido2_init --change --current-pin-file "$HOME/pins/current" \
  --new-pin-file "$HOME/pins/new" 2>&1)" && fail "a PIN policy violation exits 0"
[[ "$output" == *"the YubiKey refused the new PIN: choose a longer or less simple one. nothing was changed."* ]] || \
  fail "PIN policy message: $output"
assert_eq "$current_pin" "$(cat "$D/pin")" "the PIN after a policy violation"
rm "$D/policy"
: > "$D/argv.log"
: > "$D/stdin.log"
: > "$D/info_fails"
output="$(sca security_key fido2_init --new-pin-file "$HOME/pins/new" 2>&1)" && fail "a failing fido info exits 0"
[[ "$output" == *"'ykman fido info' failed: Error: No YubiKey found"*"FIDO (USB HID)"*"sca install --fido2"*"nothing was changed"* ]] || \
  fail "failing fido info message: $output"
assert_untouched "a failing fido info" "$current_pin"

# --- ykman 4 output: set, already set, change
reset_state
echo 4 > "$D/format"
sca security_key fido2_init --new-pin-file "$HOME/pins/current" >/dev/null 2>&1 || fail "set with ykman 4"
assert_eq "$current_pin" "$(cat "$D/pin")" "the PIN set with ykman 4"
output="$(sca security_key fido2_init 2>&1 < /dev/null)" || fail "already set with ykman 4: $output"
[[ "$output" == *"already set"*"(8 tries left)"* ]] || fail "already set with ykman 4 message: $output"
sca security_key fido2_init --change --current-pin-file "$HOME/pins/current" \
  --new-pin-file "$HOME/pins/new" >/dev/null 2>&1 || fail "--change with ykman 4"
assert_eq "$new_pin" "$(cat "$D/pin")" "the PIN changed with ykman 4"

# --- the key: two without --device, --device not attached, none at all
reset_state
printf '%s\n' $serial $other > "$D/serials"
output="$(sca security_key fido2_init --new-pin-file "$HOME/pins/new" 2>&1)" && fail "two keys without --device exits 0"
[[ "$output" == *"more than one"*"$serial, $other"*"--device"* ]] || fail "two keys message: $output"
assert_untouched "two keys without --device"
sca security_key fido2_init --device $other --new-pin-file "$HOME/pins/new" >/dev/null 2>&1 || \
  fail "--device with two keys"
grep -q "^ykman --device $other fido access change-pin" "$D/argv.log" || \
  fail "--device is not passed to change-pin: $(cat "$D/argv.log")"
reset_state
output="$(sca security_key fido2_init --device 99999999 --new-pin-file "$HOME/pins/new" 2>&1)" && \
  fail "--device not attached exits 0"
[[ "$output" == *"no security key with serial '99999999'"* ]] || fail "--device not attached message: $output"
assert_untouched "--device not attached"
: > "$D/serials"
: > "$D/list"
output="$(sca security_key fido2_init --new-pin-file "$HOME/pins/new" 2>&1)" && fail "no key exits 0"
[[ "$output" == *"no YubiKey found"* ]] || fail "no key message: $output"

# --- a key with no serial: used without --device when it is the only one
reset_state
: > "$D/serials"
echo "Security Key NFC by Yubico (5.4.3) [FIDO]" > "$D/list"
output="$(sca security_key fido2_init --new-pin-file "$HOME/pins/new" 2>&1)"
assert_eq 0 "$?" "a key with no serial exit code: $output"
assert_eq "$new_pin" "$(cat "$D/pin")" "the PIN of a key with no serial"
grep -qx "ykman fido access change-pin " "$D/argv.log" || \
  fail "change-pin on a key with no serial: $(cat "$D/argv.log")"
[[ "$output" == *"the FIDO2 PIN of the YubiKey is set."* ]] || fail "no serial message: $output"
rm "$D/pin"
echo "Security Key NFC by Yubico (5.4.3) [FIDO]" >> "$D/list"
: > "$D/argv.log"
: > "$D/stdin.log"
output="$(sca security_key fido2_init --new-pin-file "$HOME/pins/new" 2>&1)" && fail "two keys with no serial exit 0"
[[ "$output" == *"2 YubiKeys without a serial"* ]] || fail "two keys with no serial message: $output"
assert_untouched "two keys with no serial"

# --- at a terminal, a new PIN is asked for twice; a mismatch changes nothing.
# script(1) provides the terminal, where it is installed.
if command -v script >/dev/null 2>&1; then
  reset_state
  printf '%s\n' "$new_pin" "$new_pin" | \
    script -qec "bash '${SCA}' security_key fido2_init" /dev/null > "$HOME/tty.out" 2>&1
  assert_eq "$new_pin" "$(cat "$D/pin" 2>/dev/null)" "PIN typed at the terminal: $(cat "$HOME/tty.out")"
  reset_state
  printf '%s\n' "$new_pin" "not-the-same" | \
    script -qec "bash '${SCA}' security_key fido2_init" /dev/null > "$HOME/tty.out" 2>&1
  grep -q "don't match" "$HOME/tty.out" || fail "a mismatch at the terminal: $(cat "$HOME/tty.out")"
  assert_untouched "a mismatch at the terminal"
fi

# --- a missing ykman names sca install --fido2
reset_state
noykman_path="$HOME/bin-noykman"
mkdir -p "$noykman_path"
for tool in bash cat getopt grep awk sed wc tr mkdir rm; do
  ln -s "$(command -v "$tool")" "$noykman_path/$tool"
done
output="$(PATH="$noykman_path" sca security_key fido2_init --new-pin-file "$HOME/pins/new" 2>&1)" && \
  fail "fido2_init exits 0 without ykman"
[[ "$output" == *"ykman not found"*"sca install --fido2"* ]] || fail "missing ykman message: $output"
assert_eq "" "$(cat "$D/argv.log")" "calls without ykman"

# --- no PIN in any argv, in the -d log or the output
reset_state
output="$(sca -d security_key fido2_init --new-pin-file "$HOME/pins/current" 2>&1)"
assert_eq 0 "$?" "-d set exit code: $output"
change_output="$(sca -d security_key fido2_init --change --current-pin-file "$HOME/pins/current" \
  --new-pin-file "$HOME/pins/new" 2>&1)"
assert_eq 0 "$?" "-d --change exit code: $change_output"
printf '%s\n' "wrong-pin-1234" > "$HOME/pins/wrong"
wrong_output="$(sca -d security_key fido2_init --change --current-pin-file "$HOME/pins/wrong" \
  --new-pin-file "$HOME/pins/current" 2>&1)" && fail "-d wrong PIN exits 0"
[ -s "$HOME/.sca/log" ] || fail "-d run wrote no log"
for pin in "$current_pin" "$new_pin" wrong-pin-1234; do
  grep -qF -- "$pin" "$D/stdin.log" || fail "the shim never got '$pin', so the check below proves nothing"
  grep -F -- "$pin" "$D/argv.log" && fail "PIN '$pin' on a command line"
  grep -F -- "$pin" "$HOME/.sca/log" && fail "PIN '$pin' in the log"
  [[ "$output$change_output$wrong_output" == *"$pin"* ]] && fail "PIN '$pin' in the output"
done
grep -E -- '--(new-)?pin( |=|$)' "$D/argv.log" && fail "--pin or --new-pin on a ykman command line"

test_done
