#!/bin/bash
# the PIV section of sca security_key info on a real yubikey: the PIN and PUK
# tries, the factory default warning, a 9c key with a certificate (PIN policy
# once, touch policy never), labelled with the subca, and a key without a
# certificate in retired slot 95 (PIN and touch policy never). the info run
# spends no PIN or PUK try. nothing needs a touch.
#
# this RESETS the PIV application of the key, on exit too, pass or fail: run
# it only through the fixture broker, against a test key:
#   yubikey-fixture run tests/hw/piv_info.sh "$(git rev-parse HEAD)" 4
# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

[ "${YUBIKEY_FIXTURE_SERIAL}" = 38263298 ] || \
  fail "this resets PIV: it runs on the test key 38263298 only, not '${YUBIKEY_FIXTURE_SERIAL}'"
for tool in ykman yubico-piv-tool opensc-tool make; do
  command -v "${tool}" >/dev/null 2>&1 || skip "${tool} is not installed in the test image"
done

build_sca
work="$(exec_dir piv_info)" || exit 1
export HOME="${work}/home"
mkdir -m 700 "${HOME}"

cleanup() {
  local rc=$?
  if ! yk piv reset -f >/dev/null 2>&1; then
    echo "FAIL: cleanup: could not reset PIV" >&2
    rc=1
  fi
  exit "${rc}"
}
trap cleanup EXIT

serial="${YUBIKEY_FIXTURE_SERIAL}"

# a 9c key with a self-signed certificate, PIN once, touch never; a key alone
# in slot 95, PIN never, touch never
make_key
sign >/dev/null || fail "signing the 9c certificate"
yk piv keys generate -m "${mgmt_key}" -a ECCP256 --pin-policy never --touch-policy never \
  95 "${work}/pub95.pem" >/dev/null || fail "generating the 95 key"

sca config create all >/dev/null 2>&1 || fail "sca config create all"

# the PIN and PUK tries, as ykman reports them
tries() {
  yk piv info 2>/dev/null | sed -n 's/^\(PIN\|PUK\) tries remaining:[[:space:]]*/\1=/p'
}

before="$(tries)"
echo "tries before: $(echo "${before}" | tr '\n' ' ')"
[ "$(grep -c . <<<"${before}")" = 2 ] || fail "could not read the PIV PIN and PUK tries"

output="$(sca security_key info --device "${serial}" < /dev/null 2>&1)" || \
  { echo "${output}"; fail "security_key info exited non-zero"; }
echo "${output}"

# has LINE - the output has this line
has() {
  grep -qxF -- "$1" <<<"${output}" || fail "no line '$1'"
}

# slot HEADER - the lines of the slot under this header, up to the blank line
slot() {
  awk -v header="$1" '$0 == header { on = 1; next } on && !NF { exit } on' <<<"${output}"
}

has "PIN tries left: 3 of 3"
has "PUK tries left: 3 of 3"
has "the PIN, PUK and management key are still the factory defaults: set them with sca security_key init --device ${serial} subca"

expected="  Subject:   fixture-sign-test
  Expires:   $(openssl x509 -noout -enddate -in /tmp/cert.pem | sed 's/notAfter=//')
  Algorithm: id-ecPublicKey
  Key:       present, ECCP256
  Policies:  PIN once, touch never"
got="$(slot "Slot 9c (Digital Signature) - subca:")"
[ "${got}" = "${expected}" ] || fail "slot 9c: expected '${expected}', got '${got}'"

expected="  Certificate: none
  Key:       present, ECCP256
  Policies:  PIN never, touch never"
got="$(slot "Slot 95 (Retired Key 20):")"
[ "${got}" = "${expected}" ] || fail "slot 95: expected '${expected}', got '${got}'"

sed "/^YubiKey ${serial}$/,\$d" <<<"${output}" | grep -q 'could not\|not reported' && \
  fail "the PIV section has a 'could not' or 'not reported' line"

after="$(tries)"
echo "tries after: $(echo "${after}" | tr '\n' ' ')"
[ "${before}" = "${after}" ] || fail "the PIN or PUK tries changed"

echo "PASS"
