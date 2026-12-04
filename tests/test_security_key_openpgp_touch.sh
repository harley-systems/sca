#!/bin/bash
# security_key openpgp_key touch: sets the touch policy of one OpenPGP key or
# of all of them with ykman openpgp keys set-touch, and --show prints them; it
# reads ykman 4 and ykman 5 openpgp info; fixed and cached-fixed are refused
# before ykman runs, and a key already fixed before a PIN is sent; the first
# failure stops the run; and the admin PIN reaches ykman only on its stdin,
# never a command line, the log or the output.
#
# ykman and gpgconf are executable shims first on PATH, so that their argv is
# what ps would show. each one logs its argv to $HOME/device/argv.log, and the
# ykman shim logs the lines set-touch reads on stdin to $HOME/device/stdin.log.
# a card is a folder $HOME/device/<serial> holding its admin PIN, its tries
# left and one file per key with its policy; $HOME/device/style is the ykman
# version whose openpgp info layout the shim prints: 4, 5 (5.0 to 5.5, every
# policy after "Touch policies:") or 56 (5.6 and later, a block per key on the
# card, never att; here every key with a policy file but att is "on the card").
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

# next to the built sca rather than in TMPDIR, which may be mounted noexec
shim_dir="$(mktemp -d "$(dirname "${SCA}")/test-openpgp-touch.XXXXXX")" || exit 2
test_cleanup+=("${shim_dir}")

cat > "${shim_dir}/ykman" <<'EOF'
#!/bin/bash
D="$HOME/device"
printf '%s\n' "$(printf '%q ' ykman "$@")" >> "$D/argv.log"
if [ "$*" = "list --serials" ]; then
  cat "$D/serials"
  exit 0
fi
[ "$1" = --device ] || { echo "Error: unexpected ykman call" >&2; exit 2; }
C="$D/$2"
[ -d "$C" ] || { echo "Error: device $2 not found" >&2; exit 1; }
shift 2
label() {
  case "$1" in
    off ) echo Off ;; on ) echo On ;; fixed ) echo "On (fixed)" ;;
    cached ) echo Cached ;; cached-fixed ) echo "Cached (fixed)" ;; * ) echo "$1" ;;
  esac
}
if [ "$*" = "openpgp info" ]; then
  [ -n "${SHIM_INFO_FAILS:-}" ] && { echo "Error: Failed to connect" >&2; exit 1; }
  names=(sig "Signature key" dec "Encryption key" aut "Authentication key" att "Attestation key")
  if [ "$(cat "$D/style")" = 56 ]; then
    # ykman's pretty_print: values aligned after the longest top-level name,
    # a block per key with its name padded the same, and a blank line after it
    printf '%-27s %s\n' 'OpenPGP version:' 3.4 'Application version:' 5.4.3 \
      'PIN tries remaining:' 3 'Reset code tries remaining:' 0 \
      'Admin PIN tries remaining:' "$(cat "$C/tries")" 'Require PIN for signature:' Once \
      'KDF enabled:' False
    names[3]="Decryption key"
    for i in 0 2 4; do
      [ -f "$C/${names[$i]}" ] || continue
      printf '%-27s\n' "${names[$((i+1))]}:"
      printf '  Fingerprint:  0123 4567 89AB CDEF 0123  4567 89AB CDEF 0123 4567\n'
      printf '  Touch policy: %s\n\n' "$(label "$(cat "$C/${names[$i]}")")"
    done
  elif [ "$(cat "$D/style")" = 4 ]; then
    printf 'OpenPGP version: 3.4\nApplication version: 5.4.3\n\n'
    printf 'PIN tries remaining: 3\nReset code tries remaining: 0\nAdmin PIN tries remaining: %s\n\n' "$(cat "$C/tries")"
    echo "Touch policies"
    for i in 0 2 4 6; do
      [ -f "$C/${names[$i]}" ] && printf '%-24s%s\n' "${names[$((i+1))]}" "$(label "$(cat "$C/${names[$i]}")")"
    done
  else
    printf 'OpenPGP version:            3.4\nApplication version:        5.4.3\n'
    printf 'PIN tries remaining:        3\nReset code tries remaining: 0\nAdmin PIN tries remaining:  %s\n' "$(cat "$C/tries")"
    printf 'Require PIN for signature:  Once\nKDF enabled:                False\n'
    echo "Touch policies:"
    for i in 0 2 4 6; do
      [ -f "$C/${names[$i]}" ] && printf '  %-20s%s\n' "${names[$((i+1))]}:" "$(label "$(cat "$C/${names[$i]}")")"
    done
  fi
  exit 0
