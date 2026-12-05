#!/bin/bash
# security_key openpgp_change_pin: changes the OpenPGP user PIN (gpg
# --change-pin, menu 1), the admin PIN (--admin, menu 3) or the reset code
# (--reset-code, menu 4); refuses bad options and PINs, and a PIN with one try
# or none left, before any PIN reaches the card; reports the tries left after
# a wrong current PIN; never sets the retry counters; acts only on the
# selected key; and no PIN reaches a command line, the log or the output.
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
shim_dir="$(mktemp -d "$(dirname "${SCA}")/test-openpgp-change-pin.XXXXXX")" || exit 2
test_cleanup+=("${shim_dir}")

cat > "${shim_dir}/gpg" <<'EOF'
#!/bin/bash
# --card-status prints gpg's current card. --change-pin runs the passwd menu
# as gpg does under --pinentry-mode loopback --command-fd 0: menu 1 reads the
# current user PIN, menu 3 the current admin PIN and menu 4 the admin PIN,
# then the new value and its repetition. a wrong PIN costs a try, a right one
# puts its counter back to the maximum. any other input is recorded in
# $HOME/device/unexpected.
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
  *" --change-pin "* )
    : > "$D/scdaemon_running"
    if [[ " $* " != *" --pinentry-mode loopback "* || " $* " != *" --command-fd 0 "* ]]; then
      echo "PIN dialog without loopback and --command-fd 0: $*" >> "$D/unexpected"
      exit 2
    fi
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
      case "$line" in
        q ) exit 0 ;;
        1 | 3 | 4 )
          menu=$line
          next; current=$line
          next; new1=$line
          next; new2=$line
          read -r u r a < "$C/retries"
          if [ "$menu" = 1 ]; then
            tries=$u; pin_file=user_pin
          else
            tries=$a; pin_file=admin_pin
          fi
          if [ "$tries" -eq 0 ] || [ "$current" != "$(cat "$C/$pin_file")" ]; then
            [ "$tries" -gt 0 ] && tries=$((tries - 1))
            if [ "$menu" = 1 ]; then u=$tries; else a=$tries; fi
            echo "$u $r $a" > "$C/retries"
            echo "gpg: error changing the PIN: Bad PIN" >&2
            say SC_OP_FAILURE 2
            continue
          fi
          if [ "$menu" = 1 ]; then u=$(cat "$C/max"); else a=$(cat "$C/max"); fi
          echo "$u $r $a" > "$C/retries"
          if [ "$new1" != "$new2" ]; then say SC_OP_FAILURE; continue; fi
          case $menu in
            1 ) printf '%s' "$new1" > "$C/user_pin"; echo "$cur user changed" >> "$D/order" ;;
            3 ) printf '%s' "$new1" > "$C/admin_pin"; echo "$cur admin changed" >> "$D/order" ;;
            4 )
              printf '%s' "$new1" > "$C/reset_code"
              echo "$u $(cat "$C/max") $a" > "$C/retries"
              echo "$cur reset code set" >> "$D/order"
              ;;
          esac
          say SC_OP_SUCCESS
          ;;
        * )
          echo "passwd answer '$line'" >> "$D/unexpected"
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

user_pin="old-user-pin-1"
admin_pin="admin-pin-0815"
new_user_pin="new-user-pin-4711"
new_admin_pin="new-admin-pin-0816"
reset_code="reset-code-42"

# a card set up by openpgp_init with 5 retries and no reset code
new_card() {
  mkdir -p "$D/$1"
  printf '%s' "$user_pin" > "$D/$1/user_pin"
  printf '%s' "$admin_pin" > "$D/$1/admin_pin"
  echo "5 0 5" > "$D/$1/retries"
  echo 5 > "$D/$1/max"
}

# one key attached, and the PIN files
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
  printf '%s\n' "$new_user_pin" > "$HOME/pins/new_user"
  printf '%s\n' "$new_admin_pin" > "$HOME/pins/new_admin"
  printf '%s\n' "$reset_code" > "$HOME/pins/reset"
  unset SHIM_NO_SWITCH
}

user_args=(--current-pin-file "$HOME/pins/user" --new-pin-file "$HOME/pins/new_user")
admin_args=(--admin --current-pin-file "$HOME/pins/admin" --new-pin-file "$HOME/pins/new_admin")
reset_args=(--reset-code --current-pin-file "$HOME/pins/admin" --new-pin-file "$HOME/pins/reset")

