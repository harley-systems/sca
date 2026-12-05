#!/bin/bash
# security_key change_pin: the pin is changed to one the user chooses, the pin
# file then matches the key, a refused current pin is tried once only and
# leaves every pin file as it was, a bad new pin or too few tries left stop it
# before the pin is tried, and other entities on the same key keep in step.
#
# the tools are stubbed as exported shell functions, as in
# test_security_key_unblock_pin.sh.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

# one yubikey in reader 0, serial STUB_SERIAL (default 5414483)
opensc-tool() {
  if [ "$1" = "--info" ]; then
    echo "OpenSC 0.23.0 [gcc  12.2.0]"
    return 0
  fi
  [ "$1" = "--list-readers" ] || return 1
  printf 'Nr.  Card  Features  Name\n'
  printf '0    Yes             Yubico YubiKey OTP+FIDO+CCID 00 00\n'
}
ykman() {
  echo "ykman $*" >> "$HOME/tools.log"
  echo "Serial number: ${STUB_SERIAL:-5414483}"
}
# a minimal PIV device kept in $HOME/device: the pin, the puk, and the pin
# tries left in pin_tries. -a status prints the tries, and fails while
# status_fails exists. unblock-pin sets the new pin if the puk matches.
# change-pin reads the current and the new pin from stdin with --stdin-input,
# printing the prompt names as the real tool does, and is logged in
# $HOME/device/calls. while $HOME/device/setup exists (init in reset_state) it
# takes any current pin.
yubico-piv-tool() {
  echo "yubico-piv-tool $*" >> "$HOME/tools.log"
  local action='' old='' new='' key='' stdin_input=false
  while [ $# -gt 0 ]; do
    case "$1" in
      --full-help ) echo '      --stdin-input        Read sensitive values from stdin'; return 0 ;;
      --stdin-input ) stdin_input=true ;;
      -k ) key='-' ;;
      -a ) action=$2; shift ;;
      --reader ) shift ;;
    esac
    shift
  done
  case "$action" in
    status )
      [ -f "$HOME/device/status_fails" ] && { echo "Failed to connect to card." >&2; return 1; }
      printf 'Version:\t5.4.3\nPIN tries left:\t%s\n' "$(cat "$HOME/device/pin_tries")"
      return 0 ;;
    set-mgm-key ) [ "$key" = - ] && read -r key; read -r new; return 0 ;;
    change-puk ) read -r old; read -r new; printf '%s' "$new" > "$HOME/device/puk"; return 0 ;;
    unblock-pin )
      read -r old; read -r new
      echo unblock-pin >> "$HOME/device/calls"
      [ "$old" = "$(cat "$HOME/device/puk")" ] || return 1
      printf '%s' "$new" > "$HOME/device/pin"
      echo 3 > "$HOME/device/pin_tries"
      return 0 ;;
    change-pin ) ;;
    * ) return 1 ;;
  esac
  [ $stdin_input = true ] || return 1
  echo pin
  read -r old
  echo "new pin"
  read -r new
  if [ -f "$HOME/device/setup" ]; then
    printf '%s' "$new" > "$HOME/device/pin"
    return 0
  fi
  echo change-pin >> "$HOME/device/calls"
  local tries
  tries=$(cat "$HOME/device/pin_tries")
  if [ "$tries" -eq 0 ]; then
    echo "The pin code is blocked, you will have to unblock it." >&2
    return 1
  fi
  if [ "$old" != "$(cat "$HOME/device/pin")" ]; then
    tries=$((tries - 1))
    echo "$tries" > "$HOME/device/pin_tries"
    echo "Failed changing/unblocking code, now $tries tries left before blocked." >&2
    return 1
  fi
  printf '%s' "$new" > "$HOME/device/pin"
  echo 3 > "$HOME/device/pin_tries"
  echo "Successfully changed the pin code."
}
# signs only with the pin on the device
pkcs11-tool() {
  local pin='' out='' pin_var=''
  while [ $# -gt 0 ]; do
    case "$1" in
      --pin )
        pin=$2
        if [[ "$pin" == env:* ]]; then
          pin_var=${pin#env:}
          pin=${!pin_var}
        fi
        shift ;;
      -o ) out=$2; shift ;;
    esac
    shift
  done
  if [ "$pin" != "$(cat "$HOME/device/pin")" ]; then
    echo "error: PKCS11 function C_Login failed: rv = CKR_PIN_INCORRECT (0xa0)" >&2
    return 1
  fi
  echo signature > "$out"
}
export -f opensc-tool ykman yubico-piv-tool pkcs11-tool

