#!/bin/bash
################################################################################
# on a real yubikey: the security_key fido2_ssh preflight reads real ykman
# output correctly. the firmware from 'ykman info' picks the key type, 'ykman
# list' counts exactly one device, and 'ykman fido info' tells whether a FIDO2
# PIN is set. none of this needs a touch.
#
# ssh-keygen needs a touch for every -sk key, and the test image has no
# OpenSSH, so ssh and ssh-keygen are stubbed: ssh-keygen records its arguments
# and writes the files it was asked for. ykman is the real one.
#
# this may set the key's FIDO2 PIN to 123456 when none is set: run it only
# through the fixture broker, against a test key:
#   yubikey-fixture run tests/hw/fido2_ssh_preflight.sh "$(git rev-parse HEAD)" 4
#
# self-contained for now; once the broker's tests/hw/lib.sh is on this branch
# it can use that instead.

set -u

if [ -z "${YUBIKEY_FIXTURE_SERIAL:-}" ]; then
  echo "error: run this through the fixture broker (yubikey-fixture run ...)" >&2
  exit 2
fi

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

yk() {
  ykman --device "${YUBIKEY_FIXTURE_SERIAL}" "$@"
}

echo "ykman: $(ykman --version 2>&1 | head -n 1)"

# the source is read-only, so sca is built in a copy, with its own HOME
work="$(mktemp -d)"
cp -r "$(cd "$(dirname "$0")/../.." && pwd)" "${work}/sca"
make -C "${work}/sca" >/dev/null || fail "building sca"
export HOME="${work}/home"
mkdir -p "${HOME}"
sca() {
  bash "${work}/sca/build/sca.sh" "$@"
}
sca config create all >/dev/null 2>&1 || fail "config create all"

ssh() {
  [ "$1" = -V ] || return 1
  echo "OpenSSH_9.6p1 Debian, OpenSSL 3.0.13 30 Jan 2024" >&2
}
# one argument per line and a "--" line after each call. -f FILE writes FILE
# and FILE.pub, -K writes one resident key pair to the current folder.
ssh-keygen() {
  printf '%s\n' "$@" -- >> "${HOME}/calls"
  local file=''
  while [ $# -gt 0 ]; do
    case "$1" in
      -f ) file=$2; shift ;;
      -K ) echo "private key" > id_ed25519_sk_rk_sca
           echo "sk-ssh-ed25519@openssh.com AAAA test" > id_ed25519_sk_rk_sca.pub
           return 0 ;;
    esac
    shift
  done
  echo "private key" > "$file"
  echo "sk-ssh-ed25519@openssh.com AAAA test" > "$file.pub"
}
export -f ssh ssh-keygen

# --- what the real ykman prints (none of it is secret)
echo "== ykman list"
ykman list 2>/dev/null
echo "== ykman info"
yk info 2>&1
echo "== ykman fido info (before)"
yk fido info 2>&1

# --- ykman list: exactly the test key
devices="$(ykman list 2>/dev/null | awk 'NF' | wc -l | tr -d ' ')"
[ "${devices}" = 1 ] || fail "ykman list shows ${devices} devices, expected 1"

# --- ykman info: the firmware parses, and picks the key type
firmware="$(yk info 2>/dev/null | sed -n 's/.*Firmware version:[[:space:]]*\([0-9.]*\).*/\1/p' | head -n 1)"
[ -n "${firmware}" ] || fail "no 'Firmware version:' line in ykman info"
if [ "$(printf '%s\n' 5.2.3 "${firmware}" | sort -V | head -n 1)" = 5.2.3 ]; then
  expected=ed25519-sk
else
  expected=ecdsa-sk
fi
echo "== create --non-resident --no-verify (needs no PIN; firmware ${firmware}, expect ${expected})"
rm -f "${HOME}/calls"
out="$(sca security_key fido2_ssh create --non-resident --no-verify --output "${work}/nr" 2>&1)"
rc=$?
echo "${out}"
[ ${rc} -eq 0 ] || fail "create --non-resident --no-verify exited ${rc}"
[[ "${out}" == *"using ${expected} (firmware ${firmware})"* ]] || \
  fail "expected 'using ${expected} (firmware ${firmware})'"
grep -qx -- "${expected}" "${HOME}/calls" || fail "ssh-keygen was not called with -t ${expected}"
! grep -qx resident "${HOME}/calls" || fail "a non-resident key was created with -O resident"

# --- ykman fido info: the PIN check. setting a PIN with --new-pin only works
# when none is set (otherwise ykman asks for the current one), which tells us
# what the preflight should have said
echo "== default create, before setting a PIN"
rm -f "${HOME}/calls"
out="$(sca security_key fido2_ssh create --output "${work}/rk1" 2>&1)"
rc=$?
echo "${out}"
if yk fido access change-pin --new-pin 123456 </dev/null >/dev/null 2>&1; then
  echo "== there was no FIDO2 PIN: the preflight must have refused"
  [ ${rc} -ne 0 ] || fail "default create passed with no FIDO2 PIN set"
  [[ "${out}" == *"no FIDO2 PIN is set"* ]] || fail "the error doesn't say that no FIDO2 PIN is set"
  [ ! -s "${HOME}/calls" ] || fail "ssh-keygen was called with no FIDO2 PIN set"
  echo "== ykman fido info (after setting the PIN to 123456)"
  yk fido info 2>&1
else
  echo "== a FIDO2 PIN was already set: the preflight must have passed"
  echo "   (the 'not set' path is not exercised on hardware in this run)"
  [ ${rc} -eq 0 ] || fail "default create failed with a FIDO2 PIN set"
fi

echo "== default create, with a PIN set"
rm -f "${HOME}/calls"
out="$(sca security_key fido2_ssh create --output "${work}/rk2" 2>&1)"
rc=$?
echo "${out}"
[ ${rc} -eq 0 ] || fail "default create exited ${rc} with a FIDO2 PIN set"
grep -qx resident "${HOME}/calls" || fail "the default create has no -O resident"
grep -qx verify-required "${HOME}/calls" || fail "the default create has no -O verify-required"
grep -qx -- "${expected}" "${HOME}/calls" || fail "ssh-keygen was not called with -t ${expected}"

echo "== restore, with a PIN set"
out="$(sca security_key fido2_ssh restore --output-dir "${work}/restored" 2>&1)"
rc=$?
echo "${out}"
[ ${rc} -eq 0 ] || fail "restore exited ${rc} with a FIDO2 PIN set"
[ -f "${work}/restored/id_ed25519_sk_rk_sca" ] || fail "restore did not move the key out"

rm -rf "${work}"
echo "PASS"
