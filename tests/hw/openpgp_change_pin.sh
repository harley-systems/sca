#!/bin/bash
################################################################################
# hardware check for sca security_key openpgp_change_pin, on the test YubiKey
# only. the fixture broker runs it (yubikey-fixture run
# tests/hw/openpgp_change_pin.sh ...); make check doesn't.
#
# it RESETS the OpenPGP applet of the key (deleting its OpenPGP keys) before
# and after, sets it up with openpgp_init, then, with PIN files, changes the
# user PIN and back, the admin PIN and back, and sets a reset code. each time
# it checks, with ykman, that the new value works, that the old one is
# rejected and that the retry counters are unchanged. a wrong current user PIN
# costs one try and says so; with one try left the change is refused and no
# PIN is tried. no PIN may appear in the output.
# no touch is needed: no key is generated and no touch policy is set.
#
# it acts only on the test key, serial 38263298, and refuses any other. every
# ykman call names it with --device. needs gpg, gpgconf, gpg-connect-agent,
# scdaemon and ykman.
# shellcheck disable=SC2015 # pass and fail always return 0
# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

test_serial=38263298
serial="${YUBIKEY_FIXTURE_SERIAL}"
if [ "$serial" != "$test_serial" ]; then
  echo "error: this check only runs on the test key $test_serial, not '$serial'." >&2
  exit 2
fi
# GnuPG is missing from images built before it was added to the Dockerfile:
# that's a skip until the image is rebuilt, not a failure
for tool in gpg gpgconf gpg-connect-agent scdaemon; do
  command -v "$tool" >/dev/null 2>&1 || [ -x "$(gpgconf --list-dirs libexecdir 2>/dev/null)/$tool" ] ||
    skip "$tool is not in the test image; rebuild it with tools/yubikey-touch/broker/install.sh"
done
for tool in ykman make; do
  command -v "$tool" >/dev/null 2>&1 || { echo "error: $tool not found." >&2; exit 2; }
done
if ! ykman list --serials | grep -qx "$serial"; then
  echo "error: the test key $serial is not attached." >&2
  exit 2
fi

# a gpg home of its own; scdaemon reaches the key through the container's
# pcscd, which would lose the key to scdaemon's own CCID driver
export HOME=/tmp/home
export GNUPGHOME="$HOME/.gnupg"
mkdir -p "$GNUPGHOME" && chmod 700 "$GNUPGHOME"
echo disable-ccid > "$GNUPGHOME/scdaemon.conf"
gpg --version | head -n 1

# build sca from the read-only /src. /tmp is mounted noexec and the build runs
# its helper scripts, so it builds in /state
repo=/state/openpgp_change_pin-src
rm -rf "$repo"
cp -r "$(cd "$(dirname "$0")/../.." && pwd)" "$repo" || { echo "error: copying the source failed." >&2; exit 2; }
make -C "$repo" >/dev/null || { echo "error: make failed." >&2; exit 2; }
sca_sh="$repo/build/sca.sh"

failures=0
fail() {
  echo "FAIL: $*" >&2
  failures=$((failures + 1))
}
pass() {
  echo "ok: $*"
}

# ykman and scdaemon can't both hold the card
yk() {
  gpgconf --kill scdaemon >/dev/null 2>&1
  ykman --device "$serial" "$@"
}

reset_applet() {
  yk openpgp reset --force >/dev/null 2>&1 || fail "ykman openpgp reset"
}

pins="$(mktemp -d)" || exit 2
chmod 700 "$pins"
trap 'reset_applet; rm -rf "$pins" "$repo"' EXIT

# the PINs are test values on a test key, so ykman may take them as arguments
user_ok() {
  yk openpgp access change-pin --pin "$1" --new-pin "$1" >/dev/null 2>&1
}
# prints "<user> <reset code> <admin>" tries remaining
counters() {
  yk openpgp info 2>/dev/null | awk -F: '
    /^PIN tries remaining/ { u = $2 }
    /^Reset code tries remaining/ { r = $2 }
    /^Admin PIN tries remaining/ { a = $2 }
    END { gsub(/[[:space:]]/, "", u); gsub(/[[:space:]]/, "", r); gsub(/[[:space:]]/, "", a); print u, r, a }'
}

admin_ok() {
  yk openpgp access change-admin-pin --admin-pin "$1" --new-admin-pin "$1" >/dev/null 2>&1
}
# the reset code sets the user PIN: the same one it already has
reset_ok() {
  yk openpgp access unblock-pin --reset-code "$1" --new-pin "$2" >/dev/null 2>&1
}

all_pins=(hw-user-111 hw-user-222 hw-admin-3333 hw-admin-4444 hw-reset-5555 hw-wrong-666)
printf '%s\n' hw-user-111 > "$pins/user"
printf '%s\n' hw-user-222 > "$pins/user2"
printf '%s\n' hw-admin-3333 > "$pins/admin"
printf '%s\n' hw-admin-4444 > "$pins/admin2"
printf '%s\n' hw-reset-5555 > "$pins/reset"
printf '%s\n' hw-wrong-666 > "$pins/wrong"