old_pin=246810
new_pin=13579135

# subca and user are initialized on the same key, which records its serial for
# both, and both pin files hold the pin on the key
reset_state() {
  rm -rf "$HOME/.sca" "$HOME/device" "$HOME/new-pin.txt" "$HOME/tools.log"
  mkdir -p "$HOME/device"
  echo 3 > "$HOME/device/pin_tries"
  touch "$HOME/device/setup"
  sca config create all >/dev/null 2>&1 || fail "config create all"
  # verify needs a ykcs11 module file to exist; pkcs11-tool is stubbed
  touch "$HOME/libykcs11.so"
  cat >> "$HOME/.sca/config/sca.config" <<EOF
export ykcs11_module="$HOME/libykcs11.so"
export user_use_security_key=true
export user_security_key_type=yubikey
EOF
  sca security_key init subca >/dev/null 2>&1 || fail "security_key init subca"
  sca security_key init user >/dev/null 2>&1 || fail "security_key init user"
  rm -f "$HOME/device/setup"
  subca_pin_file="$(find "$HOME/.sca" -name '*-subca-yubikey-pin.txt')"
  user_pin_file="$(find "$HOME/.sca" -path '*/users/*' -name '*-yubikey-pin.txt')"
  [ -f "$subca_pin_file" ] && [ -f "$user_pin_file" ] || fail "pin files after init"
  printf '%s' "$old_pin" > "$HOME/device/pin"
  printf '%s' "$old_pin" > "$subca_pin_file"
  printf '%s' "$old_pin" > "$user_pin_file"
  printf '%s\n' "$new_pin" > "$HOME/new-pin.txt"
  rm -f "$HOME/tools.log"
}

calls() {
  [ -f "$HOME/device/calls" ] && grep -c change-pin "$HOME/device/calls" || echo 0
}

perm() {
  stat -c '%a' "$1"
}

leftover_files() {
  find "$HOME/.sca" -name '*.new.*'
}

# --- the pin is changed, and both pin files on the key follow it
reset_state
output="$(sca security_key change_pin --new-pin-file "$HOME/new-pin.txt" subca 2>&1)"
assert_eq 0 "$?" "change_pin exit code"
assert_eq "$new_pin" "$(cat "$HOME/device/pin")" "the key has the new pin"
assert_eq "$new_pin" "$(cat "$subca_pin_file")" "the subca pin file has the new pin"
assert_eq "${#new_pin}" "$(wc -c < "$subca_pin_file" | tr -d ' ')" "no newline in the pin file"
assert_eq 600 "$(perm "$subca_pin_file")" "pin file mode"
assert_eq "$new_pin" "$(cat "$user_pin_file")" "user, on the same key with the old pin, follows"
assert_eq 600 "$(perm "$user_pin_file")" "user pin file mode"
assert_eq "" "$(leftover_files)" "no temporary files left"
assert_eq 1 "$(calls)" "change-pin run once"
[[ "$output" == *"$subca_pin_file"* ]] && [[ "$output" == *"$user_pin_file"* ]] || \
  fail "the output names both files written: '$output'"
[[ "$output" == *"$new_pin"* ]] || [[ "$output" == *"$old_pin"* ]] && fail "a pin in the output: '$output'"
[[ "$output" == *warning* ]] && fail "no warning expected: '$output'"
[[ "$output" == *note:* ]] && fail "no note expected: '$output'"
assert_eq "$new_pin" "$(cat "$HOME/new-pin.txt")" "--new-pin-file is left in place"
output="$(sca security_key verify subca 2>&1)"
[[ "$output" == *"SUCCESS"* ]] || fail "verify passes with the new pin: '$output'"

