#!/bin/bash
################################################################################
# helpers for tests/hw/*.sh, the hardware tests the fixture broker runs
#
# a test runs inside the broker's test container (tools/yubikey-touch/broker/),
# which sees one test key; YUBIKEY_FIXTURE_SLOT and YUBIKEY_FIXTURE_SERIAL name
# it. these tests may reset the key: never run them against a key you use.
# they never need a touch: the touch fixture is optional. make check-hw runs
# them all (tests/hw/run-all.sh), in the order of tests/hw/suite.
#
# a test exits 0 when it passes, 1 when it fails (fail), and 77 when it can't
# run on this key or image and says why (skip, the automake convention).

set -u

if [ -z "${YUBIKEY_FIXTURE_SERIAL:-}" ] || [ -z "${YUBIKEY_FIXTURE_SLOT:-}" ]; then
  echo "error: run this through the fixture broker (yubikey-fixture run ...)" >&2
  exit 2
fi

# the default PIV management key, PIN and PUK after a reset
mgmt_key="010203040506070801020304050607080102030405060708"
pin="123456"
# the FIDO2 PIN of the test key (tests/hw/fido2_ssh_preflight.sh sets it when
# none is set). never put it on a command line or in the output
# shellcheck disable=SC2034 # used by the tests that source this file
fido2_pin="123456"

# ykman, always aimed at the test key
yk() {
  ykman --device "${YUBIKEY_FIXTURE_SERIAL}" "$@"
}

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

skip() {
  echo "SKIP: $*"
  exit 77
}

# reset PIV and make a 9c key that needs the PIN once and never a touch:
# nothing in these tests can touch the key
make_key() {
  yk piv reset -f >/dev/null || fail "piv reset"
  yk piv keys generate -m "${mgmt_key}" -a ECCP256 --pin-policy once --touch-policy never \
    9c /tmp/pub.pem >/dev/null || fail "generating the 9c key"
}

# sign with the 9c key: a self-signed certificate, written to /tmp/cert.pem
sign() {
  yk piv certificates generate -m "${mgmt_key}" -P "${pin}" -s CN=fixture-sign-test 9c /tmp/pub.pem \
    && yk piv certificates export 9c /tmp/cert.pem
}
