#!/bin/bash
# security_key openpgp_unblock_pin: unblocks the OpenPGP user PIN with the
# admin PIN (gpg --change-pin, menu 2) or the reset code (gpg --card-edit,
# unblock); refuses bad options and PINs, a blocked admin PIN or reset code,
# and an unblocked user PIN without --yes, before any PIN reaches the card; acts
# only on the selected key; and no PIN reaches a command line, the log or the
# output.
#
# gpg, gpgconf, gpg-connect-agent and ykman are executable shims first on PATH,
# not exported functions, so that their argv is what ps would show. each one
# logs its argv to $HOME/device/argv.log, and the gpg shim logs the lines it
# reads on stdin to $HOME/device/stdin.log. the cards are folders
# $HOME/device/<serial> holding their PINs and retry counters, and
# $HOME/device/current names gpg's current card.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

# next to the built sca rather than in TMPDIR, which may be mounted noexec
shim_dir="$(mktemp -d "$(dirname "${SCA}")/test-openpgp-unblock-pin.XXXXXX")" || exit 2
test_cleanup+=("${shim_dir}")

cat > "${shim_dir}/gpg" <<'EOF'
#!/bin/bash
# --card-status prints gpg's current card. --change-pin runs the passwd menu
# and --card-edit the card menu, as gpg does under --pinentry-mode loopback
# --command-fd 0: menu 2 (unblock with the admin PIN) reads the admin PIN, the
# new user PIN and its repetition; unblock reads the reset code, the new user
# PIN and its repetition. any other input is recorded in $HOME/device/unexpected.
D="$HOME/device"
printf '%s\n' "$(printf '%q ' gpg "$@")" >> "$D/argv.log"
cur=$(cat "$D/current")
C="$D/$cur"
case " $* " in
  *" --card-status "* )
    : > "$D/scdaemon_running"
    read -r u r a < "$C/retries"
    printf 'Reader:Yubico YubiKey OTP FIDO CCID 00 00:AID:D2760001240103040006%08d0000:openpgp-card:\n' "$cur"
    printf 'version:0304:\nvendor:0006:Yubico:\nserial:%08d:\n' "$cur"
    printf 'maxpinlen:127:127:127:\npinretry:%s:%s:%s:\n' "$u" "$r" "$a"
    ;;
  *" --change-pin "* | *" --card-edit "* )
    : > "$D/scdaemon_running"
    if [[ " $* " != *" --pinentry-mode loopback "* || " $* " != *" --command-fd 0 "* ]]; then
      echo "PIN dialog without loopback and --command-fd 0: $*" >> "$D/unexpected"
      exit 2
    fi
    [[ " $* " == *" --change-pin "* ]] && mode=passwd || mode=card
    fd=2
    args=("$@")
    for i in "${!args[@]}"; do
      [ "${args[$i]}" = --status-fd ] && fd=${args[$((i+1))]}
    done
    say() { echo "[GNUPG:] $*" >&"$fd"; }
    next() {
      IFS= read -r line || { echo "end of input at a prompt" >> "$D/unexpected"; exit 2; }
      printf '%s\n' "$line" >> "$D/stdin.log"
    }
    while true; do
      next
      case "$mode $line" in
        "passwd q" | "card quit" ) exit 0 ;;
        "passwd 2" )
          next; admin=$line
          next; new1=$line
          next; new2=$line
          read -r u r a < "$C/retries"
          if [ "$a" -eq 0 ] || [ "$admin" != "$(cat "$C/admin_pin")" ]; then
            [ "$a" -gt 0 ] && a=$((a - 1))
            echo "$u $r $a" > "$C/retries"
            echo "gpg: error setting the PIN: Bad PIN" >&2
            say SC_OP_FAILURE 2
            continue
          fi
          echo "$u $r $(cat "$C/max")" > "$C/retries"
          if [ "$new1" != "$new2" ]; then say SC_OP_FAILURE; continue; fi
          # as the YubiKey does: an unblock puts the user PIN counter back to 3
          printf '%s' "$new1" > "$C/user_pin"; echo "3 $r $(cat "$C/max")" > "$C/retries"
          echo "$cur user unblock admin" >> "$D/order"
          say SC_OP_SUCCESS
          ;;
        "card unblock" )
          read -r u r a < "$C/retries"
          if [ "$r" -eq 0 ]; then
            echo "gpg: Reset Code not or not anymore available" >&2
            continue
          fi
          next; code=$line
          next; new1=$line
          next; new2=$line
          if [ "$code" != "$(cat "$C/reset_code")" ]; then
            echo "$u $((r - 1)) $a" > "$C/retries"
            echo "gpg: error changing the PIN: Bad PIN" >&2
            say SC_OP_FAILURE 2
            continue
          fi
          if [ "$new1" != "$new2" ]; then say SC_OP_FAILURE; continue; fi
          printf '%s' "$new1" > "$C/user_pin"; echo "3 $(cat "$C/max") $a" > "$C/retries"
          echo "$cur user unblock reset" >> "$D/order"
          say SC_OP_SUCCESS
          ;;
        * )
          echo "$mode answer '$line'" >> "$D/unexpected"
          ;;
      esac
    done
    ;;
  * ) exit 2 ;;
