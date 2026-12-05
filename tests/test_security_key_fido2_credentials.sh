#!/bin/bash
# security_key fido2_credentials: list parses ykman 5's CSV (quoted fields,
# \r\n line ends, control characters stripped) and names the ~/.ssh file of an
# ssh: credential; delete resolves an ID prefix to exactly one credential and
# hands ykman the full ID with --force; ambiguous, unknown and non-hex prefixes,
# and no terminal without -f, delete nothing; no PIN set, a blocked PIN, one
# that needs an unplug, one try left and ykman 4 are refused before the PIN is
# read; and the PIN never reaches a command line, the log or the output.
#
# ykman is an executable shim first on PATH, not an exported function, so that
# its argv is what ps would show. it logs its argv to $HOME/device/argv.log and
# the lines the credentials commands read on stdin to $HOME/device/stdin.log.
# the key is the folder $HOME/device: pin (absent: none set), retries, format
# (4 or 5: whether 'credentials list' has --csv), creds.csv (what 'list --csv'
# prints), remaining ('Credential storage remaining' in fido info, absent: not
# printed), serials and list.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

# next to the built sca rather than in TMPDIR, which may be mounted noexec
shim_dir="$(mktemp -d "$(dirname "${SCA}")/test-fido2-credentials.XXXXXX")" || exit 2
test_cleanup+=("${shim_dir}")

cat > "${shim_dir}/ykman" <<'EOF'
#!/bin/bash
# the flag files in $HOME/device: power_cycle (3 wrong PINs in a row), list_garbage
# ('list --csv' prints no CSV), delete_fails
D="$HOME/device"
printf '%s\n' "$(printf '%q ' ykman "$@")" >> "$D/argv.log"
if [ "$*" = "list --serials" ]; then cat "$D/serials"; exit 0; fi
if [ "$*" = "list" ]; then cat "$D/list"; exit 0; fi
if [ "$*" = "--version" ]; then echo "YubiKey Manager (ykman) version: $(cat "$D/format").0.0"; exit 0; fi
if [ "$1" = --device ]; then
  grep -qxF -- "$2" "$D/serials" || { echo "Error: Failed to connect to YubiKey $2." >&2; exit 1; }
  shift 2
fi
retries=$(cat "$D/retries")
# check_pin - read the PIN from stdin, as ykman does when stdin is not a tty
check_pin() {
  IFS= read -r line || { echo "Error: end of input at a prompt" >&2; exit 1; }
  printf '%s\n' "$line" >> "$D/stdin.log"
  if [ -f "$D/power_cycle" ]; then
    echo "Error: PIN authentication is currently blocked. Remove and re-insert the YubiKey." >&2
    exit 1
  fi
  if [ "$line" != "$(cat "$D/pin")" ]; then
    echo $((retries - 1)) > "$D/retries"
    echo "Error: Wrong PIN." >&2
    exit 1
  fi
  echo 8 > "$D/retries"
}
case "$1 $2 $3" in
  "fido info " )
    echo "AAGUID:                       d7781e5d-e353-46aa-afe2-3ca49f13332a"
    if [ ! -f "$D/pin" ]; then echo "PIN:                          Not set"
    elif [ "$retries" = 0 ]; then echo "PIN:                          Blocked"
    else echo "PIN:                          $retries attempt(s) remaining"
    fi
    echo "Minimum PIN length:           4"
    [ -f "$D/pin" ] && [ -f "$D/power_cycle" ] && \
      echo "PIN is temporarily blocked. Remove and re-insert the YubiKey to unblock."
    echo "Always Require UV:            Off"
    [ -f "$D/remaining" ] && echo "Credential storage remaining: $(cat "$D/remaining")"
    exit 0
    ;;
  "fido credentials list" )
    shift 3
    if [ "$*" = "--help" ]; then
      echo "Usage: ykman fido credentials list [OPTIONS]"
      echo "Options:"
      echo "  -P, --pin TEXT  PIN code"
      [ "$(cat "$D/format")" = 5 ] && echo "  -c, --csv       output full credential information as CSV"
      echo "  -h, --help      Show this message and exit."
      exit 0
    fi
    [ "$*" = "--csv" ] || { echo "Error: unexpected options $*" >&2; exit 2; }
    check_pin
    if [ -f "$D/list_garbage" ]; then echo "Error: Some odd failure."; exit 0; fi
    cat "$D/creds.csv"
    exit 0
    ;;
  "fido credentials delete" )
    shift 3
    [ "$1" = "--force" ] || { echo "Error: no --force" >&2; exit 2; }
    check_pin
    [ -f "$D/delete_fails" ] && { echo "Error: Failed to delete credential." >&2; exit 1; }
    grep -q "^$2," "$D/creds.csv" || { echo "Error: No matches, nothing to be done." >&2; exit 1; }
    grep -v "^$2," "$D/creds.csv" > "$D/creds.new"
    mv "$D/creds.new" "$D/creds.csv"
    echo "Credential deleted."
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
pin="fido-pin-4711"
ssh_id=3f2a91c0aa11bb22cc33dd44ee55ff6600112233445566778899aabbccddeeff
gh_id=a71b0e44deadbeef00112233445566778899aabbccddeeff0011223344556677
# shares its first 9 characters with gh_id
other_id=a71b0e44dffffffff0112233445566778899aabbccddeeff0011223344556677