# --- the entity defaults to user; a pin file with another value is left alone
reset_state
printf '%s' 999999 > "$subca_pin_file"
stderr="$(sca security_key change_pin --new-pin-file "$HOME/new-pin.txt" 2>&1 >/dev/null)"
assert_eq 0 "$?" "change_pin with no entity exit code"
assert_eq "$new_pin" "$(cat "$user_pin_file")" "no entity changes the user pin file"
assert_eq 999999 "$(cat "$subca_pin_file")" "a pin file with another pin is left alone"
[[ "$stderr" == *"warning:"*"subca"*"$subca_pin_file"* ]] || \
  fail "the pin file left alone is named in a warning: '$stderr'"

# --- another key's entity is not touched
reset_state
echo "export subca_security_key_id=1111111" >> "$HOME/.sca/config/sca.config"
stderr="$(sca security_key change_pin --new-pin-file "$HOME/new-pin.txt" user 2>&1 >/dev/null)"
assert_eq "$old_pin" "$(cat "$subca_pin_file")" "an entity on another key is left alone"
[[ "$stderr" == *warning* ]] && fail "no warning for an entity on another key: '$stderr'"

# a listing of every file under ~/.sca with its mode and content
sca_files() {
  local f
  find "$HOME/.sca" -type f -not -path "$HOME/.sca/log*" | sort | while read -r f; do
    echo "$f $(perm "$f")"
    cat "$f"
    echo
  done
}

# --- a backup key (--device naming another key than the configured one):
# refused before a tool runs or the new pin is read, with nothing changed, and
# the message gives the order to follow
reset_state
echo "export subca_security_key_id=1111111" >> "$HOME/.sca/config/sca.config"
before="$(sca_files)"
# a missing --new-pin-file shows that the new pin is not read
stderr="$(sca security_key change_pin --device 5414483 --new-pin-file "$HOME/missing.txt" subca 2>&1 >/dev/null)"
assert_eq 1 "$?" "backup key: exit code"
assert_eq "" "$(cat "$HOME/tools.log" 2>/dev/null)" "backup key: no ykman or yubico-piv-tool call"
assert_eq 0 "$(calls)" "backup key: change-pin not run"
assert_eq "$old_pin" "$(cat "$HOME/device/pin")" "backup key: the key keeps its pin"
assert_eq "$before" "$(sca_files)" "backup key: ~/.sca unchanged"
[[ "$stderr" == *"'5414483' is not subca's configured key 1111111"*"'sca security_key change_pin subca'"*"'sca security_key unblock_pin --device 5414483 subca'"*"nothing was changed"* ]] || \
  fail "backup key: the error gives the order to follow: '$stderr'"
[[ "$stderr" == *"$new_pin"* || "$stderr" == *"$old_pin"* ]] && fail "backup key: a pin in stderr"

# --- a backup key with --no-pin-file: the pin file is not removed
reset_state
echo "export user_security_key_id=1111111" >> "$HOME/.sca/config/sca.config"
before="$(sca_files)"
stderr="$(sca security_key change_pin --device 5414483 --no-pin-file --new-pin-file "$HOME/new-pin.txt" user 2>&1 >/dev/null)"
assert_eq 1 "$?" "backup key, --no-pin-file: exit code"
assert_eq "" "$(cat "$HOME/tools.log" 2>/dev/null)" "backup key, --no-pin-file: no tool call"
assert_file_exists "$user_pin_file" "backup key, --no-pin-file: the pin file is left in place"
assert_eq "$before" "$(sca_files)" "backup key, --no-pin-file: ~/.sca unchanged"
[[ "$stderr" == *"'sca security_key unblock_pin --device 5414483 user'"* ]] || \
  fail "backup key, --no-pin-file: names unblock_pin --device: '$stderr'"

