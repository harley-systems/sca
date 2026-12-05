#!/bin/bash
################################################################################
# on a real yubikey: sca security_key fido2_init sets the FIDO2 PIN when none is
# set, leaves a set one alone without --change, names the tries left after a
# wrong current PIN, and changes the PIN with --change, there and back. every
# PIN comes from a file and reaches ykman on its stdin, which is what this
# proves: a PIN that only worked from a terminal would fail here.
#
# it leaves the key with the fixture FIDO2 PIN (fido2_pin in tests/hw/lib.sh)
# and 8 retries. it never resets FIDO2 and needs no touch. a lockout takes a
# reset, and a reset takes a touch: with fewer than 4 retries left it fails
# before trying any PIN, and it spends exactly one wrong try, which the right
# PIN after it gives back.
#
# ykman is wrapped in a shim that records its argv, then runs the real one; the
# argv log must hold none of the PINs.
#
#   yubikey-fixture run tests/hw/fido2_init.sh "$(git rev-parse HEAD)" 4

# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

umask 077
echo "ykman: $(ykman --version 2>&1 | head -n 1)"
real_ykman="$(command -v ykman)" || fail "ykman not found"

build_sca
work="$(exec_dir fido2_init)" || exit 1
export HOME="${work}/home"
mkdir -p "${HOME}" "${work}/bin" "${work}/pins"

# the ykman shim: argv to a log, then the real ykman, with stdin passed on
cat > "${work}/bin/ykman" <<EOF
#!/bin/bash
printf '%s\n' "\$*" >> "${work}/argv.log"
exec "${real_ykman}" "\$@"
EOF
chmod 700 "${work}/bin/ykman"
export PATH="${work}/bin:${PATH}"
[ "$(command -v ykman)" = "${work}/bin/ykman" ] || fail "the ykman shim is not first on PATH"

temp_pin="sca-hw-fido2-$$-7531"
wrong_pin="sca-hw-wrong-$$-0000"
printf '%s\n' "${fido2_pin}" > "${work}/pins/fixture"
printf '%s\n' "${temp_pin}" > "${work}/pins/temp"
printf '%s\n' "${wrong_pin}" > "${work}/pins/wrong"

# should a step fail with the temporary PIN set (only from step 3 on, so this
# never tries a wrong PIN), put the fixture PIN back, so the next tests and the
# probe still find it
trap '[ -f "${work}/temp_set" ] && printf "%s\n" "${temp_pin}" "${fido2_pin}" | \
  "${real_ykman}" --device "${YUBIKEY_FIXTURE_SERIAL}" fido access change-pin >/dev/null 2>&1
rm -rf "${work}"' EXIT

retries() {
  "${real_ykman}" --device "${YUBIKEY_FIXTURE_SERIAL}" fido info 2>/dev/null | \
    sed -n 's/^[[:space:]]*PIN[^0-9]*\([0-9][0-9]*\) attempt.*/\1/p' | head -n 1
}

# init STEP ARGS... - run fido2_init on the test key, its output in $out and
# its exit code in $rc
init() {
  local step="$1"
  shift
  echo "== ${step}"
  out="$(sca security_key fido2_init --device "${YUBIKEY_FIXTURE_SERIAL}" "$@" </dev/null 2>&1)"
  rc=$?
  echo "${out}"
}

echo "== ykman fido info (before)"
info="$(yk fido info 2>&1)" || fail "ykman fido info: ${info}"
echo "${info}"

# --- 1. no PIN set: fido2_init sets the fixture PIN
if printf '%s\n' "${info}" | grep -qiE 'PIN.*not set'; then
  init "set the PIN (none set)" --new-pin-file "${work}/pins/fixture"
  [ "${rc}" -eq 0 ] || fail "setting the PIN exited ${rc}"
  [[ "${out}" == *"FIDO2 PIN of the YubiKey ${YUBIKEY_FIXTURE_SERIAL} is set."* ]] || \
    fail "setting the PIN doesn't say it is set"
else
  echo "== a FIDO2 PIN was already set (the 'set' path is not exercised in this run)"
fi
before="$(retries)"
[ -n "${before}" ] || fail "no 'N attempt(s)' for the PIN in ykman fido info"
[ "${before}" -ge 4 ] || fail "only ${before} FIDO2 PIN retries are left, at least 4 needed: no PIN was tried"

# --- 2. a PIN set, no --change: exit 0, nothing tried. the argv log restarts
# here, so the no-op is checked alone; step 6 checks both logs
cp "${work}/argv.log" "${work}/argv-set.log" 2>/dev/null
: > "${work}/argv.log"
init "no --change: a no-op" --new-pin-file "${work}/pins/temp"
[ "${rc}" -eq 0 ] || fail "the no-op exited ${rc}"
[[ "${out}" == *"a FIDO2 PIN is already set"* ]] || fail "the no-op doesn't say a PIN is already set"
[ "$(retries)" = "${before}" ] || fail "the no-op changed the retries from ${before} to $(retries)"
! grep -q 'change-pin' "${work}/argv.log" || fail "the no-op ran change-pin"

# --- 3. --change, from the fixture PIN to a temporary one
init "--change to a temporary PIN" --change --current-pin-file "${work}/pins/fixture" \
  --new-pin-file "${work}/pins/temp"
[ "${rc}" -eq 0 ] || fail "--change to the temporary PIN exited ${rc}"
: > "${work}/temp_set"
[[ "${out}" == *"is changed."* ]] || fail "--change doesn't say the PIN is changed"
[ "$(retries)" = 8 ] || fail "8 retries expected after a right PIN, got $(retries)"

# --- 4. --change with a wrong current PIN: one try spent and named
init "--change with a wrong current PIN" --change --current-pin-file "${work}/pins/wrong" \
  --new-pin-file "${work}/pins/fixture"
if [ "${rc}" -eq 0 ]; then
  rm -f "${work}/temp_set"
  fail "a wrong current PIN exited 0"
fi
[[ "${out}" == *"rejected the current FIDO2 PIN (7 tries left). nothing was changed."* ]] || \
  fail "a wrong current PIN doesn't name 7 tries left"

# --- 5. --change back to the fixture PIN: the counter is back to 8
init "--change back to the fixture PIN" --change --current-pin-file "${work}/pins/temp" \
  --new-pin-file "${work}/pins/fixture"
[ "${rc}" -eq 0 ] || fail "--change back to the fixture PIN exited ${rc}"
rm -f "${work}/temp_set"
echo "== ykman fido info (after)"
yk fido info 2>&1
[ "$(retries)" = 8 ] || fail "8 retries expected at the end, got $(retries)"

# --- 6. no PIN on any ykman command line
echo "== ykman calls"
cat "${work}/argv-set.log" "${work}/argv.log" 2>/dev/null > "${work}/argv-all.log"
cat "${work}/argv-all.log"
grep -q 'fido access change-pin' "${work}/argv.log" || fail "change-pin never ran through the shim"
for p in "${fido2_pin}" "${temp_pin}" "${wrong_pin}"; do
  ! grep -qF -- "${p}" "${work}/argv-all.log" || fail "a PIN is on a ykman command line"
done
! grep -qE -- '--(new-)?pin' "${work}/argv-all.log" || fail "--pin or --new-pin on a ykman command line"

echo "PASS"