fi
if [ "$1 $2 $3 $4" = "openpgp keys set-touch -f" ] && [ $# = 6 ]; then
  key=$5 policy=$6
  IFS= read -r pin || { echo "Error: no admin PIN on stdin" >&2; exit 1; }
  printf '%s\n' "$pin" >> "$D/stdin.log"
  tries=$(cat "$C/tries")
  if [ "$pin" != "$(cat "$C/admin_pin")" ]; then
    echo $((tries - 1)) > "$C/tries"
    echo "Error: Wrong PIN" >&2
    exit 1
  fi
  [ "$key" = "${SHIM_FAIL_KEY:-}" ] && { echo "Error: set-touch failed for $key" >&2; exit 1; }
  [ -f "$C/$key" ] || { echo "Error: no such key $key" >&2; exit 1; }
  case "$(cat "$C/$key")" in
    fixed|cached-fixed ) echo "Error: touch policy is fixed" >&2; exit 1 ;;
  esac
  echo "$policy" > "$C/$key"
  echo "$tries" > "$C/tries"
  echo "${C##*/} $key $policy" >> "$D/order"
  exit 0
fi
echo "Error: unexpected ykman call" >&2
exit 2
EOF

cat > "${shim_dir}/gpgconf" <<'EOF'
#!/bin/bash
printf '%s\n' "$(printf '%q ' gpgconf "$@")" >> "$HOME/device/argv.log"
exit 0
EOF
chmod +x "${shim_dir}"/*

PATH="${shim_dir}:${PATH}"
if [ "$(command -v ykman)" != "${shim_dir}/ykman" ]; then
  echo "error: can't run the ykman shim in ${shim_dir} (noexec?)" >&2
  exit 2
fi

D="$HOME/device"
serial=38263298
other=11111111
admin_pin="admin-pin-0815"

# a card with every policy off, the given admin PIN and 3 tries; NO_ATT=1 for
# firmware before 5.2, without an attestation key
new_card() {
  mkdir -p "$D/$1"
  printf '%s\n' "$admin_pin" > "$D/$1/admin_pin"
  echo 3 > "$D/$1/tries"
  local k
  for k in sig dec aut att; do
    echo off > "$D/$1/$k"
  done
  [ -n "${NO_ATT:-}" ] && rm "$D/$1/att"
  return 0
}

reset_state() {
  rm -rf "$D" "$HOME/pins" "$HOME/.sca"
  mkdir -p "$D" "$HOME/pins" "$HOME/.sca"
  new_card $serial
  echo $serial > "$D/serials"
  echo "${1:-5}" > "$D/style"
  : > "$D/argv.log"
  : > "$D/stdin.log"
  : > "$D/order"
  printf '%s\n' "$admin_pin" > "$HOME/pins/admin"
  unset SHIM_INFO_FAILS
}

policy() {
  cat "$D/${2:-$serial}/$1"
}

touch_cmd() {
  sca security_key openpgp_key touch "$@" < /dev/null
}

pin_file=(--admin-pin-file "$HOME/pins/admin")

# assert_no_set_touch WHAT - set-touch never ran, and no PIN was sent
assert_no_set_touch() {
  grep -q 'set-touch' "$D/argv.log" && fail "$1: set-touch ran: $(cat "$D/argv.log")"
  [ -s "$D/stdin.log" ] && fail "$1: a PIN was sent"
  assert_eq "" "$(cat "$D/order")" "$1: changes"
}

# --- -h works, and lists the touch options
output="$(sca security_key openpgp_key touch -h 2>&1)" || fail "touch -h fails: $output"
[[ "$output" == *"touch_options:"*"--show"* ]] || fail "touch -h prints no touch options: $output"

# --- each key and each policy, with the exact argv, the PIN on stdin
for style in 4 5 56; do
  for key in sig dec aut att; do
    # ykman 5.6 lists no att policy, so att is refused (below)
    [ $style = 56 ] && [ $key = att ] && continue
    for pol in on cached off; do
      reset_state $style
      [ "$pol" = off ] && echo on > "$D/$serial/$key"
      output="$(touch_cmd "${pin_file[@]}" "$key" "$pol" 2>&1)"
      assert_eq 0 "$?" "touch $key $pol (ykman $style): $output"
      assert_eq "$pol" "$(policy "$key")" "touch $key $pol (ykman $style)"
      assert_eq "ykman --device $serial openpgp keys set-touch -f $key $pol " \
        "$(grep set-touch "$D/argv.log")" "touch $key $pol argv"
      assert_eq "$admin_pin" "$(cat "$D/stdin.log")" "touch $key $pol: the PIN on stdin"
      assert_eq "touch policies of the YubiKey $serial:
$key $pol" "$output" "touch $key $pol output"
    done
  done
done

# --- all sets every key, in order, one PIN per call
reset_state
output="$(touch_cmd "${pin_file[@]}" all on 2>&1)"
assert_eq 0 "$?" "touch all on: $output"
assert_eq "$serial sig on
$serial dec on
$serial aut on
$serial att on" "$(cat "$D/order")" "touch all on: changes"
assert_eq 4 "$(grep -c "^$admin_pin\$" "$D/stdin.log")" "touch all on: one PIN per call"
assert_eq "touch policies of the YubiKey $serial:
sig on
dec on
aut on
att on" "$output" "touch all on output"
# scdaemon is stopped before ykman reads the card
assert_eq "gpgconf --kill scdaemon " "$(sed -n 2p "$D/argv.log")" "scdaemon stopped before openpgp info"

# --- all on a key without an attestation key skips att; att alone is refused
NO_ATT=1 reset_state 4
output="$(touch_cmd "${pin_file[@]}" all cached 2>&1)"
assert_eq 0 "$?" "touch all without att: $output"
assert_eq "$serial sig cached
$serial dec cached
$serial aut cached" "$(cat "$D/order")" "touch all without att: changes"
: > "$D/order"; : > "$D/argv.log"; : > "$D/stdin.log"
output="$(touch_cmd "${pin_file[@]}" att on 2>&1)" && fail "touch att without att exits 0"
[[ "$output" == *"lists no touch policy for the att key"*"firmware 5.2"*"nothing was changed"* ]] || \
  fail "touch att without att message: $output"
assert_no_set_touch "touch att without att"

# --- ykman 5.6 lists only the keys on the card, and never att: all sets those,
# and any other key is refused
reset_state 56
output="$(touch_cmd "${pin_file[@]}" all on 2>&1)"
assert_eq 0 "$?" "touch all (ykman 5.6): $output"
assert_eq "$serial sig on
$serial dec on
$serial aut on" "$(cat "$D/order")" "touch all (ykman 5.6): changes"
assert_eq "touch policies of the YubiKey $serial:
sig on
dec on
aut on" "$output" "touch all (ykman 5.6) output"
reset_state 56
rm "$D/$serial"/{dec,aut}
output="$(touch_cmd "${pin_file[@]}" all cached 2>&1)"
assert_eq 0 "$?" "touch all, sig only (ykman 5.6): $output"
assert_eq "$serial sig cached" "$(cat "$D/order")" "touch all, sig only (ykman 5.6): changes"
for key in dec att; do
  : > "$D/order"; : > "$D/argv.log"; : > "$D/stdin.log"
  output="$(touch_cmd "${pin_file[@]}" $key on 2>&1)" && fail "touch $key not listed (ykman 5.6) exits 0"
  [[ "$output" == *"lists no touch policy for the $key key"*"only the keys on the card"* ]] || \
    fail "touch $key not listed (ykman 5.6) message: $output"
  assert_no_set_touch "touch $key not listed (ykman 5.6)"
done

# --- --show, from every ykman layout, with and without att, every policy
for style in 4 5 56; do
  reset_state $style
  echo fixed > "$D/$serial/sig"
  echo cached > "$D/$serial/dec"
  echo cached-fixed > "$D/$serial/aut"
  echo on > "$D/$serial/att"
  output="$(touch_cmd --show 2>&1)"
  assert_eq 0 "$?" "--show (ykman $style): $output"
  att=$'\natt on'
  [ $style = 56 ] && att=''
  assert_eq "sig fixed
dec cached
aut cached-fixed${att}" "$output" "--show (ykman $style)"
  NO_ATT=1 reset_state $style
  assert_eq "sig off
dec off
aut off" "$(touch_cmd --show 2>&1)" "--show without att (ykman $style)"
  [ -s "$D/stdin.log" ] && fail "--show sends a PIN"
done
# a block ends at the first other line, and an unknown value is shown as is
reset_state
mv "${shim_dir}/ykman" "${shim_dir}/ykman.real"
cat > "${shim_dir}/ykman" <<EOF
#!/bin/bash
if [ "\$*" = "--device $serial openpgp info" ]; then
  printf 'Touch policies:\n  Signature key:      Something New\n\nSignature key: On\n'
  exit 0
fi
exec "${shim_dir}/ykman.real" "\$@"
EOF
chmod +x "${shim_dir}/ykman"
assert_eq "sig something new" "$(touch_cmd --show 2>&1)" "--show of an unknown value"
# the same in the ykman 5.6 layout: a policy belongs to the key block it is in
cat > "${shim_dir}/ykman" <<EOF
#!/bin/bash
if [ "\$*" = "--device $serial openpgp info" ]; then
  printf 'KDF enabled:                False\nSignature key:              \n  Touch policy: Something New\n\n'
  printf 'Decryption key:\n  Fingerprint:  00\nFIPS approved: False\n  Touch policy: On\n'
  exit 0
fi
exec "${shim_dir}/ykman.real" "\$@"
EOF
assert_eq "sig something new" "$(touch_cmd --show 2>&1)" "--show of an unknown value (ykman 5.6)"
mv "${shim_dir}/ykman.real" "${shim_dir}/ykman"
# openpgp info failing, or listing no touch policies, is an error
export SHIM_INFO_FAILS=1
output="$(touch_cmd --show 2>&1)" && fail "--show exits 0 when openpgp info fails"
[[ "$output" == *"openpgp info' failed: Error: Failed to connect"* ]] || fail "openpgp info failure message: $output"
output="$(touch_cmd "${pin_file[@]}" sig on 2>&1)" && fail "touch exits 0 when openpgp info fails"
unset SHIM_INFO_FAILS
assert_no_set_touch "openpgp info failing"
reset_state
rm "$D/$serial"/{sig,dec,aut,att}
output="$(touch_cmd --show 2>&1)" && fail "--show exits 0 without touch policies"
[[ "$output" == *"lists no touch policies"*"ykman 5.6 and later"*"to_card"* ]] || \
  fail "no touch policies message: $output"

# --- fixed and cached-fixed are refused before ykman runs
for pol in fixed cached-fixed; do
  reset_state
  output="$(touch_cmd "${pin_file[@]}" sig "$pol" 2>&1)" && fail "touch sig $pol exits 0"
  [[ "$output" == *"only an OpenPGP reset"*"ykman openpgp keys set-touch sig $pol"* ]] || \
    fail "touch sig $pol message: $output"
  assert_eq "" "$(cat "$D/argv.log")" "touch sig $pol: calls"
done

# --- bad arguments are refused before ykman runs
for args in "" "sig" "sig on extra" "foo on" "sig maybe" "--show sig" "--show sig on" \
    "--show --admin-pin-file $HOME/pins/admin" "--no-such-option sig on"; do
  reset_state
  # shellcheck disable=SC2086 # split on purpose
  output="$(touch_cmd $args 2>&1)" && fail "touch '$args' exits 0"
  [[ "$output" == *"-h for help"* || "$output" == *"use sig, dec"* || "$output" == *"use on, off or cached"* ]] || \
    fail "touch '$args' message: $output"
  assert_eq "" "$(cat "$D/argv.log")" "touch '$args': calls"
done

# --- a key already fixed is refused before a PIN is sent, for it and for all
for target in sig all; do
  for current in fixed cached-fixed; do
    reset_state
    echo "$current" > "$D/$serial/sig"
    output="$(touch_cmd "${pin_file[@]}" $target off 2>&1)" && fail "touch $target off on a $current sig exits 0"
    [[ "$output" == *"the sig key is '$current'"*"only an OpenPGP reset"*"nothing was changed"* ]] || \
      fail "touch $target off on a $current sig message: $output"
    assert_no_set_touch "touch $target off on a $current sig"
  done
done

# --- the first failure stops the run, and says what was changed
reset_state
output="$(SHIM_FAIL_KEY=dec touch_cmd "${pin_file[@]}" all on 2>&1)" && fail "a failing dec exits 0"
assert_eq "$serial sig on" "$(cat "$D/order")" "a failing dec: changes"
assert_eq 2 "$(grep -c 'set-touch' "$D/argv.log")" "a failing dec: set-touch calls"
[[ "$output" == *"could not set the touch policy of the dec key: Error: set-touch failed for dec. keys already changed: sig."* ]] || \
  fail "a failing dec message: $output"

# --- a wrong admin PIN costs one try, not four
reset_state
printf '%s\n' wrong-admin-pin > "$HOME/pins/wrong"
output="$(touch_cmd --admin-pin-file "$HOME/pins/wrong" all on 2>&1)" && fail "a wrong admin PIN exits 0"
assert_eq 2 "$(cat "$D/$serial/tries")" "a wrong admin PIN: tries left"
[[ "$output" == *"Wrong PIN"*"keys already changed: none."* ]] || fail "a wrong admin PIN message: $output"

# --- no PIN file and stdin not a terminal: refused before ykman runs
reset_state
output="$(touch_cmd sig on 2>&1)" && fail "touch without a PIN file or a terminal exits 0"
[[ "$output" == *"the admin PIN is needed, but --admin-pin-file was not given and stdin is not a terminal"* ]] || \
  fail "no PIN file message: $output"
assert_eq "" "$(cat "$D/argv.log")" "no PIN file: calls"
# --show needs no PIN
assert_succeeds touch_cmd --show

# --- bad PIN files are refused before ykman runs
reset_state
: > "$HOME/pins/empty"
printf 'a\nb\n' > "$HOME/pins/two"
for file in "$HOME/pins/missing" "$HOME/pins/empty" "$HOME/pins/two"; do
  assert_fails touch_cmd --admin-pin-file "$file" sig on
done
assert_eq "" "$(cat "$D/argv.log")" "bad PIN files: calls"

# --- device selection: the shared messages
reset_state
new_card $other
printf '%s\n%s\n' $serial $other > "$D/serials"
output="$(touch_cmd "${pin_file[@]}" sig on 2>&1)" && fail "two keys without --device exits 0"
[[ "$output" == *"more than one security key is attached"*"--device SERIAL"* ]] || fail "two keys message: $output"
output="$(touch_cmd --device 99999999 "${pin_file[@]}" sig on 2>&1)" && fail "an unattached --device exits 0"
[[ "$output" == *"no security key with serial '99999999' is attached"* ]] || fail "unattached --device message: $output"
assert_no_set_touch "device selection"
output="$(touch_cmd --device $other "${pin_file[@]}" sig on 2>&1)" || fail "--device $other: $output"
assert_eq on "$(policy sig $other)" "--device $other: the other card"
assert_eq off "$(policy sig)" "--device $other: not this card"
: > "$D/serials"
output="$(touch_cmd "${pin_file[@]}" sig on 2>&1)" && fail "no key exits 0"
[[ "$output" == *"no YubiKey found"* ]] || fail "no key message: $output"

# --- no PIN in any argv, in the -d log or the output; never -a
reset_state
output="$(sca -d security_key openpgp_key touch "${pin_file[@]}" all on < /dev/null 2>&1)"
assert_eq 0 "$?" "-d run exit code: $output"
[ -s "$HOME/.sca/log" ] || fail "-d run wrote no log"
grep -q 'admin PIN (not logged)' "$HOME/.sca/log" || fail "the log does not say the PIN is not logged"
grep -qF -- "$admin_pin" "$D/stdin.log" || fail "the shim never got the PIN, so the check below proves nothing"
grep -F -- "$admin_pin" "$D/argv.log" && fail "the admin PIN on a command line"
grep -F -- "$admin_pin" "$HOME/.sca/log" && fail "the admin PIN in the log"
[[ "$output" == *"$admin_pin"* ]] && fail "the admin PIN in the output"
grep -E -- ' (-a|--admin-pin) ' "$D/argv.log" && fail "ykman was given -a/--admin-pin"

# --- a missing ykman names sca install --openpgp
reset_state
noykman_path="$HOME/bin-noykman"
mkdir -p "$noykman_path"
for tool in bash cat getopt grep awk sed wc mkdir rm; do
  ln -s "$(command -v "$tool")" "$noykman_path/$tool"
done
output="$(PATH="$noykman_path" sca security_key openpgp_key touch "${pin_file[@]}" sig on 2>&1)" && \
  fail "touch exits 0 without ykman"
[[ "$output" == *"ykman not found"*"sca install --openpgp"* ]] || fail "missing ykman message: $output"
assert_eq "" "$(cat "$D/argv.log")" "calls without ykman"

test_done