esac
EOF

cat > "${shim_dir}/ykman" <<'EOF'
#!/bin/bash
# list --serials prints $HOME/device/serials; nothing else is expected
D="$HOME/device"
printf '%s\n' "$(printf '%q ' ykman "$@")" >> "$D/argv.log"
if [ "$*" = "list --serials" ]; then
  cat "$D/serials"
  exit 0
fi
echo "Error: unexpected ykman call" >&2
exit 2
EOF

cat > "${shim_dir}/gpgconf" <<'EOF'
#!/bin/bash
D="$HOME/device"
printf '%s\n' "$(printf '%q ' gpgconf "$@")" >> "$D/argv.log"
[ "$*" = "--kill scdaemon" ] && rm -f "$D/scdaemon_running"
exit 0
EOF

cat > "${shim_dir}/gpg-connect-agent" <<'EOF'
#!/bin/bash
# SCD SWITCHCARD and SCD SERIALNO --demand make the card with the serial in the
# AID current, unless SHIM_NO_SWITCH is set
D="$HOME/device"
printf '%s\n' "$(printf '%q ' gpg-connect-agent "$@")" >> "$D/argv.log"
[ -n "${SHIM_NO_SWITCH:-}" ] && exit 0
for arg in "$@"; do
  case "$arg" in
    "SCD SWITCHCARD "* ) aid=${arg#SCD SWITCHCARD } ;;
    "SCD SERIALNO --demand="* ) aid=${arg#SCD SERIALNO --demand=} ;;
    * ) continue ;;
  esac
  serial=$((10#${aid:20:8}))
  [ -d "$D/$serial" ] && echo "$serial" > "$D/current"
done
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

old_user_pin="old-user-pin-1"
admin_pin="admin-pin-0815"
reset_code="reset-code-42"
user_pin="new-user-pin-4711"

# a card set up by openpgp_init with 5 retries and a reset code, whose user PIN
# is blocked
new_card() {
  mkdir -p "$D/$1"
  printf '%s' "$old_user_pin" > "$D/$1/user_pin"
  printf '%s' "$admin_pin" > "$D/$1/admin_pin"
  printf '%s' "$reset_code" > "$D/$1/reset_code"
  echo "0 5 5" > "$D/$1/retries"
  echo 5 > "$D/$1/max"
}

# one key attached, its user PIN blocked, and the PIN files
reset_state() {
  rm -rf "$D" "$HOME/pins" "$HOME/.sca"
  mkdir -p "$D" "$HOME/pins" "$HOME/.sca"
  new_card $serial
  echo $serial > "$D/serials"
  echo $serial > "$D/current"
  : > "$D/argv.log"
  : > "$D/order"
  printf '%s\n' "$user_pin" > "$HOME/pins/user"
  printf '%s\n' "$admin_pin" > "$HOME/pins/admin"
  printf '%s\n' "$reset_code" > "$HOME/pins/reset"
  unset SHIM_NO_SWITCH
}

admin_args=(--admin-pin-file "$HOME/pins/admin" --user-pin-file "$HOME/pins/user")
reset_args=(--reset-code-file "$HOME/pins/reset" --user-pin-file "$HOME/pins/user")

card() {
  cat "$D/${2:-$serial}/$1"
}

# assert_untouched WHAT - no card was changed, and no PIN was sent
assert_untouched() {
  assert_eq "" "$(cat "$D/order")" "$1: card changes"
  [ -s "$D/stdin.log" ] && fail "$1: PINs were sent to gpg: $(cat "$D/stdin.log")"
  assert_eq "$old_user_pin" "$(card user_pin)" "$1: user PIN"
}

assert_no_unexpected() {
  [ -s "$D/unexpected" ] && fail "$1: unexpected input to gpg: $(cat "$D/unexpected")"
}

config_file="$HOME/.sca/config/sca.config"

# --- -h works without config
output="$(sca security_key openpgp_unblock_pin -h 2>&1)" || fail "openpgp_unblock_pin -h fails: $output"
[[ "$output" == *"--reset-code-file FILE"* ]] || fail "openpgp_unblock_pin -h prints no options: $output"

# --- with the admin PIN: passwd menu 2, the counters printed, the low user
# PIN counter noted
reset_state
output="$(sca security_key openpgp_unblock_pin "${admin_args[@]}" < /dev/null 2>&1)"
assert_eq 0 "$?" "admin PIN unblock exit code: $output"
assert_eq "$serial user unblock admin" "$(cat "$D/order")" "admin PIN unblock: changes"
assert_eq "$user_pin" "$(card user_pin)" "admin PIN unblock: new user PIN"
assert_eq "2
$admin_pin" "$(head -n 2 "$D/stdin.log")" "admin PIN unblock: menu 2 with the admin PIN"
[[ "$output" == *"the user PIN of the YubiKey $serial is unblocked."* ]] || \
  fail "admin PIN unblock does not say so: $output"
[[ "$output" == *"PIN retry counters (user PIN, reset code, admin PIN): 3 5 5"* ]] || \
  fail "admin PIN unblock: the counters are not printed: $output"
[[ "$output" == *"note: the user PIN retry counter is 3, not 5"*"set-retries"* ]] || \
  fail "admin PIN unblock does not note the lowered user PIN counter: $output"
assert_no_unexpected "admin PIN unblock"
[ ! -e "$config_file" ] || fail "openpgp_unblock_pin creates a sca config"
grep -q -- '--card-edit' "$D/argv.log" && fail "admin PIN unblock runs gpg --card-edit"
# scdaemon was stopped right before the PIN dialog
grep -B1 -- '--change-pin' "$D/argv.log" | grep -q -- '--card-status' || \
  fail "the card is not read right before the PIN dialog: $(cat "$D/argv.log")"
assert_eq 1 "$(grep -c -- '--change-pin' "$D/argv.log")" "one PIN dialog"

# --- with the reset code: card-edit unblock
reset_state
output="$(sca security_key openpgp_unblock_pin "${reset_args[@]}" < /dev/null 2>&1)"
assert_eq 0 "$?" "reset code unblock exit code: $output"
assert_eq "$serial user unblock reset" "$(cat "$D/order")" "reset code unblock: changes"
assert_eq "$user_pin" "$(card user_pin)" "reset code unblock: new user PIN"
assert_eq "unblock
$reset_code
$user_pin
$user_pin
quit" "$(cat "$D/stdin.log")" "reset code unblock: the card-edit input"
[[ "$output" == *"PIN retry counters (user PIN, reset code, admin PIN): 3 5 5"* ]] || \
  fail "reset code unblock: the counters are not printed: $output"
grep -q -- '--change-pin' "$D/argv.log" && fail "reset code unblock runs gpg --change-pin"
assert_no_unexpected "reset code unblock"
# --reset-code alone asks for the code: no terminal, so it fails before the card
reset_state
output="$(sca security_key openpgp_unblock_pin --reset-code --user-pin-file "$HOME/pins/user" < /dev/null 2>&1)" && \
  fail "--reset-code without a file or terminal exits 0"
[[ "$output" == *"reset code is needed, but --reset-code-file was not given"*"nothing was changed"* ]] || \
  fail "--reset-code without a file or terminal message: $output"
assert_untouched "--reset-code without a file or terminal"

# --- a wrong admin PIN / reset code: the tries left reported
reset_state
printf '%s\n' wrong-admin-pin > "$HOME/pins/wrong"
output="$(sca security_key openpgp_unblock_pin --admin-pin-file "$HOME/pins/wrong" \
  --user-pin-file "$HOME/pins/user" < /dev/null 2>&1)" && fail "a wrong admin PIN exits 0"
[[ "$output" == *"rejected the admin PIN. nothing was changed (4 admin PIN tries left)"* ]] || \
  fail "a wrong admin PIN message: $output"
assert_eq "$old_user_pin" "$(card user_pin)" "a wrong admin PIN: user PIN"
assert_eq "" "$(cat "$D/order")" "a wrong admin PIN: changes"
output="$(sca security_key openpgp_unblock_pin --reset-code-file "$HOME/pins/wrong" \
  --user-pin-file "$HOME/pins/user" < /dev/null 2>&1)" && fail "a wrong reset code exits 0"
[[ "$output" == *"rejected the reset code. nothing was changed (4 reset code tries left)"* ]] || \
  fail "a wrong reset code message: $output"
assert_eq "" "$(cat "$D/order")" "a wrong reset code: changes"

# --- the admin PIN or reset code at 0: refused, naming openpgp_reset
reset_state
echo "0 5 0" > "$D/$serial/retries"
output="$(sca security_key openpgp_unblock_pin "${admin_args[@]}" < /dev/null 2>&1)" && \
  fail "a blocked admin PIN exits 0"
[[ "$output" == *"admin PIN is blocked"*"--reset-code"*"reset the OpenPGP applet with 'sca security_key openpgp_reset --device $serial'"*"nothing was changed"* ]] || \
  fail "a blocked admin PIN message: $output"
assert_untouched "a blocked admin PIN"
echo "0 0 0" > "$D/$serial/retries"
output="$(sca security_key openpgp_unblock_pin "${admin_args[@]}" < /dev/null 2>&1)" && \
  fail "a blocked admin PIN and reset code exits 0"
[[ "$output" == *"--reset-code"* ]] && fail "a blocked reset code is suggested: $output"
echo "0 0 5" > "$D/$serial/retries"
output="$(sca security_key openpgp_unblock_pin "${reset_args[@]}" < /dev/null 2>&1)" && \
  fail "a blocked reset code exits 0"
[[ "$output" == *"no reset code is set, or it is blocked"*"use the admin PIN instead"*"reset the OpenPGP applet with 'sca security_key openpgp_reset --device $serial'"*"nothing was changed"* ]] || \
  fail "a blocked reset code message: $output"
assert_untouched "a blocked reset code"
assert_eq "0 0 5" "$(card retries)" "a blocked reset code: counters"

# --- the admin PIN at 1 try: asked; without a terminal only with --yes
reset_state
echo "0 5 1" > "$D/$serial/retries"
output="$(sca security_key openpgp_unblock_pin "${admin_args[@]}" < /dev/null 2>&1)" && \
  fail "admin PIN at 1 try without --yes exits 0"
[[ "$output" == *"admin PIN has 1 try left"*"nothing was changed; rerun with --yes"* ]] || \
  fail "admin PIN at 1 try message: $output"
assert_untouched "admin PIN at 1 try"
output="$(sca security_key openpgp_unblock_pin --yes "${admin_args[@]}" < /dev/null 2>&1)"
assert_eq 0 "$?" "admin PIN at 1 try with --yes: $output"
assert_eq "$user_pin" "$(card user_pin)" "admin PIN at 1 try with --yes: user PIN"
# the reset code path doesn't spend an admin PIN try: no question
reset_state
echo "0 5 1" > "$D/$serial/retries"
sca security_key openpgp_unblock_pin "${reset_args[@]}" < /dev/null >/dev/null 2>&1 || \
  fail "reset code unblock with the admin PIN at 1 try"

# --- a user PIN that isn't blocked: refused without --yes, done with it
reset_state
echo "2 5 5" > "$D/$serial/retries"
output="$(sca security_key openpgp_unblock_pin "${admin_args[@]}" < /dev/null 2>&1)" && \
  fail "not blocked without --yes exits 0"
[[ "$output" == *"the user PIN is not blocked (2 tries left)"*"nothing was changed; rerun with --yes"* ]] || \
  fail "not blocked message: $output"
assert_untouched "not blocked without --yes"
assert_eq "2 5 5" "$(card retries)" "not blocked without --yes: counters"
output="$(sca security_key openpgp_unblock_pin -y "${admin_args[@]}" < /dev/null 2>&1)"
assert_eq 0 "$?" "not blocked with -y: $output"
assert_eq "$user_pin" "$(card user_pin)" "not blocked with -y: user PIN"

# --- at a terminal: the question is asked, n changes nothing (exit 0), y goes
# on; the PINs are asked for, the new one twice. script(1) provides the
# terminal, where it is installed.
if command -v script >/dev/null 2>&1; then
  reset_state
  echo "2 5 5" > "$D/$serial/retries"
  printf '%s\n' n | script -qec "bash '${SCA}' security_key openpgp_unblock_pin $(printf '%q ' "${admin_args[@]}")" \
    /dev/null > "$HOME/tty.out" 2>&1
  grep -q "unblock it anyway" "$HOME/tty.out" || fail "no question at the terminal: $(cat "$HOME/tty.out")"
  grep -q "nothing was changed" "$HOME/tty.out" || fail "no 'nothing was changed' after n: $(cat "$HOME/tty.out")"
  assert_untouched "n at the terminal"
  printf '%s\n' y | script -qec "bash '${SCA}' security_key openpgp_unblock_pin $(printf '%q ' "${admin_args[@]}")" \
    /dev/null > "$HOME/tty.out" 2>&1
  assert_eq "$user_pin" "$(card user_pin)" "y at the terminal: $(cat "$HOME/tty.out")"
  reset_state
  printf '%s\n' "$admin_pin" "$user_pin" "$user_pin" | \
    script -qec "bash '${SCA}' security_key openpgp_unblock_pin" /dev/null > "$HOME/tty.out" 2>&1
  assert_eq "$user_pin" "$(card user_pin)" "PINs typed at the terminal: $(cat "$HOME/tty.out")"
  reset_state
  printf '%s\n' "$admin_pin" "$user_pin" "not-the-same" | \
    script -qec "bash '${SCA}' security_key openpgp_unblock_pin" /dev/null > "$HOME/tty.out" 2>&1
  grep -q "don't match" "$HOME/tty.out" || fail "a mismatch at the terminal: $(cat "$HOME/tty.out")"
  assert_untouched "a mismatch at the terminal"
fi

# --- bad options are refused before any call
reset_state
assert_fails sca security_key openpgp_unblock_pin --reset-code "${admin_args[@]}"
assert_fails sca security_key openpgp_unblock_pin --reset-code-file "$HOME/pins/reset" "${admin_args[@]}"
output="$(sca security_key openpgp_unblock_pin --reset-code-file "$HOME/pins/reset" "${admin_args[@]}" 2>&1)"
[[ "$output" == *"--admin-pin-file can't be used with --reset-code"*"nothing was changed"* ]] || \
  fail "--admin-pin-file with --reset-code-file message: $output"
assert_fails sca security_key openpgp_unblock_pin extra "${admin_args[@]}"
assert_fails sca security_key openpgp_unblock_pin --no-such-option
assert_eq "" "$(cat "$D/argv.log")" "bad options calls"
# getopt takes --user-pin for --user-pin-file: the value is a file name, never
# a PIN
assert_fails sca security_key openpgp_unblock_pin --user-pin "$user_pin" --admin-pin-file "$HOME/pins/admin" < /dev/null
assert_untouched "--user-pin VALUE"

# --- bad PINs are refused before the card is touched
check_refused() {
  local what="$1" expected="$2"
  shift 2
  local output
  output="$(sca security_key openpgp_unblock_pin "$@" < /dev/null 2>&1)" && fail "$what exits 0"
  [[ "$output" == *"$expected"*"nothing was changed"* ]] || fail "$what message: $output"
  grep -qv '^ykman list --serials' "$D/argv.log" && fail "$what touches the card: $(cat "$D/argv.log")"
  assert_untouched "$what"
}
reset_state
printf '%s\n' 12345 > "$HOME/pins/short"
check_refused "new user PIN too short" "6 to 127" --admin-pin-file "$HOME/pins/admin" --user-pin-file "$HOME/pins/short"
printf '%s\n' 1234567 > "$HOME/pins/short"
check_refused "admin PIN too short" "8 to 127" --admin-pin-file "$HOME/pins/short" --user-pin-file "$HOME/pins/user"
check_refused "reset code too short" "8 to 127" --reset-code-file "$HOME/pins/short" --user-pin-file "$HOME/pins/user"
printf '%0128d\n' 0 > "$HOME/pins/long"
check_refused "new user PIN too long" "6 to 127" --admin-pin-file "$HOME/pins/admin" --user-pin-file "$HOME/pins/long"
printf 'line-one-1\nline-two-2\n' > "$HOME/pins/twolines"
check_refused "a two-line PIN" "single line" --admin-pin-file "$HOME/pins/admin" --user-pin-file "$HOME/pins/twolines"
check_refused "a missing PIN file" "can't read" --admin-pin-file "$HOME/pins/none" --user-pin-file "$HOME/pins/user"
check_refused "a folder as PIN file" "can't read" --admin-pin-file "$HOME/pins" --user-pin-file "$HOME/pins/user"
printf '%s\n' 123456 > "$HOME/pins/default_user"
check_refused "the new user PIN is the default" "factory default" --admin-pin-file "$HOME/pins/admin" --user-pin-file "$HOME/pins/default_user"
# no file and no terminal: an error, not a hang
check_refused "no admin PIN file and no terminal" "stdin is not a terminal" --user-pin-file "$HOME/pins/user"
check_refused "no user PIN file and no terminal" "stdin is not a terminal" --admin-pin-file "$HOME/pins/admin"

# --- process substitution and a file without a trailing newline work
reset_state
printf '%s' "$admin_pin" > "$HOME/pins/admin"
sca security_key openpgp_unblock_pin --admin-pin-file "$HOME/pins/admin" \
  --user-pin-file <(printf '%s\n' "$user_pin") < /dev/null >/dev/null 2>&1 || fail "process substitution PIN file"
assert_eq "$user_pin" "$(card user_pin)" "user PIN from process substitution"

# --- no PIN in any argv, in the -d log or the output
reset_state
output="$(sca -d security_key openpgp_unblock_pin "${admin_args[@]}" < /dev/null 2>&1)"
assert_eq 0 "$?" "-d admin run exit code: $output"
printf '%s\n' "second-user-pin" > "$HOME/pins/user2"
echo "0 5 5" > "$D/$serial/retries"
reset_output="$(sca -d security_key openpgp_unblock_pin --reset-code-file "$HOME/pins/reset" \
  --user-pin-file "$HOME/pins/user2" < /dev/null 2>&1)"
assert_eq 0 "$?" "-d reset code run exit code: $reset_output"
printf '%s\n' wrong-admin-pin > "$HOME/pins/wrong"
echo "0 5 5" > "$D/$serial/retries"
wrong_output="$(sca -d security_key openpgp_unblock_pin --admin-pin-file "$HOME/pins/wrong" \
  --user-pin-file "$HOME/pins/user" < /dev/null 2>&1)" && fail "-d wrong admin PIN exits 0"
[ -s "$HOME/.sca/log" ] || fail "-d runs wrote no log"
for pin in "$user_pin" "$admin_pin" "$reset_code" second-user-pin wrong-admin-pin; do
  grep -qF -- "$pin" "$D/stdin.log" || fail "the shim never got '$pin', so the check below proves nothing"
  grep -F -- "$pin" "$D/argv.log" && fail "PIN '$pin' on a command line"
  grep -F -- "$pin" "$HOME/.sca/log" && fail "PIN '$pin' in the log"
  [[ "$output$reset_output$wrong_output" == *"$pin"* ]] && fail "PIN '$pin' in the output"
done

# --- two keys without --device: refused; --device must be attached
reset_state
new_card $other
printf '%s\n' $serial $other > "$D/serials"
output="$(sca security_key openpgp_unblock_pin "${admin_args[@]}" < /dev/null 2>&1)" && fail "two keys without --device exits 0"
[[ "$output" == *"more than one"*"$serial, $other"*"--device"* ]] || fail "two keys message: $output"
assert_untouched "two keys without --device"
output="$(sca security_key openpgp_unblock_pin --device 99999999 "${admin_args[@]}" < /dev/null 2>&1)" && \
  fail "--device not attached exits 0"
[[ "$output" == *"no security key with serial '99999999'"* ]] || fail "--device not attached message: $output"
assert_untouched "--device not attached"

# --- gpg's current card is another key: switched to the selected one, the
# other one never touched
reset_state
new_card $other
printf '%s\n' $other $serial > "$D/serials"
echo $other > "$D/current"
output="$(sca security_key openpgp_unblock_pin --device $serial "${admin_args[@]}" < /dev/null 2>&1)"
assert_eq 0 "$?" "switch to the selected card exit code: $output"
assert_eq "$user_pin" "$(card user_pin)" "user PIN of the selected card"
assert_eq "$old_user_pin" "$(card user_pin $other)" "user PIN of the other card"
assert_eq "0 5 5" "$(card retries $other)" "counters of the other card"

# --- and if it can't be switched: refused, nothing changed on either
reset_state
new_card $other
printf '%s\n' $other $serial > "$D/serials"
echo $other > "$D/current"
output="$(SHIM_NO_SWITCH=1 sca security_key openpgp_unblock_pin --device $serial "${admin_args[@]}" < /dev/null 2>&1)" && \
  fail "an unswitchable card exits 0"
[[ "$output" == *"serial '$other', not on the YubiKey $serial"*"nothing was changed"* ]] || \
  fail "unswitchable card message: $output"
assert_untouched "unswitchable card"
assert_eq "0 5 5" "$(card retries $other)" "counters of the other card"

# --- a gpg failure that is not a wrong PIN is reported with gpg's message
reset_state
mv "${shim_dir}/gpg" "${shim_dir}/gpg.real"
cat > "${shim_dir}/gpg" <<EOF
#!/bin/bash
if [[ " \$* " == *" --change-pin "* ]]; then
  printf '%s\n' "\$(printf '%q ' gpg "\$@")" >> "\$HOME/device/argv.log"
  cat > /dev/null
  echo "gpg: error setting the PIN: Card error" >&2
  echo "[GNUPG:] SC_OP_FAILURE"
  exit 0
fi
exec "${shim_dir}/gpg.real" "\$@"
EOF
chmod +x "${shim_dir}/gpg"
output="$(sca security_key openpgp_unblock_pin "${admin_args[@]}" < /dev/null 2>&1)" && \
  fail "a failing gpg exits 0"
[[ "$output" == *"gpg could not unblock the user PIN (error setting the PIN: Card error)"* ]] || \
  fail "failing gpg message: $output"
mv "${shim_dir}/gpg.real" "${shim_dir}/gpg"

# --- a missing tool names sca install --openpgp
reset_state
noykman_path="$HOME/bin-noykman"
mkdir -p "$noykman_path"
for tool in bash cat getopt grep awk sed wc mkdir rm; do
  ln -s "$(command -v "$tool")" "$noykman_path/$tool"
done
ln -s "${shim_dir}/gpg" "$noykman_path/gpg"
ln -s "${shim_dir}/gpgconf" "$noykman_path/gpgconf"
output="$(PATH="$noykman_path" sca security_key openpgp_unblock_pin "${admin_args[@]}" 2>&1)" && \
  fail "openpgp_unblock_pin exits 0 without ykman"
[[ "$output" == *"ykman not found"*"sca install --openpgp"* ]] || fail "missing ykman message: $output"
assert_eq "" "$(cat "$D/argv.log")" "calls without the tools"

test_done