# the CSV ykman 5.6 prints: Python's csv writer, \r\n line ends, then the
# newline click.echo adds
csv() {
  printf '%s\r\n' "credential_id,rp_id,user_name,user_display_name,user_id" "$@"
  printf '\n'
}

# one ykman 5 key attached, a FIDO2 PIN set, an ssh:sca key and a passkey
reset_state() {
  rm -rf "$D" "$HOME/pins" "$HOME/.sca" "$HOME/.ssh"
  mkdir -p "$D" "$HOME/pins" "$HOME/.sca"
  echo 8 > "$D/retries"
  echo 5 > "$D/format"
  echo 100 > "$D/remaining"
  printf '%s' "$pin" > "$D/pin"
  echo $serial > "$D/serials"
  echo "YubiKey 5 NFC (5.7.4) [OTP+FIDO+CCID] Serial: $serial" > "$D/list"
  : > "$D/argv.log"
  : > "$D/stdin.log"
  csv "$ssh_id,ssh:sca,openssh,,6f70656e737368" \
    "$gh_id,github.com,me,Me Example,0102" > "$D/creds.csv"
  printf '%s\n' "$pin" > "$HOME/pins/pin"
}

# assert_no_pin_used WHAT - no credentials call ran, and no PIN was read
assert_no_pin_used() {
  grep -q 'credentials list --csv\|credentials delete' "$D/argv.log" && \
    fail "$1: a credentials call ran: $(cat "$D/argv.log")"
  [ -s "$D/stdin.log" ] && fail "$1: a PIN was sent to ykman"
  return 0
}

# assert_not_deleted WHAT - delete never ran, and both credentials are there
assert_not_deleted() {
  grep -q 'credentials delete' "$D/argv.log" && fail "$1: delete ran: $(cat "$D/argv.log")"
  if ! grep -q "^$ssh_id," "$D/creds.csv" || ! grep -q "^$gh_id," "$D/creds.csv"; then
    fail "$1: a credential is gone"
  fi
  return 0
}

# --- -h works without config
output="$(sca security_key fido2_credentials -h 2>&1)" || fail "fido2_credentials -h fails: $output"
[[ "$output" == *"--pin-file FILE"* ]] || fail "fido2_credentials -h prints no options: $output"
output="$(sca security_key fido2_credentials list -h 2>&1)" || fail "list -h fails: $output"
output="$(sca security_key fido2_credentials 2>&1)" && fail "no mode exits 0"
[[ "$output" == *"'list' and 'delete'"* ]] || fail "no mode message: $output"

