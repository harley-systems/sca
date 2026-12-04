#!/bin/bash
################################################################################
# hardware check for sca security_key openpgp_unblock_pin, on the test YubiKey
# only. the fixture broker runs it (yubikey-fixture run
# tests/hw/openpgp_unblock_pin.sh ...); make check doesn't.
#
# it RESETS the OpenPGP applet of the key (deleting its OpenPGP keys) before
# and after, sets it up with openpgp_init (with a reset code), blocks the user
# PIN with wrong PINs, and unblocks it with the admin PIN, then again with the
# reset code. each time it checks, with ykman, that the new user PIN works,
# that the old one is rejected and that the counter is back. last, unblocking a
# user PIN that isn't blocked is refused without --yes and changes nothing.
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
repo=/state/openpgp_unblock_pin-src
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

# block_user_pin - wrong user PINs until the counter is 0, at most 5 tries
block_user_pin() {
  local c
  for _ in 1 2 3 4 5; do
    c=$(counters)
    [ "${c%% *}" = 0 ] && break
    user_ok hw-wrong-999 && fail "the wrong user PIN works"
  done
  c=$(counters)
  [ "${c%% *}" = 0 ] && pass "user PIN blocked ('$c')" || fail "user PIN not blocked: '$c'"
}

# check_unblocked NAME OLD NEW OUTPUT - the counter is back, the new user PIN
# works and the old one doesn't, and no PIN is in the command's output
check_unblocked() {
  local name="$1" old="$2" new="$3" output="$4" c pin
  c=$(counters)
  [ "${c%% *}" -gt 0 ] 2>/dev/null && pass "$name: user PIN counter back ('$c')" || \
    fail "$name: user PIN counter: '$c'"
  user_ok "$new" && pass "$name: the new user PIN works" || fail "$name: the new user PIN is rejected"
  user_ok "$old" && fail "$name: the old user PIN still works" || pass "$name: the old user PIN is rejected"
  for pin in hw-user-111 hw-admin-2222 hw-reset-3333 hw-user-444 hw-user-555; do
    [[ "$output" == *"$pin"* ]] && fail "$name: a PIN in the output"
  done
}

printf '%s\n' hw-user-111 > "$pins/user"
printf '%s\n' hw-admin-2222 > "$pins/admin"
printf '%s\n' hw-reset-3333 > "$pins/reset"
printf '%s\n' hw-user-444 > "$pins/user2"
printf '%s\n' hw-user-555 > "$pins/user3"

# 1. a factory-fresh applet, set up by openpgp_init with a reset code
reset_applet
if output=$(bash "$sca_sh" security_key openpgp_init --device "$serial" --retries 3 \
    --user-pin-file "$pins/user" --admin-pin-file "$pins/admin" \
    --reset-code-file "$pins/reset" < /dev/null 2>&1); then
  pass "openpgp_init with a reset code"
else
  fail "openpgp_init with a reset code: $output"
fi
c=$(counters)
[ "$c" = "3 3 3" ] && pass "retry counters 3 3 3" || fail "retry counters: '$c'"

# 2. blocked, then unblocked with the admin PIN
block_user_pin
if output=$(bash "$sca_sh" security_key openpgp_unblock_pin --device "$serial" \
    --admin-pin-file "$pins/admin" --user-pin-file "$pins/user2" < /dev/null 2>&1); then
  pass "openpgp_unblock_pin with the admin PIN"
else
  fail "openpgp_unblock_pin with the admin PIN: $output"
fi
echo "$output"
check_unblocked "admin PIN" hw-user-111 hw-user-444 "$output"

# 3. blocked again, then unblocked with the reset code
block_user_pin
if output=$(bash "$sca_sh" security_key openpgp_unblock_pin --device "$serial" \
    --reset-code-file "$pins/reset" --user-pin-file "$pins/user3" < /dev/null 2>&1); then
  pass "openpgp_unblock_pin with the reset code"
else
  fail "openpgp_unblock_pin with the reset code: $output"
fi
echo "$output"
check_unblocked "reset code" hw-user-444 hw-user-555 "$output"

# 4. a user PIN that isn't blocked: refused without --yes, nothing changed
c_before=$(counters)
if output=$(bash "$sca_sh" security_key openpgp_unblock_pin --device "$serial" \
    --admin-pin-file "$pins/admin" --user-pin-file "$pins/user2" < /dev/null 2>&1); then
  fail "unblocking a user PIN that isn't blocked exits 0: $output"
elif [[ "$output" == *"not blocked"*"nothing was changed"* ]]; then
  pass "unblocking a user PIN that isn't blocked is refused"
else
  fail "unblocking a user PIN that isn't blocked fails for another reason: $output"
fi
c=$(counters)
[ "$c" = "$c_before" ] && pass "counters unchanged by the refused run ('$c')" || \
  fail "counters changed by the refused run: '$c_before' -> '$c'"
user_ok hw-user-555 && pass "user PIN unchanged by the refused run" || fail "user PIN changed by the refused run"

# 5. the applet is reset on exit
echo
if [ "$failures" -gt 0 ]; then
  echo "$failures check(s) failed" >&2
  exit 1
fi
echo "all checks passed"
