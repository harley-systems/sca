#!/bin/bash
# security_key openpgp_reset: resets the OpenPGP applet only of the selected
# key and only once confirmed (the serial typed at a terminal, --yes without
# one), touches nothing else, and prints the next steps: openpgp_init, to_card
# --from-backup with the backup folder found under ~/.sca/keys/openpgp (or the
# "keys generated on the card are lost" note), use_card, and touch for the
# touch policies that were set.
#
# gpg, gpgconf, gpg-connect-agent and ykman are executable shims first on PATH,
# as in tests/test_security_key_openpgp_unblock_pin.sh. each one logs its argv
# to $HOME/device/argv.log. the card is $HOME/device: fpr holds gpg's "fpr:"
# fields (sig:enc:aut), info what ykman openpgp info prints.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

# next to the built sca rather than in TMPDIR, which may be mounted noexec
shim_dir="$(mktemp -d "$(dirname "${SCA}")/test-openpgp-reset.XXXXXX")" || exit 2
test_cleanup+=("${shim_dir}")

cat > "${shim_dir}/gpg" <<'EOF'
#!/bin/bash
# --card-status prints the card, unless GPG_NO_CARD is set. --show-keys prints
# the file given, which the tests fill with gpg's colon listing
D="$HOME/device"
printf '%s\n' "$(printf '%q ' gpg "$@")" >> "$D/argv.log"
case " $* " in
  *" --card-status "* )
    [ -n "${GPG_NO_CARD:-}" ] && { echo "gpg: selecting card failed" >&2; exit 2; }
    printf 'Reader:Yubico YubiKey OTP FIDO CCID 00 00:AID:D2760001240103040006%08d0000:openpgp-card:\n' "$(cat "$D/serials" | head -n 1)"
    printf 'version:0304:\nvendor:0006:Yubico:\nserial:%08d:\n' "$(cat "$D/serials" | head -n 1)"
    printf 'pinretry:3:0:3:\n'
    printf 'fpr:%s:\n' "$(cat "$D/fpr")"
    ;;
  *" --show-keys "* )
    for last; do :; done
    cat "$last"
    ;;
  * ) exit 2 ;;
esac
EOF

cat > "${shim_dir}/ykman" <<'EOF'
#!/bin/bash
# list --serials prints $HOME/device/serials. openpgp info prints
# $HOME/device/info. openpgp reset --force empties the card, or fails when
# YKMAN_FAIL=reset
D="$HOME/device"
printf '%s\n' "$(printf '%q ' ykman "$@")" >> "$D/argv.log"
if [ "$*" = "list --serials" ]; then
  cat "$D/serials"
  exit 0
fi
[ "$1" = --device ] || { echo "Error: no --device" >&2; exit 2; }
case "$3 $4 $5" in
  "openpgp info " )
    cat "$D/info" ;;
  "openpgp reset --force" )
    if [ "${YKMAN_FAIL:-}" = reset ]; then
      echo "Error: Failed to connect to the YubiKey" >&2
      exit 1
    fi
    echo "::" > "$D/fpr"
    echo "Success! All data has been cleared and default PINs are set." >&2
    ;;
  * ) echo "Error: unexpected ykman call" >&2; exit 2 ;;
esac
EOF

cat > "${shim_dir}/gpgconf" <<'EOF'
#!/bin/bash
D="$HOME/device"
printf '%s\n' "$(printf '%q ' gpgconf "$@")" >> "$D/argv.log"
exit 0
EOF