card() {
  cat "$D/${2:-$serial}/$1"
}

# assert_untouched WHAT - no card was changed, and no PIN was sent
assert_untouched() {
  assert_eq "" "$(cat "$D/order")" "$1: card changes"
  [ -s "$D/stdin.log" ] && fail "$1: PINs were sent to gpg: $(cat "$D/stdin.log")"
  assert_eq "$user_pin" "$(card user_pin)" "$1: user PIN"
  assert_eq "$admin_pin" "$(card admin_pin)" "$1: admin PIN"
}

assert_no_unexpected() {
  [ -s "$D/unexpected" ] && fail "$1: unexpected input to gpg: $(cat "$D/unexpected")"
}

config_file="$HOME/.sca/config/sca.config"

# --- -h works without config
output="$(sca security_key openpgp_change_pin -h 2>&1)" || fail "openpgp_change_pin -h fails: $output"
[[ "$output" == *"--current-pin-file FILE"* ]] || fail "openpgp_change_pin -h prints no options: $output"

# --- the user PIN: passwd menu 1 with the current user PIN, the counters
# printed and never set
reset_state
echo "4 0 5" > "$D/$serial/retries"
output="$(sca security_key openpgp_change_pin "${user_args[@]}" < /dev/null 2>&1)"
assert_eq 0 "$?" "user PIN change exit code: $output"
assert_eq "$serial user changed" "$(cat "$D/order")" "user PIN change: changes"
assert_eq "$new_user_pin" "$(card user_pin)" "user PIN change: new user PIN"
assert_eq "$admin_pin" "$(card admin_pin)" "user PIN change: admin PIN"
assert_eq "1
$user_pin
$new_user_pin
$new_user_pin
q" "$(cat "$D/stdin.log")" "user PIN change: the passwd input"
[[ "$output" == *"the user PIN of the YubiKey $serial is changed."* ]] || \
  fail "user PIN change does not say so: $output"
[[ "$output" == *"PIN retry counters (user PIN, reset code, admin PIN): 5 0 5"* ]] || \
  fail "user PIN change: the counters are not printed: $output"
[[ "$output" == *"write the"* ]] && fail "user PIN change asks to write the PIN down: $output"
assert_no_unexpected "user PIN change"
[ ! -e "$config_file" ] || fail "openpgp_change_pin creates a sca config"
grep -q -- 'set-retries' "$D/argv.log" && fail "user PIN change sets the retry counters"
# scdaemon was stopped right before the PIN dialog
grep -B1 -- '--change-pin' "$D/argv.log" | grep -q -- '--card-status' || \
  fail "the card is not read right before the PIN dialog: $(cat "$D/argv.log")"
assert_eq 1 "$(grep -c -- '--change-pin' "$D/argv.log")" "one PIN dialog"

# --- the admin PIN: menu 3 with the current admin PIN
reset_state
output="$(sca security_key openpgp_change_pin "${admin_args[@]}" < /dev/null 2>&1)"
assert_eq 0 "$?" "admin PIN change exit code: $output"
assert_eq "$serial admin changed" "$(cat "$D/order")" "admin PIN change: changes"
assert_eq "$new_admin_pin" "$(card admin_pin)" "admin PIN change: new admin PIN"
assert_eq "$user_pin" "$(card user_pin)" "admin PIN change: user PIN"
assert_eq "3
$admin_pin
$new_admin_pin
$new_admin_pin
q" "$(cat "$D/stdin.log")" "admin PIN change: the passwd input"
[[ "$output" == *"the admin PIN of the YubiKey $serial is changed."* ]] || \
  fail "admin PIN change does not say so: $output"
[[ "$output" == *"write the admin PIN down"*"sca does not store it"* ]] || \
  fail "admin PIN change: no note to write it down: $output"
assert_no_unexpected "admin PIN change"