# change NAME ARGS... - runs openpgp_change_pin on the test key; passes when
# it succeeds and prints no PIN
change() {
  local name="$1" pin
  shift
  if output=$(bash "$sca_sh" security_key openpgp_change_pin --device "$serial" "$@" < /dev/null 2>&1); then
    pass "$name"
  else
    fail "$name: $output"
  fi
  echo "$output"
  for pin in "${all_pins[@]}"; do
    [[ "$output" == *"$pin"* ]] && fail "$name: a PIN in the output"
  done
}
# counters_are NAME EXPECTED
counters_are() {
  local c
  c=$(counters)
  [ "$c" = "$2" ] && pass "$1: counters '$c'" || fail "$1: counters '$c', not '$2'"
}

# 1. a factory-fresh applet, set up by openpgp_init without a reset code
reset_applet
if output=$(bash "$sca_sh" security_key openpgp_init --device "$serial" --retries 3 \
    --user-pin-file "$pins/user" --admin-pin-file "$pins/admin" < /dev/null 2>&1); then
  pass "openpgp_init"
else
  fail "openpgp_init: $output"
fi
counters_are "after openpgp_init" "3 0 3"

# 2. the user PIN, and back. the counters are read before the old PIN is tried
change "user PIN changed" --current-pin-file "$pins/user" --new-pin-file "$pins/user2"
counters_are "user PIN changed" "3 0 3"
user_ok hw-user-222 && pass "the new user PIN works" || fail "the new user PIN is rejected"
user_ok hw-user-111 && fail "the old user PIN still works" || pass "the old user PIN is rejected"
user_ok hw-user-222 || fail "the new user PIN is rejected the second time"
change "user PIN changed back" --current-pin-file "$pins/user2" --new-pin-file "$pins/user"
counters_are "user PIN changed back" "3 0 3"
user_ok hw-user-111 && pass "the user PIN is back" || fail "the user PIN is not back"

# 3. the admin PIN, and back
change "admin PIN changed" --admin --current-pin-file "$pins/admin" --new-pin-file "$pins/admin2"
counters_are "admin PIN changed" "3 0 3"
admin_ok hw-admin-4444 && pass "the new admin PIN works" || fail "the new admin PIN is rejected"
admin_ok hw-admin-3333 && fail "the old admin PIN still works" || pass "the old admin PIN is rejected"
admin_ok hw-admin-4444 || fail "the new admin PIN is rejected the second time"
change "admin PIN changed back" --admin --current-pin-file "$pins/admin2" --new-pin-file "$pins/admin"
counters_are "admin PIN changed back" "3 0 3"
admin_ok hw-admin-3333 && pass "the admin PIN is back" || fail "the admin PIN is not back"

# 4. a reset code, set with the admin PIN
change "reset code set" --reset-code --current-pin-file "$pins/admin" --new-pin-file "$pins/reset"
c=$(counters)
[ "${c#* }" != "0 3" ] && [ "${c%% *}" = 3 ] && [ "${c##* }" = 3 ] && \
  pass "reset code set: counters '$c'" || fail "reset code set: counters '$c'"
reset_ok hw-reset-5555 hw-user-111 && pass "the reset code works" || fail "the reset code is rejected"

# 5. a wrong current user PIN costs one try and says so; the right one puts
# the counter back
c_before=$(counters)
if output=$(bash "$sca_sh" security_key openpgp_change_pin --device "$serial" \
    --current-pin-file "$pins/wrong" --new-pin-file "$pins/user2" < /dev/null 2>&1); then
  fail "a wrong current user PIN exits 0: $output"
elif [[ "$output" == *"rejected the current user PIN. nothing was changed (2 user PIN tries left)"* ]]; then
  pass "a wrong current user PIN is reported with the tries left"
else
  fail "a wrong current user PIN message: $output"
fi
c=$(counters)
[ "${c%% *}" = 2 ] && pass "a wrong current user PIN costs one try ('$c_before' -> '$c')" || \
  fail "a wrong current user PIN: counters '$c_before' -> '$c'"
user_ok hw-user-111 && pass "the user PIN is unchanged by the wrong try" || \
  fail "the user PIN changed on a wrong try"
c=$(counters)
[ "${c%% *}" = 3 ] && pass "the right user PIN puts the counter back ('$c')" || \
  fail "the counter is not back: '$c'"

# 6. one user PIN try left: refused, no PIN tried
user_ok hw-wrong-666; user_ok hw-wrong-666
c_before=$(counters)
[ "${c_before%% *}" = 1 ] || fail "the user PIN counter is not 1: '$c_before'"
if output=$(bash "$sca_sh" security_key openpgp_change_pin --device "$serial" \
    --current-pin-file "$pins/user" --new-pin-file "$pins/user2" < /dev/null 2>&1); then
  fail "a change with 1 user PIN try left exits 0: $output"
elif [[ "$output" == *"1 try left"*"openpgp_unblock_pin --device $serial"*"nothing was changed"* ]]; then
  pass "a change with 1 user PIN try left is refused"
else
  fail "a change with 1 user PIN try left fails for another reason: $output"
fi
c=$(counters)
[ "$c" = "$c_before" ] && pass "counters unchanged by the refused run ('$c')" || \
  fail "counters changed by the refused run: '$c_before' -> '$c'"
user_ok hw-user-111 && pass "user PIN unchanged by the refused run" || fail "user PIN changed by the refused run"

# 7. the applet is reset on exit
echo
if [ "$failures" -gt 0 ]; then
  echo "$failures check(s) failed" >&2
  exit 1
fi
echo "all checks passed"