cat > "${shim_dir}/gpg-connect-agent" <<'EOF'
#!/bin/bash
D="$HOME/device"
printf '%s\n' "$(printf '%q ' gpg-connect-agent "$@")" >> "$D/argv.log"
exit 0
EOF
chmod +x "${shim_dir}"/*

PATH="${shim_dir}:${PATH}"
# if bash skipped the shims (noexec mount), every check below would pass unseen
if [ "$(command -v gpg)" != "${shim_dir}/gpg" ]; then
  echo "error: can't run the gpg shim in ${shim_dir} (noexec?)" >&2
  exit 2
fi

D="$HOME/device"
serial=38263298
other=11111111
primary=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
sig=1111111111111111111111111111111111111111
enc=2222222222222222222222222222222222222222
aut=3333333333333333333333333333333333333333
backup_root="$HOME/.sca/keys/openpgp"

# ykman 5.6 openpgp info, with the given touch policy on the signature key
info() {
  cat <<EOF
OpenPGP version:            3.4
Application version:        5.7.4
PIN tries remaining:        3
Reset code tries remaining: 0
Admin PIN tries remaining:  3
Require PIN for signature:  Once
KDF enabled:                False
Signature key:
  Fingerprint:  $sig
  Touch policy: $1
Decryption key:
  Fingerprint:  $enc
  Touch policy: Off
Authentication key:
  Fingerprint:  $aut
  Touch policy: Off
EOF
}

# one key attached, holding the three subkeys, no backup
reset_state() {
  rm -rf "$D" "$HOME/.sca"
  mkdir -p "$D"
  echo $serial > "$D/serials"
  echo "$sig:$enc:$aut" > "$D/fpr"
  info Off > "$D/info"
  : > "$D/argv.log"
  unset GPG_NO_CARD YKMAN_FAIL
}

# a backup folder of the key with the primary fingerprint $1 and the subkey
# fingerprints after it, as openpgp_key create writes it
make_backup() {
  local dir="$backup_root/$1" f
  mkdir -p "$dir"
  {
    printf 'sec:u:255:22:%s:1700000000:::u:::scESCA:::+:::ed25519:::0:\n' "${1:24}"
    printf 'fpr:::::::::%s:\n' "$1"
    shift
    for f in "$@"; do
      printf 'ssb:u:255:22:%s:1700000000::::::s:::+:::ed25519::\n' "${f:24}"
      printf 'fpr:::::::::%s:\n' "$f"
    done
  } > "$dir/subkeys.asc"
  cp "$dir/subkeys.asc" "$dir/public.asc"
}

reset_calls() {
  grep -c 'openpgp reset' "$D/argv.log"
}

config_file="$HOME/.sca/config/sca.config"

# --- -h works without config
output="$(sca security_key openpgp_reset -h 2>&1)" || fail "openpgp_reset -h fails: $output"
[[ "$output" == *"--device SERIAL"*"--yes"* || "$output" == *"--yes"*"--device SERIAL"* ]] || \
  fail "openpgp_reset -h prints no options: $output"

# --- without a terminal and without --yes: refused, nothing reset
reset_state
output="$(sca security_key openpgp_reset < /dev/null 2>&1)" && fail "no --yes exits 0"
[[ "$output" == *"nothing was changed; rerun with --yes"* ]] || fail "no --yes message: $output"
[[ "$output" == *"Signature key:"* ]] || fail "no --yes: ykman openpgp info is not shown: $output"
[[ "$output" == *"signature key:      $sig"*"encryption key:     $enc"*"authentication key: $aut"* ]] || \
  fail "no --yes: the fingerprints are not shown: $output"
[[ "$output" == *"PIV, FIDO2 and OTP applications are not touched"*"not"*"'ykman piv reset'"* ]] || \
  fail "no --yes: does not say what is not touched: $output"
assert_eq 0 "$(reset_calls)" "no --yes: openpgp reset calls"
[ ! -e "$config_file" ] || fail "openpgp_reset creates a sca config"

# --- with --yes: one reset of the selected key, the next steps without a
# backup, and nothing but openpgp info and openpgp reset sent to ykman
reset_state
output="$(sca security_key openpgp_reset --yes < /dev/null 2>&1)"
assert_eq 0 "$?" "--yes exit code: $output"
assert_eq 1 "$(reset_calls)" "--yes: openpgp reset calls"
assert_eq "ykman --device $serial openpgp reset --force " "$(grep 'openpgp reset' "$D/argv.log")" \
  "--yes: the reset names the serial"
grep '^ykman ' "$D/argv.log" | grep -v -e '^ykman list --serials $' \
    -e "^ykman --device $serial openpgp info \$" -e "^ykman --device $serial openpgp reset --force \$" && \
  fail "--yes: unexpected ykman calls"
grep -B1 'openpgp reset' "$D/argv.log" | head -n 1 | grep -q 'gpgconf --kill scdaemon' || \
  fail "--yes: scdaemon is not stopped right before the reset: $(cat "$D/argv.log")"
grep -A1 'openpgp reset' "$D/argv.log" | tail -n 1 | grep -q 'gpgconf --kill scdaemon' || \
  fail "--yes: scdaemon is not stopped after the reset: $(cat "$D/argv.log")"
[[ "$output" == *"OpenPGP applet of the YubiKey $serial is reset"* ]] || fail "--yes does not say so: $output"
[[ "$output" == *"sca security_key openpgp_init --device $serial"*"no backup of these keys was found"*"keys generated"*"on the card are lost"*"to_card --from-backup --backup-dir DIR --device $serial"*"use_card --device $serial"* ]] || \
  fail "--yes: next steps without a backup: $output"
[[ "$output" == *"openpgp_key touch"* ]] && fail "--yes: touch step with all policies off: $output"
[ ! -e "$config_file" ] || fail "openpgp_reset creates a sca config"

# --- a backup folder holding a card fingerprint: named, with --fingerprint
reset_state
make_backup "$primary" "$sig" "$enc" "$aut"
make_backup BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB 4444444444444444444444444444444444444444
before="$(find "$backup_root" -type f -exec md5sum {} + | sort)"
output="$(sca security_key openpgp_reset --yes < /dev/null 2>&1)"
assert_eq 0 "$?" "backup exit code: $output"
[[ "$output" == *"openpgp_init --device $serial"*"to_card --from-backup --fingerprint $primary --device $serial"*"(backup: $backup_root/$primary)"*"use_card --device $serial"* ]] || \
  fail "backup: next steps: $output"
[[ "$output" == *BBBBBBBB* ]] && fail "backup: names the folder of another key: $output"
[[ "$output" == *"are lost"* ]] && fail "backup: says the keys are lost: $output"
assert_eq "$before" "$(find "$backup_root" -type f -exec md5sum {} + | sort)" "backup: the backups are unchanged"
grep -q -- '--import' "$D/argv.log" && fail "backup: gpg --import was run"

# --- only a folder of another key: the keys are lost
reset_state
make_backup BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB 4444444444444444444444444444444444444444
output="$(sca security_key openpgp_reset --yes < /dev/null 2>&1)"
assert_eq 0 "$?" "other backup exit code: $output"
[[ "$output" == *"no backup of these keys was found"* ]] || fail "other backup: next steps: $output"
[[ "$output" == *"--fingerprint"* ]] && fail "other backup: names a folder: $output"

# --- a matching folder with only public.asc can't be loaded: not offered
reset_state
make_backup "$primary" "$sig" "$enc" "$aut"
rm "$backup_root/$primary/subkeys.asc"
output="$(sca security_key openpgp_reset --yes < /dev/null 2>&1)"
[[ "$output" == *"no backup of these keys was found"* ]] || fail "public.asc only: next steps: $output"

# --- the fingerprints can't be read: the reset goes on, no backup is offered
reset_state
make_backup "$primary" "$sig" "$enc" "$aut"
export GPG_NO_CARD=1
output="$(sca security_key openpgp_reset --yes < /dev/null 2>&1)"
assert_eq 0 "$?" "no gpg card exit code: $output"
assert_eq 1 "$(reset_calls)" "no gpg card: openpgp reset calls"
[[ "$output" == *"fingerprints of the keys on it could not be read"* ]] || fail "no gpg card: not said: $output"
[[ "$output" == *"no backup of these keys was found"* ]] || fail "no gpg card: next steps: $output"
unset GPG_NO_CARD

# --- ykman openpgp info fails: shown, and the reset goes on
reset_state
rm "$D/info"
output="$(sca security_key openpgp_reset --yes < /dev/null 2>&1)"
assert_eq 0 "$?" "no info exit code: $output"
[[ "$output" == *"could not read the OpenPGP contents"* ]] || fail "no info: not said: $output"
assert_eq 1 "$(reset_calls)" "no info: openpgp reset calls"

# --- an empty card: only openpgp_init
reset_state
echo "::" > "$D/fpr"
output="$(sca security_key openpgp_reset --yes < /dev/null 2>&1)"
assert_eq 0 "$?" "empty card exit code: $output"
[[ "$output" == *"signature key:      (empty)"* ]] || fail "empty card: slots not shown empty: $output"
[[ "$output" == *"openpgp_init --device $serial"* ]] || fail "empty card: no openpgp_init step: $output"
[[ "$output" == *"to_card"* || "$output" == *"use_card"* ]] && fail "empty card: key steps: $output"

# --- a touch policy set: the touch step, the fixed one with ykman
reset_state
info On > "$D/info"
output="$(sca security_key openpgp_reset --yes < /dev/null 2>&1)"
assert_eq 0 "$?" "touch on exit code: $output"
[[ "$output" == *"use_card --device $serial"*"sca security_key openpgp_key touch --device $serial sig on"* ]] || \
  fail "touch on: next steps: $output"
[[ "$output" == *"touch --device $serial dec"* ]] && fail "touch on: dec, which was off: $output"
reset_state
info "On (fixed)" > "$D/info"
output="$(sca security_key openpgp_reset --yes < /dev/null 2>&1)"
[[ "$output" == *"ykman --device $serial openpgp keys set-touch sig fixed"* ]] || \
  fail "touch fixed: next steps: $output"

# --- the reset fails: non-zero, with ykman's message
reset_state
export YKMAN_FAIL=reset
output="$(sca security_key openpgp_reset --yes < /dev/null 2>&1)" && fail "failed reset exits 0"
[[ "$output" == *"could not reset the OpenPGP applet"*"Failed to connect to the YubiKey"* ]] || \
  fail "failed reset message: $output"
[[ "$output" == *"next:"* ]] && fail "failed reset prints next steps: $output"
unset YKMAN_FAIL

# --- two keys and no --device: refused with the serials, nothing reset; an
# unknown --device is refused; --device picks the key
reset_state
printf '%s\n' $serial $other > "$D/serials"
output="$(sca security_key openpgp_reset --yes < /dev/null 2>&1)" && fail "two keys exits 0"
[[ "$output" == *"more than one security key"*"$serial, $other"*"--device SERIAL"*"nothing was changed"* ]] || \
  fail "two keys message: $output"
output="$(sca security_key openpgp_reset --yes --device 99999999 < /dev/null 2>&1)" && \
  fail "unknown --device exits 0"
[[ "$output" == *"no security key with serial '99999999'"*"nothing was changed"* ]] || \
  fail "unknown --device message: $output"
assert_eq 0 "$(reset_calls)" "two keys: openpgp reset calls"
output="$(sca security_key openpgp_reset --yes --device $other < /dev/null 2>&1)"
assert_eq 0 "$?" "--device exit code: $output"
assert_eq "ykman --device $other openpgp reset --force " "$(grep 'openpgp reset' "$D/argv.log")" \
  "--device: the reset names the serial"
grep '^ykman --device' "$D/argv.log" | grep -qv -- "--device $other " && \
  fail "--device: a ykman call names another key: $(cat "$D/argv.log")"

# --- an argument is refused
reset_state
output="$(sca security_key openpgp_reset --yes subca < /dev/null 2>&1)" && fail "argument exits 0"
[[ "$output" == *"unexpected argument 'subca'"* ]] || fail "argument message: $output"
assert_eq 0 "$(reset_calls)" "argument: openpgp reset calls"

# --- at a terminal the serial must be typed, --yes or not. script(1)
# provides the terminal
if command -v script >/dev/null 2>&1; then
  reset_state
  printf '%s\n' 12345 | script -qec "bash '${SCA}' security_key openpgp_reset --yes" \
    /dev/null > "$HOME/tty.out" 2>&1
  [[ "$(cat "$HOME/tty.out")" == *"type the serial ($serial)"*"the serial was not typed. nothing was changed."* ]] || \
    fail "terminal, wrong serial: $(cat "$HOME/tty.out")"
  assert_eq 0 "$(reset_calls)" "terminal, wrong serial: openpgp reset calls"
  reset_state
  printf '%s\n' $serial | script -qec "bash '${SCA}' security_key openpgp_reset" \
    /dev/null > "$HOME/tty.out" 2>&1
  [[ "$(cat "$HOME/tty.out")" == *"is reset"* ]] || fail "terminal, right serial: $(cat "$HOME/tty.out")"
  assert_eq 1 "$(reset_calls)" "terminal, right serial: openpgp reset calls"
else
  echo "  skip: script(1) not found, the terminal confirmation is not tested" >&2
fi

test_done