# --- the reset code: menu 4 with the admin PIN
reset_state
output="$(sca security_key openpgp_change_pin "${reset_args[@]}" < /dev/null 2>&1)"
assert_eq 0 "$?" "reset code exit code: $output"
assert_eq "$serial reset code set" "$(cat "$D/order")" "reset code: changes"
assert_eq "$reset_code" "$(card reset_code)" "reset code: the code"
assert_eq "$admin_pin" "$(card admin_pin)" "reset code: admin PIN"
assert_eq "4
$admin_pin
$reset_code
$reset_code
q" "$(cat "$D/stdin.log")" "reset code: the passwd input"
[[ "$output" == *"the reset code of the YubiKey $serial is set."* ]] || \
  fail "reset code does not say so: $output"
[[ "$output" == *"PIN retry counters (user PIN, reset code, admin PIN): 5 5 5"* ]] || \
  fail "reset code: the counters are not printed: $output"
[[ "$output" == *"write the reset code down"* ]] || fail "reset code: no note to write it down: $output"
assert_no_unexpected "reset code"

# --- a wrong current PIN: the tries left reported, nothing changed
reset_state
printf '%s\n' wrong-pin-999 > "$HOME/pins/wrong"
output="$(sca security_key openpgp_change_pin --current-pin-file "$HOME/pins/wrong" \
  --new-pin-file "$HOME/pins/new_user" < /dev/null 2>&1)" && fail "a wrong user PIN exits 0"
[[ "$output" == *"rejected the current user PIN. nothing was changed (4 user PIN tries left)"* ]] || \
  fail "a wrong user PIN message: $output"
assert_eq "4 0 5" "$(card retries)" "a wrong user PIN: counters"
assert_eq "" "$(cat "$D/order")" "a wrong user PIN: changes"
output="$(sca security_key openpgp_change_pin --admin --current-pin-file "$HOME/pins/wrong" \
  --new-pin-file "$HOME/pins/new_admin" < /dev/null 2>&1)" && fail "a wrong admin PIN exits 0"
[[ "$output" == *"rejected the current admin PIN. nothing was changed (4 admin PIN tries left)"* ]] || \
  fail "a wrong admin PIN message: $output"
output="$(sca security_key openpgp_change_pin --reset-code --current-pin-file "$HOME/pins/wrong" \
  --new-pin-file "$HOME/pins/reset" < /dev/null 2>&1)" && fail "a wrong admin PIN for the reset code exits 0"
[[ "$output" == *"rejected the admin PIN. nothing was changed (3 admin PIN tries left)"* ]] || \
  fail "a wrong admin PIN for the reset code message: $output"
assert_eq "4 0 3" "$(card retries)" "the wrong PINs: counters"
assert_eq "" "$(cat "$D/order")" "the wrong PINs: changes"

# --- refusals on low counters: no PIN sent, counters unchanged
check_low() {
  # expected is a pattern: * matches anything
  local what="$1" retries="$2" expected="$3"
  shift 3
  reset_state
  echo "$retries" > "$D/$serial/retries"
  local output
  output="$(sca security_key openpgp_change_pin "$@" < /dev/null 2>&1)" && fail "$what exits 0"
  # shellcheck disable=SC2053 # expected is a pattern
  [[ "$output" == *$expected* ]] || fail "$what message: $output"
  [[ "$output" == *"nothing was changed"* ]] || fail "$what: no 'nothing was changed': $output"
  assert_untouched "$what"
  assert_eq "$retries" "$(card retries)" "$what: counters"
}
check_low "user PIN at 1 try" "1 0 5" "1 try left*'sca security_key openpgp_unblock_pin --device $serial'" "${user_args[@]}"
check_low "user PIN blocked" "0 0 5" "user PIN is blocked*'sca security_key openpgp_unblock_pin --device $serial'" "${user_args[@]}"
check_low "admin PIN at 1 try (--admin)" "5 0 1" "admin PIN has 1 try left*gpg --card-edit*'sca security_key openpgp_reset --device $serial'" "${admin_args[@]}"
check_low "admin PIN blocked (--admin)" "5 0 0" "admin PIN is blocked*'sca security_key openpgp_reset --device $serial'" "${admin_args[@]}"
check_low "admin PIN at 1 try (--reset-code)" "5 0 1" "admin PIN has 1 try left*'sca security_key openpgp_reset --device $serial'" "${reset_args[@]}"
check_low "admin PIN blocked (--reset-code)" "5 0 0" "admin PIN is blocked*'sca security_key openpgp_reset --device $serial'" "${reset_args[@]}"
# a low admin counter doesn't stop a user PIN change, nor a low user one an
# admin PIN change
reset_state
echo "5 0 1" > "$D/$serial/retries"
sca security_key openpgp_change_pin "${user_args[@]}" < /dev/null >/dev/null 2>&1 || \
  fail "user PIN change with the admin PIN at 1 try"