# --- --device naming the configured key, or with no configured id: changed
# as usual
for configured_id in 5414483 ''; do
  reset_state
  echo "export subca_security_key_id=$configured_id" >> "$HOME/.sca/config/sca.config"
  stderr="$(sca security_key change_pin --device 5414483 --new-pin-file "$HOME/new-pin.txt" subca 2>&1 >/dev/null)"
  assert_eq 0 "$?" "--device, configured id '$configured_id': exit code"
  assert_eq "$new_pin" "$(cat "$HOME/device/pin")" "--device, configured id '$configured_id': the key has the new pin"
  assert_eq "$new_pin" "$(cat "$subca_pin_file")" "--device, configured id '$configured_id': the pin file has the new pin"
  [[ "$stderr" == *note:* ]] && fail "--device, configured id '$configured_id': no note expected: '$stderr'"
done

# --- a wrong current pin: one attempt, pin files unchanged, tries reported
reset_state
printf '%s' 111111 > "$subca_pin_file"
stderr="$(sca security_key change_pin --new-pin-file "$HOME/new-pin.txt" subca 2>&1 >/dev/null)"
assert_eq 1 "$?" "wrong pin exit code"
assert_eq 111111 "$(cat "$subca_pin_file")" "pin file unchanged after a wrong pin"
assert_eq "$old_pin" "$(cat "$user_pin_file")" "other pin file unchanged after a wrong pin"
assert_eq "$old_pin" "$(cat "$HOME/device/pin")" "the key keeps its pin"
assert_eq 1 "$(calls)" "the pin is tried once only"
assert_eq "" "$(leftover_files)" "no temporary files left after a wrong pin"
[[ "$stderr" == *"2 pin tries remain"* ]] || fail "stderr gives the tries left: '$stderr'"
[[ "$stderr" == *"out of step"* ]] || fail "stderr says the pin file is out of step: '$stderr'"
[[ "$stderr" == *111111* ]] && fail "the pin in stderr: '$stderr'"

# --- a bad new pin is refused before the key is touched
for bad in 12345 123456789 '123 456' $'123456\n78' 'pin12ä'; do
  reset_state
  printf '%s' "$bad" > "$HOME/new-pin.txt"
  stderr="$(sca security_key change_pin --new-pin-file "$HOME/new-pin.txt" subca 2>&1 >/dev/null)"
  assert_eq 1 "$?" "new pin '$bad' exit code"
  assert_eq 0 "$(calls)" "new pin '$bad': change-pin not run"
  assert_eq "$old_pin" "$(cat "$subca_pin_file")" "new pin '$bad': pin file unchanged"
  [[ "$stderr" == *"nothing was changed"* ]] || fail "new pin '$bad': '$stderr'"
done
# the same pin as the current one
reset_state
printf '%s' "$old_pin" > "$HOME/new-pin.txt"
stderr="$(sca security_key change_pin --new-pin-file "$HOME/new-pin.txt" subca 2>&1 >/dev/null)"
assert_eq 1 "$?" "same pin exit code"
assert_eq 0 "$(calls)" "same pin: change-pin not run"
[[ "$stderr" == *"nothing to change"* ]] || fail "same pin: '$stderr'"
# 8 characters, not only digits, are taken
reset_state
printf '%s' 'Ab3$x!9z' > "$HOME/new-pin.txt"
assert_succeeds sca security_key change_pin --new-pin-file "$HOME/new-pin.txt" subca
assert_eq 'Ab3$x!9z' "$(cat "$subca_pin_file")" "an 8-character pin of letters and signs"