# --- the parser, called directly: quoted fields, commas, doubled quotes, \r\n,
# control characters, a line break inside a field, a non-hex ID, columns found
# by name
eval "$(sed -n '/^security_key_fido2_credentials_parse() {/,/^}/p' "$SCA")"
us=$'\037'
parsed="$(security_key_fido2_credentials_parse "$(csv \
  "$ssh_id,ssh:sca,openssh,,6f70" \
  "${gh_id^^},github.com,\"Doe, \"\"J\"\"\",\"Line"$'\n'"two\",01" \
  "$other_id,evil.example,$(printf 'a\033[31mred\033[0m')x,$(printf 'tab\there'),02" \
  "zz-not-hex,bad.example,x,y,03")")"
assert_eq 0 "$?" "parse exit code"
expected="$ssh_id${us}ssh:sca${us}openssh${us}
$gh_id${us}github.com${us}Doe, \"J\"${us}Linetwo
$other_id${us}evil.example${us}a[31mred[0mx${us}tabhere"
assert_eq "$expected" "$parsed" "parsed CSV"
# the columns by name, not position
parsed="$(security_key_fido2_credentials_parse "$(printf '%s\r\n' "rp_id,user_id,credential_id,user_name" \
  "ssh:x,01,$ssh_id,bob")")"
assert_eq "$ssh_id${us}ssh:x${us}bob${us}" "$parsed" "columns in another order"
# a header only: no credentials, exit 0
parsed="$(security_key_fido2_credentials_parse "$(csv)")"
assert_eq "0:" "$?:$parsed" "a header only"
# no header: exit 1
security_key_fido2_credentials_parse "Error: something" >/dev/null && fail "no header exits 0"

# --- list: the heading, one line per credential, the ssh file, the room left
reset_state
mkdir -p "$HOME/.ssh"
: > "$HOME/.ssh/id_ed25519_sk_rk_sca"
output="$(sca security_key fido2_credentials list --pin-file "$HOME/pins/pin" 2>&1)"
assert_eq 0 "$?" "list exit code: $output"
[[ "$output" == *"2 passkey(s) and resident SSH key(s) on the YubiKey $serial:"* ]] || \
  fail "list heading: $output"
grep -qE "^  3f2a91c0  ssh:sca +openssh$" <<< "$output" || fail "ssh:sca line: $output"
grep -qE "^  a71b0e44  github.com +me \(Me Example\)$" <<< "$output" || fail "passkey line: $output"
[[ "$output" == *"key file: $HOME/.ssh/id_ed25519_sk_rk_sca (matched by name)"* ]] || \
  fail "the ssh key file is not named: $output"
[[ "$output" == *"room for 100 more on the key."* ]] || fail "room left: $output"
[[ "$output" == *"sca security_key fido2_credentials delete --device $serial ID"* ]] || \
  fail "no delete hint: $output"
grep -qx "ykman --device $serial fido credentials list --csv " "$D/argv.log" || \
  fail "list is not run with --device and --csv only: $(cat "$D/argv.log")"
assert_eq "$pin" "$(cat "$D/stdin.log")" "ykman's stdin for list"
[ ! -e "$HOME/.sca/config/sca.config" ] || fail "list creates a sca config"

# the ecdsa name, a bare ssh:, no file, and no remaining line
reset_state
mkdir -p "$HOME/.ssh"
: > "$HOME/.ssh/id_ecdsa_sk_rk"
: > "$HOME/.ssh/id_ecdsa_sk_rk_work"
rm "$D/remaining"
csv "$ssh_id,ssh:,openssh,,01" "$gh_id,ssh:work,openssh,,02" "$other_id,ssh:gone,openssh,,03" > "$D/creds.csv"
output="$(sca security_key fido2_credentials list --pin-file "$HOME/pins/pin" 2>&1)"
assert_eq 0 "$?" "list ssh files exit code: $output"
[[ "$output" == *"key file: $HOME/.ssh/id_ecdsa_sk_rk (matched by name)"* ]] || \
  fail "bare ssh: file: $output"
[[ "$output" == *"key file: $HOME/.ssh/id_ecdsa_sk_rk_work (matched by name)"* ]] || \
  fail "ssh:work file: $output"
assert_eq 2 "$(grep -c "key file:" <<< "$output")" "key files named: $output"
[[ "$output" == *"room for"* ]] && fail "a room line without ykman reporting it: $output"
# the short IDs: a71b0e44d is shared, so they grow to 10 characters
grep -qE "^  a71b0e44de  ssh:work" <<< "$output" || fail "short ID of gh_id: $output"
grep -qE "^  a71b0e44df  ssh:gone" <<< "$output" || fail "short ID of other_id: $output"

# an RP ID with a path in it never names a file
reset_state
# the file the path would name, if it were built
mkdir -p "$HOME/.ssh/id_ed25519_sk_rk_.."
: > "$HOME/.ssh/id_ed25519_sk_rk_../x"
csv "$ssh_id,ssh:../x,openssh,,01" > "$D/creds.csv"
output="$(sca security_key fido2_credentials list --pin-file "$HOME/pins/pin" 2>&1)"
assert_eq 0 "$?" "list ssh:../x exit code: $output"
[[ "$output" == *"key file:"* ]] && fail "ssh:../x names a file: $output"
grep -qE "^  3f2a91c0  ssh:\.\./x +openssh$" <<< "$output" || fail "ssh:../x line: $output"

# terminal escapes in a name are stripped
reset_state
csv "$gh_id,evil.example,$(printf 'a\033]0;pwned\007b'),$(printf 'c\033[2Jd'),01" > "$D/creds.csv"
output="$(sca security_key fido2_credentials list --pin-file "$HOME/pins/pin" 2>&1)"
assert_eq 0 "$?" "list escapes exit code: $output"
[[ "$output" == *$'\033'* || "$output" == *$'\007'* ]] && fail "a control character is printed: $(printf '%q' "$output")"
[[ "$output" == *"a]0;pwnedb (c[2Jd)"* ]] || fail "the stripped name: $output"

# no credentials
reset_state
csv > "$D/creds.csv"
output="$(sca security_key fido2_credentials list --pin-file "$HOME/pins/pin" 2>&1)"
assert_eq 0 "$?" "list with none exit code: $output"
[[ "$output" == *"no passkeys or resident SSH keys on the YubiKey $serial."* ]] || \
  fail "no credentials message: $output"

# no CSV from ykman: an error, not an empty list
reset_state
: > "$D/list_garbage"
output="$(sca security_key fido2_credentials list --pin-file "$HOME/pins/pin" 2>&1)" && \
  fail "no CSV exits 0"
[[ "$output" == *"printed no credential list: Error: Some odd failure."* ]] || fail "no CSV message: $output"
[[ "$output" == *"no passkeys"* ]] && fail "no CSV prints an empty list: $output"

# --- delete: a unique prefix, in upper case, with ykman's trailing ...
reset_state
mkdir -p "$HOME/.ssh"
: > "$HOME/.ssh/id_ed25519_sk_rk_sca"
output="$(sca security_key fido2_credentials delete --pin-file "$HOME/pins/pin" -f 3F2A91C0... 2>&1)"
assert_eq 0 "$?" "delete exit code: $output"
grep -qx "ykman --device $serial fido credentials delete --force $ssh_id " "$D/argv.log" || \
  fail "delete is not run with --force and the full ID: $(cat "$D/argv.log")"
grep -q "^$ssh_id," "$D/creds.csv" && fail "the ssh credential is still there"
grep -q "^$gh_id," "$D/creds.csv" || fail "the passkey is gone too"
assert_eq "$pin
$pin" "$(cat "$D/stdin.log")" "ykman's stdin for list and delete"
[[ "$output" == *"resident SSH key"*"$HOME/.ssh/id_ed25519_sk_rk_sca (matched by name)"*"authorized_keys"* ]] || \
  fail "no ssh warning: $output"
[[ "$output" == *"deleted the credential 3f2a91c0 (ssh:sca) from the YubiKey $serial."* ]] || \
  fail "delete message: $output"
[ -f "$HOME/.ssh/id_ed25519_sk_rk_sca" ] || fail "delete removed the ssh key file"

# a passkey: the website warning
reset_state
output="$(sca security_key fido2_credentials delete --pin-file "$HOME/pins/pin" --force a71b 2>&1)"
assert_eq 0 "$?" "delete passkey exit code: $output"
[[ "$output" == *"passkey"*"logging in to github.com with it stops working"* ]] || \
  fail "no passkey warning: $output"
grep -q "^$gh_id," "$D/creds.csv" && fail "the passkey is still there"

# --- delete refusals: delete never runs
reset_state
csv "$ssh_id,ssh:sca,openssh,,01" "$gh_id,github.com,me,,02" "$other_id,gitlab.com,me,,03" > "$D/creds.csv"
output="$(sca security_key fido2_credentials delete --pin-file "$HOME/pins/pin" -f a71b0e44 2>&1)" && \
  fail "an ambiguous prefix exits 0"
[[ "$output" == *"2 credentials on the YubiKey $serial start with 'a71b0e44'"*"$gh_id  github.com"*"$other_id  gitlab.com"*"nothing was deleted"* ]] || \
  fail "ambiguous prefix message: $output"
grep -q 'credentials delete' "$D/argv.log" && fail "ambiguous: delete ran"
reset_state
output="$(sca security_key fido2_credentials delete --pin-file "$HOME/pins/pin" -f 0000 2>&1)" && \
  fail "an unknown prefix exits 0"
[[ "$output" == *"no credential ID on the YubiKey $serial starts with '0000'"*"nothing was deleted"* ]] || \
  fail "unknown prefix message: $output"
assert_not_deleted "an unknown prefix"
for bad in "ssh:sca" "3f2a-91" ".*" "" "..."; do
  reset_state
  output="$(sca security_key fido2_credentials delete --pin-file "$HOME/pins/pin" -f "$bad" 2>&1)" && \
    fail "prefix '$bad' exits 0"
  [[ "$output" == *"is not a credential ID"*"nothing was deleted"* ]] || fail "prefix '$bad' message: $output"
  assert_no_pin_used "prefix '$bad'"
done
reset_state
output="$(sca security_key fido2_credentials delete --pin-file "$HOME/pins/pin" 2>&1)" && \
  fail "no prefix exits 0"
[[ "$output" == *"the credential ID to delete is missing"* ]] || fail "no prefix message: $output"
assert_fails sca security_key fido2_credentials delete --pin-file "$HOME/pins/pin" -f 3f2a 3f2b
assert_fails sca security_key fido2_credentials list --pin-file "$HOME/pins/pin" extra
assert_fails sca security_key fido2_credentials list --no-such-option
assert_no_pin_used "bad arguments"
# no terminal and no -f: refused before the PIN is read
reset_state
output="$(sca security_key fido2_credentials delete --pin-file "$HOME/pins/pin" 3f2a < /dev/null 2>&1)" && \
  fail "no terminal without -f exits 0"
[[ "$output" == *"stdin is not a terminal"*"nothing was deleted; rerun with -f"* ]] || \
  fail "no terminal message: $output"
assert_no_pin_used "no terminal without -f"
assert_not_deleted "no terminal without -f"
# a failing delete
reset_state
: > "$D/delete_fails"
output="$(sca security_key fido2_credentials delete --pin-file "$HOME/pins/pin" -f 3f2a 2>&1)" && \
  fail "a failing delete exits 0"
[[ "$output" == *"ykman could not delete the FIDO2 credentials of the YubiKey $serial: Failed to delete credential."* ]] || \
  fail "failing delete message: $output"

# --- at a terminal: asks, and only y deletes. script(1) provides the terminal
if command -v script >/dev/null 2>&1; then
  reset_state
  printf '%s\n' n | script -qec "bash '${SCA}' security_key fido2_credentials delete \
    --pin-file '$HOME/pins/pin' 3f2a" /dev/null > "$HOME/tty.out" 2>&1
  grep -q "delete it? \[y/N\]" "$HOME/tty.out" || fail "no question at the terminal: $(cat "$HOME/tty.out")"
  grep -q "not confirmed. nothing was deleted" "$HOME/tty.out" || fail "n at the terminal: $(cat "$HOME/tty.out")"
  assert_not_deleted "n at the terminal"
  reset_state
  printf '%s\n' y | script -qec "bash '${SCA}' security_key fido2_credentials delete \
    --pin-file '$HOME/pins/pin' 3f2a" /dev/null > "$HOME/tty.out" 2>&1
  grep -q "^$ssh_id," "$D/creds.csv" && fail "y at the terminal: not deleted: $(cat "$HOME/tty.out")"
fi

# --- refused before the PIN is read: no PIN set, blocked, unplug needed, one
# try left, ykman 4
check_refused() {
  local what="$1" expected="$2" mode output
  for mode in list delete; do
    local args=(--pin-file "$HOME/pins/pin")
    [ $mode = delete ] && args+=(-f 3f2a)
    output="$(sca security_key fido2_credentials $mode "${args[@]}" 2>&1)" && fail "$what ($mode) exits 0"
    [[ "$output" == *"$expected"*"nothing was changed"* ]] || fail "$what ($mode) message: $output"
    assert_no_pin_used "$what ($mode)"
  done
}
reset_state
rm "$D/pin"
check_refused "no PIN set" "set one with sca security_key fido2_init --device $serial"
reset_state
echo 0 > "$D/retries"
check_refused "a blocked PIN" "is blocked (no tries left). only 'sca security_key fido2_reset'"
reset_state
: > "$D/power_cycle"
check_refused "3 wrong in a row" "unplug it, plug it back in"
reset_state
echo 1 > "$D/retries"
check_refused "one try left" "1 try left"
assert_eq 1 "$(cat "$D/retries")" "retries after refusing with one try left"
reset_state
echo 4 > "$D/format"
check_refused "ykman 4" "needs ykman 5 or newer"
# a PIN file that can't be read, and a 3-character PIN
reset_state
output="$(sca security_key fido2_credentials list --pin-file "$HOME/pins/none" 2>&1)" && fail "a missing PIN file exits 0"
[[ "$output" == *"can't read the FIDO2 PIN"* ]] || fail "missing PIN file message: $output"
printf '%s\n' 123 > "$HOME/pins/short"
output="$(sca security_key fido2_credentials list --pin-file "$HOME/pins/short" 2>&1)" && fail "a short PIN exits 0"
[[ "$output" == *"at least 4 characters"* ]] || fail "short PIN message: $output"
output="$(sca security_key fido2_credentials list < /dev/null 2>&1)" && fail "no PIN file and no terminal exits 0"
[[ "$output" == *"stdin is not a terminal"* ]] || fail "no PIN file and no terminal message: $output"
assert_no_pin_used "bad PINs"

# --- a wrong PIN: the tries left
reset_state
printf '%s\n' "wrong-pin-1234" > "$HOME/pins/wrong"
output="$(sca security_key fido2_credentials list --pin-file "$HOME/pins/wrong" 2>&1)" && fail "a wrong PIN exits 0"
[[ "$output" == *"the YubiKey rejected the FIDO2 PIN (7 tries left). nothing was changed."* ]] || \
  fail "wrong PIN message: $output"
output="$(sca security_key fido2_credentials delete --pin-file "$HOME/pins/wrong" -f 3f2a 2>&1)" && \
  fail "a wrong PIN on delete exits 0"
[[ "$output" == *"rejected the FIDO2 PIN (6 tries left)"* ]] || fail "wrong PIN on delete message: $output"
assert_not_deleted "a wrong PIN"

# --- the key: two without --device, --device not attached
reset_state
printf '%s\n' $serial 11111111 > "$D/serials"
output="$(sca security_key fido2_credentials list --pin-file "$HOME/pins/pin" 2>&1)" && fail "two keys exit 0"
[[ "$output" == *"more than one"*"--device"* ]] || fail "two keys message: $output"
output="$(sca security_key fido2_credentials list --device 99999999 --pin-file "$HOME/pins/pin" 2>&1)" && \
  fail "--device not attached exits 0"
[[ "$output" == *"no security key with serial '99999999'"* ]] || fail "--device not attached message: $output"
assert_no_pin_used "the key"
sca security_key fido2_credentials list --device 11111111 --pin-file "$HOME/pins/pin" >/dev/null 2>&1 || \
  fail "--device with two keys"
grep -q "^ykman --device 11111111 fido credentials list --csv" "$D/argv.log" || \
  fail "--device is not passed to list: $(cat "$D/argv.log")"

# a key with no serial: no --device anywhere
reset_state
: > "$D/serials"
echo "Security Key NFC by Yubico (5.4.3) [FIDO]" > "$D/list"
output="$(sca security_key fido2_credentials list --pin-file "$HOME/pins/pin" 2>&1)"
assert_eq 0 "$?" "a key with no serial: $output"
[[ "$output" == *"on the YubiKey:"* ]] || fail "no serial heading: $output"
[[ "$output" == *"delete one with: sca security_key fido2_credentials delete ID"* ]] || \
  fail "no serial delete hint: $output"
grep -q -- "--device" "$D/argv.log" && fail "--device without a serial: $(cat "$D/argv.log")"

# --- a missing ykman names sca install --fido2
reset_state
noykman_path="$HOME/bin-noykman"
mkdir -p "$noykman_path"
for tool in bash cat getopt grep awk sed wc tr mkdir rm; do
  ln -s "$(command -v "$tool")" "$noykman_path/$tool"
done
output="$(PATH="$noykman_path" sca security_key fido2_credentials list --pin-file "$HOME/pins/pin" 2>&1)" && \
  fail "list exits 0 without ykman"
[[ "$output" == *"ykman not found"*"sca install --fido2"* ]] || fail "missing ykman message: $output"
assert_eq "" "$(cat "$D/argv.log")" "calls without ykman"

# --- no PIN in any argv, in the -d log or the output
reset_state
printf '%s\n' "wrong-pin-1234" > "$HOME/pins/wrong"
outputs="$(sca -d security_key fido2_credentials list --pin-file "$HOME/pins/pin" 2>&1)"
outputs+="$(sca -d security_key fido2_credentials delete --pin-file "$HOME/pins/pin" -f a71b 2>&1)"
outputs+="$(sca -d security_key fido2_credentials list --pin-file "$HOME/pins/wrong" 2>&1)"
[ -s "$HOME/.sca/log" ] || fail "-d run wrote no log"
for p in "$pin" wrong-pin-1234; do
  grep -qF -- "$p" "$D/stdin.log" || fail "the shim never got '$p', so the check below proves nothing"
  grep -F -- "$p" "$D/argv.log" && fail "PIN '$p' on a command line"
  grep -F -- "$p" "$HOME/.sca/log" && fail "PIN '$p' in the log"
  [[ "$outputs" == *"$p"* ]] && fail "PIN '$p' in the output"
done
grep -E -- ' (-P|--pin)( |=|$)' "$D/argv.log" && fail "-P or --pin on a ykman command line"

test_done