reset_state
echo "1 0 5" > "$D/$serial/retries"
sca security_key openpgp_change_pin "${admin_args[@]}" < /dev/null >/dev/null 2>&1 || \
  fail "admin PIN change with the user PIN at 1 try"
# unreadable counters
reset_state
echo "x y z" > "$D/$serial/retries"
output="$(sca security_key openpgp_change_pin "${user_args[@]}" < /dev/null 2>&1)" && \
  fail "unreadable counters exit 0"
[[ "$output" == *"could not read the PIN retry counters"*"nothing was changed"* ]] || \
  fail "unreadable counters message: $output"
assert_untouched "unreadable counters"

# --- at a terminal: the PINs are asked for, the new one twice. script(1)
# provides the terminal, where it is installed.
if command -v script >/dev/null 2>&1; then
  reset_state
  printf '%s\n' "$user_pin" "$new_user_pin" "$new_user_pin" | \
    script -qec "bash '${SCA}' security_key openpgp_change_pin" /dev/null > "$HOME/tty.out" 2>&1
  assert_eq "$new_user_pin" "$(card user_pin)" "PINs typed at the terminal: $(cat "$HOME/tty.out")"
  grep -q "Enter the current user PIN" "$HOME/tty.out" || fail "no current user PIN prompt: $(cat "$HOME/tty.out")"
  grep -q "Repeat the new user PIN" "$HOME/tty.out" || fail "no repeat prompt: $(cat "$HOME/tty.out")"
  reset_state
  printf '%s\n' "$admin_pin" "$reset_code" "$reset_code" | \
    script -qec "bash '${SCA}' security_key openpgp_change_pin --reset-code" /dev/null > "$HOME/tty.out" 2>&1
  assert_eq "$reset_code" "$(card reset_code)" "reset code typed at the terminal: $(cat "$HOME/tty.out")"
  grep -q "Enter the admin PIN" "$HOME/tty.out" || fail "no admin PIN prompt: $(cat "$HOME/tty.out")"
  reset_state
  printf '%s\n' "$user_pin" "$new_user_pin" "not-the-same" | \
    script -qec "bash '${SCA}' security_key openpgp_change_pin" /dev/null > "$HOME/tty.out" 2>&1
  grep -q "don't match" "$HOME/tty.out" || fail "a mismatch at the terminal: $(cat "$HOME/tty.out")"
  assert_untouched "a mismatch at the terminal"
fi

# --- bad options are refused before any call
reset_state
output="$(sca security_key openpgp_change_pin --admin --reset-code "${user_args[@]}" 2>&1)" && \
  fail "--admin with --reset-code exits 0"
[[ "$output" == *"--admin and --reset-code can't be used together"*"nothing was changed"* ]] || \
  fail "--admin with --reset-code message: $output"
assert_fails sca security_key openpgp_change_pin --reset-code --admin "${user_args[@]}"
assert_fails sca security_key openpgp_change_pin extra "${user_args[@]}"
assert_fails sca security_key openpgp_change_pin --no-such-option
assert_eq "" "$(cat "$D/argv.log")" "bad options calls"
# getopt takes --new-pin for --new-pin-file: the value is a file name, never
# a PIN
assert_fails sca security_key openpgp_change_pin --new-pin "$new_user_pin" --current-pin-file "$HOME/pins/user" < /dev/null
assert_untouched "--new-pin VALUE"

