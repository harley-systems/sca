#!/bin/bash
# security_key fido2_reset: resets the FIDO2 application only of the selected
# key and only once confirmed (the serial typed at a terminal, --yes without
# one), refuses with more than one YubiKey attached, shows what will be lost
# (ykman fido info, the ~/.ssh/id_*_sk* key files) and what is not touched,
# reports a failed ykman fido reset with its last line, and prints the next
# steps: fido2_init, fido2_ssh create, fido2_git and the passkeys.
#
# ykman is an executable shim first on PATH that logs its argv to
# $HOME/device/argv.log. $HOME/device/serials is what list --serials prints,
# $HOME/device/list what list prints, $HOME/device/info what fido info prints.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

# next to the built sca rather than in TMPDIR, which may be mounted noexec
shim_dir="$(mktemp -d "$(dirname "${SCA}")/test-fido2-reset.XXXXXX")" || exit 2
test_cleanup+=("${shim_dir}")

cat > "${shim_dir}/ykman" <<'EOF'
#!/bin/bash
# fido reset --force prints ykman 5's prompts and succeeds, or fails when
# YKMAN_FAIL=reset. fido info fails when $HOME/device/info is missing
D="$HOME/device"
printf '%s\n' "$(printf '%q ' ykman "$@")" >> "$D/argv.log"
case "$*" in
  "list --serials" ) cat "$D/serials"; exit 0 ;;
  "list" ) cat "$D/list"; exit 0 ;;
esac
[ "$1" = --device ] && shift 2
case "$*" in
  "fido info" )
    [ -f "$D/info" ] || { echo "Error: Failed to open FIDO connection" >&2; exit 1; }
    cat "$D/info" ;;
  "fido reset --force" )
    echo "Remove and re-insert your YubiKey to perform the reset..."
    if [ "${YKMAN_FAIL:-}" = reset ]; then
      echo "Error: Reset failed. The reset command must be triggered within 5 seconds after the YubiKey is inserted." >&2
      echo "" >&2
      exit 1
    fi
    echo "Touch your YubiKey..."
    echo "FIDO application data reset."
    ;;
  * ) echo "Error: unexpected ykman call" >&2; exit 2 ;;