# --- one try or none left: nothing is tried, unblock_pin is named
reset_state
echo 1 > "$HOME/device/pin_tries"
stderr="$(sca security_key change_pin --new-pin-file "$HOME/new-pin.txt" subca 2>&1 >/dev/null)"
assert_eq 1 "$?" "one try left exit code"
assert_eq 0 "$(calls)" "one try left: change-pin not run"
assert_eq 1 "$(cat "$HOME/device/pin_tries")" "one try left: still one"
[[ "$stderr" == *"sca security_key unblock_pin --keep-pin subca"* ]] || fail "one try left: '$stderr'"
reset_state
echo 0 > "$HOME/device/pin_tries"
stderr="$(sca security_key change_pin --new-pin-file "$HOME/new-pin.txt" subca 2>&1 >/dev/null)"
assert_eq 1 "$?" "blocked exit code"
assert_eq 0 "$(calls)" "blocked: change-pin not run"
[[ "$stderr" == *"blocked"*"sca security_key unblock_pin subca"* ]] || fail "blocked: '$stderr'"
reset_state
touch "$HOME/device/status_fails"
stderr="$(sca security_key change_pin --new-pin-file "$HOME/new-pin.txt" subca 2>&1 >/dev/null)"
assert_eq 1 "$?" "status fails exit code"
assert_eq 0 "$(calls)" "status fails: change-pin not run"
[[ "$stderr" == *"ykman --device 5414483 piv info"* ]] || fail "status fails: '$stderr'"

# --- --no-pin-file: refused for ca and subca, removes the user's file
reset_state
for entity in ca subca; do
  stderr="$(sca security_key change_pin --no-pin-file --new-pin-file "$HOME/new-pin.txt" $entity 2>&1 >/dev/null)"
  assert_eq 1 "$?" "--no-pin-file $entity exit code"
  [[ "$stderr" == *"--no-pin-file is refused"* ]] || fail "--no-pin-file $entity: '$stderr'"
done
assert_eq 0 "$(calls)" "--no-pin-file refused: change-pin not run"
assert_eq "$old_pin" "$(cat "$subca_pin_file")" "--no-pin-file refused: pin file unchanged"
stderr="$(sca security_key change_pin --no-pin-file --new-pin-file "$HOME/new-pin.txt" user 2>&1 >/dev/null)"
assert_eq 0 "$?" "--no-pin-file user exit code"
[ -e "$user_pin_file" ] && fail "--no-pin-file: the user pin file is still there"
assert_eq "$new_pin" "$(cat "$HOME/device/pin")" "--no-pin-file: the key has the new pin"
assert_eq "$new_pin" "$(cat "$subca_pin_file")" "--no-pin-file: subca on the same key keeps a file, with the new pin"
assert_eq "" "$(leftover_files)" "--no-pin-file: no temporary files"
[[ "$stderr" == *"warning:"*"ask for the pin"* ]] || fail "--no-pin-file warns: '$stderr'"

# --- no pin file and no terminal: stops before the pin is tried
reset_state
rm -f "$user_pin_file"
stderr="$(sca security_key change_pin --new-pin-file "$HOME/new-pin.txt" user 2>&1 >/dev/null < /dev/null)"
assert_eq 1 "$?" "no pin file, no terminal exit code"
assert_eq 0 "$(calls)" "no pin file, no terminal: change-pin not run"
[[ "$stderr" == *"not a terminal"* ]] || fail "no pin file, no terminal: '$stderr'"
# no --new-pin-file and no terminal
stderr="$(sca security_key change_pin subca 2>&1 >/dev/null < /dev/null)"
assert_eq 1 "$?" "no new pin, no terminal exit code"
[[ "$stderr" == *"--new-pin-file"* ]] || fail "no new pin, no terminal: '$stderr'"

# --- arguments
reset_state
stderr="$(sca security_key change_pin subca user 2>&1 >/dev/null)"
assert_eq 1 "$?" "extra argument exit code"
[[ "$stderr" == *"unexpected argument 'user'"* ]] || fail "extra argument: '$stderr'"
stderr="$(sca security_key change_pin bogus 2>&1 >/dev/null)"
assert_eq 1 "$?" "invalid entity exit code"
[[ "$stderr" == *"security_key change_pin"* ]] || fail "invalid entity: '$stderr'"
echo "export service_security_key_type=pkcs11" >> "$HOME/.sca/config/sca.config"
stderr="$(sca security_key change_pin --new-pin-file "$HOME/new-pin.txt" service 2>&1 >/dev/null)"
assert_eq 1 "$?" "non-yubikey exit code"
[[ "$stderr" == *"'yubikey' only"* ]] || fail "non-yubikey: '$stderr'"
assert_eq 0 "$(calls)" "argument errors: change-pin not run"

test_done