# --- bad PINs are refused before the card is touched
check_refused() {
  local what="$1" expected="$2"
  shift 2
  local output
  output="$(sca security_key openpgp_change_pin "$@" < /dev/null 2>&1)" && fail "$what exits 0"
  [[ "$output" == *"$expected"*"nothing was changed"* ]] || fail "$what message: $output"
  grep -qv '^ykman list --serials' "$D/argv.log" && fail "$what touches the card: $(cat "$D/argv.log")"
  assert_untouched "$what"
}
reset_state
printf '%s\n' 12345 > "$HOME/pins/short6"
printf '%s\n' 1234567 > "$HOME/pins/short8"
check_refused "current user PIN too short" "6 to 127" --current-pin-file "$HOME/pins/short6" --new-pin-file "$HOME/pins/new_user"
check_refused "new user PIN too short" "6 to 127" --current-pin-file "$HOME/pins/user" --new-pin-file "$HOME/pins/short6"
check_refused "current admin PIN too short" "8 to 127" --admin --current-pin-file "$HOME/pins/short8" --new-pin-file "$HOME/pins/new_admin"
check_refused "new admin PIN too short" "8 to 127" --admin --current-pin-file "$HOME/pins/admin" --new-pin-file "$HOME/pins/short8"
check_refused "admin PIN too short (--reset-code)" "8 to 127" --reset-code --current-pin-file "$HOME/pins/short8" --new-pin-file "$HOME/pins/reset"
check_refused "new reset code too short" "8 to 127" --reset-code --current-pin-file "$HOME/pins/admin" --new-pin-file "$HOME/pins/short8"
printf '%0128d\n' 0 > "$HOME/pins/long"
check_refused "new user PIN too long" "6 to 127" --current-pin-file "$HOME/pins/user" --new-pin-file "$HOME/pins/long"
printf 'line-one-1\nline-two-2\n' > "$HOME/pins/twolines"
check_refused "a two-line PIN" "single line" --current-pin-file "$HOME/pins/user" --new-pin-file "$HOME/pins/twolines"
check_refused "a missing PIN file" "can't read" --current-pin-file "$HOME/pins/none" --new-pin-file "$HOME/pins/new_user"
check_refused "a folder as PIN file" "can't read" --current-pin-file "$HOME/pins" --new-pin-file "$HOME/pins/new_user"
printf '%s\n' 123456 > "$HOME/pins/default_user"
printf '%s\n' 12345678 > "$HOME/pins/default_admin"
check_refused "the new user PIN is the default" "factory default" --current-pin-file "$HOME/pins/user" --new-pin-file "$HOME/pins/default_user"
check_refused "the new admin PIN is the default" "factory default" --admin --current-pin-file "$HOME/pins/admin" --new-pin-file "$HOME/pins/default_admin"
check_refused "the new user PIN is the current one" "new user PIN is the current user PIN" --current-pin-file "$HOME/pins/user" --new-pin-file "$HOME/pins/user"
check_refused "the new admin PIN is the current one" "new admin PIN is the current admin PIN" --admin --current-pin-file "$HOME/pins/admin" --new-pin-file "$HOME/pins/admin"
check_refused "the reset code is the admin PIN" "new reset code is the admin PIN" --reset-code --current-pin-file "$HOME/pins/admin" --new-pin-file "$HOME/pins/admin"
# no file and no terminal: an error, not a hang
check_refused "no current PIN file and no terminal" "stdin is not a terminal" --new-pin-file "$HOME/pins/new_user"
check_refused "no new PIN file and no terminal" "stdin is not a terminal" --current-pin-file "$HOME/pins/user"

# --- process substitution and a file without a trailing newline work
reset_state
printf '%s' "$user_pin" > "$HOME/pins/user"
sca security_key openpgp_change_pin --current-pin-file "$HOME/pins/user" \
  --new-pin-file <(printf '%s\n' "$new_user_pin") < /dev/null >/dev/null 2>&1 || fail "process substitution PIN file"
assert_eq "$new_user_pin" "$(card user_pin)" "user PIN from process substitution"

# --- no PIN in any argv, in the -d log or the output
reset_state
output="$(sca -d security_key openpgp_change_pin "${user_args[@]}" < /dev/null 2>&1)"
assert_eq 0 "$?" "-d user run exit code: $output"
admin_output="$(sca -d security_key openpgp_change_pin "${admin_args[@]}" < /dev/null 2>&1)"
assert_eq 0 "$?" "-d admin run exit code: $admin_output"
printf '%s\n' "$new_admin_pin" > "$HOME/pins/admin"
reset_output="$(sca -d security_key openpgp_change_pin "${reset_args[@]}" < /dev/null 2>&1)"
assert_eq 0 "$?" "-d reset code run exit code: $reset_output"
printf '%s\n' wrong-pin-999 > "$HOME/pins/wrong"
wrong_output="$(sca -d security_key openpgp_change_pin --current-pin-file "$HOME/pins/wrong" \
  --new-pin-file "$HOME/pins/user" < /dev/null 2>&1)" && fail "-d wrong user PIN exits 0"