esac
EOF
chmod +x "${shim_dir}"/*

PATH="${shim_dir}:${PATH}"
# if bash skipped the shim (noexec mount), every check below would pass unseen
if [ "$(command -v ykman)" != "${shim_dir}/ykman" ]; then
  echo "error: can't run the ykman shim in ${shim_dir} (noexec?)" >&2
  exit 2
fi

D="$HOME/device"
serial=38263298
other=11111111
config_file="$HOME/.sca/config/sca.config"

# one key attached, with a FIDO2 PIN set, and no ~/.ssh
reset_state() {
  rm -rf "$D" "$HOME/.ssh"
  mkdir -p "$D"
  echo $serial > "$D/serials"
  echo "YubiKey 5 NFC (5.7.4) [OTP+FIDO+CCID] Serial: $serial" > "$D/list"
  printf 'AAGUID:             a25342c0-3cdc-4414-8e46-f4807fca511c\nPIN:                8 attempt(s) remaining\nMinimum PIN length: 4\n' > "$D/info"
  : > "$D/argv.log"
  unset YKMAN_FAIL
}
reset_calls() {
  grep -c 'fido reset' "$D/argv.log"
}

# --- -h works without config
output="$(sca security_key fido2_reset -h 2>&1)" || fail "fido2_reset -h fails: $output"
[[ "$output" == *"--yes"*"--device SERIAL"* ]] || fail "fido2_reset -h prints no options: $output"

# --- without a terminal and without --yes: refused, nothing reset; what is
# lost and what is not touched are shown first
reset_state
output="$(sca security_key fido2_reset < /dev/null 2>&1)" && fail "no --yes exits 0"
[[ "$output" == *"nothing was changed; rerun with --yes"* ]] || fail "no --yes message: $output"
[[ "$output" == *"FIDO2 application of the YubiKey $serial"*"every passkey"*"resident and non-resident FIDO2 SSH key"*"FIDO2"*"PIN"* ]] || \
  fail "no --yes: does not say what is deleted: $output"
[[ "$output" == *"  PIN:                8 attempt(s) remaining"* ]] || \
  fail "no --yes: ykman fido info is not shown: $output"
[[ "$output" == *"possibly made on it"*"  none found"* ]] || fail "no --yes: no ssh key listing: $output"
[[ "$output" == *"PIV application"*"OpenPGP and OTP are not"*"touched"*"'ykman piv reset'"* ]] || \
  fail "no --yes: does not say what is not touched: $output"
assert_eq 0 "$(reset_calls)" "no --yes: fido reset calls"
[[ "$output" == *"touch it"* ]] && fail "no --yes: the re-plug instructions are shown: $output"
[ ! -e "$config_file" ] || fail "fido2_reset creates a sca config"

# --- with --yes: one reset of the selected key, ykman's prompts shown, the
# next steps, and nothing but list, fido info and fido reset sent to ykman
reset_state
output="$(sca security_key fido2_reset --yes < /dev/null 2>&1)"
assert_eq 0 "$?" "--yes exit code: $output"
assert_eq 1 "$(reset_calls)" "--yes: fido reset calls"
assert_eq "ykman --device $serial fido reset --force " "$(grep 'fido reset' "$D/argv.log")" \
  "--yes: the reset names the serial"
grep '^ykman ' "$D/argv.log" | grep -v -e '^ykman list --serials $' -e '^ykman list $' \
    -e "^ykman --device $serial fido info \$" -e "^ykman --device $serial fido reset --force \$" && \
  fail "--yes: unexpected ykman calls"
[[ "$output" == *"unplug the key and plug it back in"*"touch it while it blinks"*"Remove and re-insert your YubiKey"*"Touch your YubiKey"* ]] || \
  fail "--yes: the re-plug instructions or ykman's prompts are not shown: $output"
[[ "$output" == *"FIDO2 application of the YubiKey $serial is reset"* ]] || fail "--yes does not say so: $output"
[[ "$output" == *"next:"*"sca security_key fido2_init --device $serial"*"sca security_key fido2_ssh create"*"public key on the servers"*"sca security_key fido2_git"*"passkey"* ]] || \
  fail "--yes: next steps: $output"
[ ! -e "$config_file" ] || fail "fido2_reset creates a sca config"

# --- stderr to a file: ykman's prompts don't overwrite the warning
reset_state
sca security_key fido2_reset --yes < /dev/null > /dev/null 2> "$HOME/err.out"
[[ "$(cat "$HOME/err.out")" == *"this resets the FIDO2 application"*"Remove and re-insert"*"Touch your YubiKey"* ]] || \
  fail "stderr to a file: $(cat "$HOME/err.out")"

# --- the FIDO2 SSH key files are listed, without the .pub files
reset_state
mkdir -p "$HOME/.ssh"
touch "$HOME/.ssh/id_ed25519_sk" "$HOME/.ssh/id_ed25519_sk.pub" \
  "$HOME/.ssh/id_ed25519_sk_rk_sca-hwtest" "$HOME/.ssh/id_ed25519_sk_rk_sca-hwtest.pub" \
  "$HOME/.ssh/id_ed25519" "$HOME/.ssh/id_ed25519.pub"
output="$(sca security_key fido2_reset < /dev/null 2>&1)" && fail "ssh files: no --yes exits 0"
[[ "$output" == *"  $HOME/.ssh/id_ed25519_sk"$'\n'"  $HOME/.ssh/id_ed25519_sk_rk_sca-hwtest"$'\n'* ]] || \
  fail "ssh files: not listed: $output"
[[ "$output" == *".pub"* ]] && fail "ssh files: a .pub file is listed: $output"
[[ "$output" == *"$HOME/.ssh/id_ed25519"$'\n'* ]] && fail "ssh files: a non-FIDO2 key is listed: $output"
[[ "$output" == *"none found"* ]] && fail "ssh files: says none found: $output"

# --- ykman fido info fails: shown, and the reset goes on
reset_state
rm "$D/info"
output="$(sca security_key fido2_reset --yes < /dev/null 2>&1)"
assert_eq 0 "$?" "no info exit code: $output"
[[ "$output" == *"could not read the FIDO2 state"*"Failed to open FIDO connection"* ]] || \
  fail "no info: not said: $output"
assert_eq 1 "$(reset_calls)" "no info: fido reset calls"

# --- the reset fails (the key not re-plugged or touched in time): non-zero,
# with ykman's last line, and no next steps
reset_state
export YKMAN_FAIL=reset
output="$(sca security_key fido2_reset --yes < /dev/null 2>&1)" && fail "failed reset exits 0"
[[ "$output" == *"ykman could not reset the FIDO2 application of the YubiKey $serial: Reset failed. The reset command must be triggered within 5 seconds after the YubiKey is inserted. nothing was changed."* ]] || \
  fail "failed reset message: $output"
[[ "$output" == *"next:"* ]] && fail "failed reset prints next steps: $output"
unset YKMAN_FAIL

# --- two keys and no --device: refused with the serials; an unknown --device
# is refused; with --device, ykman's one-key rule refuses before asking
reset_state
printf '%s\n' $serial $other > "$D/serials"
printf 'YubiKey 5 NFC (5.7.4) [OTP+FIDO+CCID] Serial: %s\n' $serial $other > "$D/list"
output="$(sca security_key fido2_reset --yes < /dev/null 2>&1)" && fail "two keys exits 0"
[[ "$output" == *"more than one security key"*"$serial, $other"*"--device SERIAL"*"nothing was changed"* ]] || \
  fail "two keys message: $output"
[[ "$output" == *"security_key_fido2_reset:"* ]] || fail "two keys: not named after fido2_reset: $output"
output="$(sca security_key fido2_reset --yes --device 99999999 < /dev/null 2>&1)" && \
  fail "unknown --device exits 0"
[[ "$output" == *"no security key with serial '99999999'"*"nothing was changed"* ]] || \
  fail "unknown --device message: $output"
output="$(sca security_key fido2_reset --yes --device $other < /dev/null 2>&1)" && \
  fail "two keys with --device exits 0"
[[ "$output" == *"2 YubiKeys are attached (serials: $serial, $other)"*"only with one YubiKey connected"*"unplug the other"*"nothing was changed"* ]] || \
  fail "two keys with --device message: $output"
[[ "$output" == *"every passkey"* ]] && fail "two keys with --device: asks before refusing: $output"
assert_eq 0 "$(reset_calls)" "two keys: fido reset calls"

# --- a key with a serial and one without: refused too
reset_state
printf 'YubiKey 5 NFC (5.7.4) [OTP+FIDO+CCID] Serial: %s\nSecurity Key NFC by Yubico (5.4.3) [FIDO]\n' $serial > "$D/list"
output="$(sca security_key fido2_reset --yes < /dev/null 2>&1)" && fail "a key without serial too exits 0"
[[ "$output" == *"2 YubiKeys are attached (serials: $serial)"*"nothing was changed"* ]] || \
  fail "a key without serial too: message: $output"
assert_eq 0 "$(reset_calls)" "a key without serial too: fido reset calls"

# --- --device picks the key it names
reset_state
output="$(sca security_key fido2_reset --yes --device $serial < /dev/null 2>&1)"
assert_eq 0 "$?" "--device exit code: $output"
grep '^ykman --device' "$D/argv.log" | grep -qv -- "--device $serial " && \
  fail "--device: a ykman call names another key: $(cat "$D/argv.log")"

# --- the only key, without a serial: ykman without --device
reset_state
: > "$D/serials"
echo "Security Key NFC by Yubico (5.4.3) [FIDO]" > "$D/list"
output="$(sca security_key fido2_reset --yes < /dev/null 2>&1)"
assert_eq 0 "$?" "no serial exit code: $output"
assert_eq "ykman fido reset --force " "$(grep 'fido reset' "$D/argv.log")" "no serial: the reset"
[[ "$output" == *"FIDO2 application of the YubiKey: it deletes"* ]] || fail "no serial: warning: $output"
[[ "$output" == *"sca security_key fido2_init"$'\n'* ]] || fail "no serial: fido2_init step: $output"
[[ "$output" == *"--device"* ]] && fail "no serial: a step names --device: $output"

# --- an argument is refused; without ykman, sca install --fido2 is named
reset_state
output="$(sca security_key fido2_reset --yes subca < /dev/null 2>&1)" && fail "argument exits 0"
[[ "$output" == *"unexpected argument 'subca'"* ]] || fail "argument message: $output"
assert_eq 0 "$(reset_calls)" "argument: fido reset calls"
if ! PATH="${PATH#"${shim_dir}:"}" command -v ykman >/dev/null 2>&1; then
  output="$(PATH="${PATH#"${shim_dir}:"}" bash "${SCA}" security_key fido2_reset --yes < /dev/null 2>&1)" && \
    fail "no ykman exits 0"
  [[ "$output" == *"ykman not found"*"sca install --fido2"* ]] || fail "no ykman message: $output"
fi

# --- at a terminal the serial must be typed, --yes or not ('reset' for a key
# without a serial). script(1) provides the terminal
if command -v script >/dev/null 2>&1; then
  reset_state
  printf '%s\n' 12345 | script -qec "bash '${SCA}' security_key fido2_reset --yes" \
    /dev/null > "$HOME/tty.out" 2>&1
  [[ "$(cat "$HOME/tty.out")" == *"type the serial ($serial)"*"the serial ($serial) was not typed. nothing was changed."* ]] || \
    fail "terminal, wrong serial: $(cat "$HOME/tty.out")"
  assert_eq 0 "$(reset_calls)" "terminal, wrong serial: fido reset calls"
  reset_state
  printf '%s\n' $serial | script -qec "bash '${SCA}' security_key fido2_reset" \
    /dev/null > "$HOME/tty.out" 2>&1
  [[ "$(cat "$HOME/tty.out")" == *"is reset"* ]] || fail "terminal, right serial: $(cat "$HOME/tty.out")"
  assert_eq 1 "$(reset_calls)" "terminal, right serial: fido reset calls"
  reset_state
  : > "$D/serials"
  echo "Security Key NFC by Yubico (5.4.3) [FIDO]" > "$D/list"
  printf '%s\n' yes | script -qec "bash '${SCA}' security_key fido2_reset --yes" \
    /dev/null > "$HOME/tty.out" 2>&1
  [[ "$(cat "$HOME/tty.out")" == *"type 'reset'"*"'reset' was not typed. nothing was changed."* ]] || \
    fail "terminal, no serial, wrong word: $(cat "$HOME/tty.out")"
  assert_eq 0 "$(reset_calls)" "terminal, no serial, wrong word: fido reset calls"
  printf '%s\n' reset | script -qec "bash '${SCA}' security_key fido2_reset" \
    /dev/null > "$HOME/tty.out" 2>&1
  assert_eq 1 "$(reset_calls)" "terminal, no serial, reset typed: fido reset calls"
else
  echo "  skip: script(1) not found, the terminal confirmation is not tested" >&2
fi

test_done