[ -s "$HOME/.sca/log" ] || fail "-d runs wrote no log"
for pin in "$user_pin" "$admin_pin" "$new_user_pin" "$new_admin_pin" "$reset_code" wrong-pin-999; do
  grep -qF -- "$pin" "$D/stdin.log" || fail "the shim never got '$pin', so the check below proves nothing"
  grep -F -- "$pin" "$D/argv.log" && fail "PIN '$pin' on a command line"
  grep -F -- "$pin" "$HOME/.sca/log" && fail "PIN '$pin' in the log"
  [[ "$output$admin_output$reset_output$wrong_output" == *"$pin"* ]] && fail "PIN '$pin' in the output"
done

# --- two keys without --device: refused; --device must be attached
reset_state
new_card $other
printf '%s\n' $serial $other > "$D/serials"
output="$(sca security_key openpgp_change_pin "${user_args[@]}" < /dev/null 2>&1)" && fail "two keys without --device exits 0"
[[ "$output" == *"more than one"*"$serial, $other"*"--device"* ]] || fail "two keys message: $output"
assert_untouched "two keys without --device"
output="$(sca security_key openpgp_change_pin --device 99999999 "${user_args[@]}" < /dev/null 2>&1)" && \
  fail "--device not attached exits 0"
[[ "$output" == *"no security key with serial '99999999'"* ]] || fail "--device not attached message: $output"
assert_untouched "--device not attached"

# --- gpg's current card is another key: switched to the selected one, the
# other one never touched
reset_state
new_card $other
printf '%s\n' $other $serial > "$D/serials"
echo $other > "$D/current"
output="$(sca security_key openpgp_change_pin --device $serial "${user_args[@]}" < /dev/null 2>&1)"
assert_eq 0 "$?" "switch to the selected card exit code: $output"
assert_eq "$new_user_pin" "$(card user_pin)" "user PIN of the selected card"
assert_eq "$user_pin" "$(card user_pin $other)" "user PIN of the other card"
assert_eq "5 0 5" "$(card retries $other)" "counters of the other card"

# --- and if it can't be switched: refused, nothing changed on either
reset_state
new_card $other
printf '%s\n' $other $serial > "$D/serials"
echo $other > "$D/current"
output="$(SHIM_NO_SWITCH=1 sca security_key openpgp_change_pin --device $serial "${user_args[@]}" < /dev/null 2>&1)" && \
  fail "an unswitchable card exits 0"
[[ "$output" == *"serial '$other', not on the YubiKey $serial"*"nothing was changed"* ]] || \
  fail "unswitchable card message: $output"
assert_untouched "unswitchable card"
assert_eq "5 0 5" "$(card retries $other)" "counters of the other card"

# --- a gpg failure that is not a wrong PIN is reported with gpg's message
reset_state
mv "${shim_dir}/gpg" "${shim_dir}/gpg.real"
cat > "${shim_dir}/gpg" <<EOF
#!/bin/bash
if [[ " \$* " == *" --change-pin "* ]]; then
  printf '%s\n' "\$(printf '%q ' gpg "\$@")" >> "\$HOME/device/argv.log"
  cat > /dev/null
  echo "gpg: error changing the PIN: Card error" >&2
  echo "[GNUPG:] SC_OP_FAILURE"
  exit 0
fi
exec "${shim_dir}/gpg.real" "\$@"
EOF
chmod +x "${shim_dir}/gpg"
output="$(sca security_key openpgp_change_pin "${admin_args[@]}" < /dev/null 2>&1)" && \
  fail "a failing gpg exits 0"
[[ "$output" == *"gpg could not change the admin PIN (error changing the PIN: Card error)"* ]] || \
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
output="$(PATH="$noykman_path" sca security_key openpgp_change_pin "${user_args[@]}" 2>&1)" && \
  fail "openpgp_change_pin exits 0 without ykman"
[[ "$output" == *"ykman not found"*"sca install --openpgp"* ]] || fail "missing ykman message: $output"
assert_eq "" "$(cat "$D/argv.log")" "calls without the tools"

test_done
