#!/bin/bash
# sca security_key otp_chalresp on the test key, with no touch: setup into an
# empty slot 2, a refused second setup, test (the response must be the
# HMAC-SHA1 of the challenge under the secret setup wrote), then backup of the
# same secret onto the same key, which must give the same response. slot 2 is
# deleted before and after, whatever happens.
# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

# shellcheck disable=SC2317 # called by the trap
cleanup() {
  yk otp delete -f 2 >/dev/null 2>&1
  rm -rf /state/sca /tmp/home
}
trap cleanup EXIT

echo "ykman: $(ykman --version)"

# /src is read-only and /tmp is mounted noexec, so the build's scripts can't
# run from either: build sca from a copy in /state, run it with a throwaway HOME
rm -rf /state/sca
cp -r /src /state/sca || fail "copying the checkout"
make -C /state/sca -s >/dev/null || fail "building sca"
mkdir -m 700 /tmp/home
sca() {
  HOME=/tmp/home bash /state/sca/build/sca.sh "$@"
}
serial="${YUBIKEY_FIXTURE_SERIAL}"

yk otp delete -f 2 >/dev/null 2>&1
yk otp info | grep -qx 'Slot 2: empty' || fail "slot 2 is not empty after 'otp delete'"

output="$(sca security_key otp_chalresp test --device "${serial}" 2>&1)" \
  && fail "test on an empty slot 2 succeeded: ${output}"
echo "${output}" | grep -q 'slot 2 of YubiKey .* is empty' \
  || fail "test on an empty slot 2 gave the wrong error: ${output}"

# no -f: this also checks that sca reads 'Slot 2: empty' from ykman otp info
secret_file=/tmp/home/chalresp.txt
output="$(sca security_key otp_chalresp setup --device "${serial}" --secret-file "${secret_file}" 2>&1)" \
  || fail "setup: ${output}"
echo "${output}"
secret="$(cat "${secret_file}")"
[[ "${secret}" =~ ^[0-9a-f]{40}$ ]] || fail "the secret file does not hold 40 hex characters"
case "${output}" in *"${secret}"*) fail "setup printed the secret" ;; esac
yk otp info | grep -qx 'Slot 2: programmed' || fail "slot 2 is not programmed after setup"

# sca must see 'Slot 2: programmed' and refuse without -f
output="$(sca security_key otp_chalresp setup --device "${serial}" --secret-file /tmp/home/second.txt 2>&1)" \
  && fail "a second setup without -f succeeded: ${output}"
[ ! -e /tmp/home/second.txt ] || fail "a refused setup wrote a secret file"

# test_response - run sca's test and check the response against a local HMAC
test_response() {
  local output challenge response expected
  output="$(sca security_key otp_chalresp test --device "${serial}" 2>&1)" || fail "test: ${output}"
  echo "${output}"
  challenge="$(printf '%s\n' "${output}" | awk '$1 == "challenge:" { print $2 }')"
  response="$(printf '%s\n' "${output}" | awk '$1 == "response:" { print $2 }')"
  # the throwaway test secret on python's argv is fine here, and only here
  expected="$(printf '%s' "${challenge}" | python3 -c '
import hmac, hashlib, sys
print(hmac.new(bytes.fromhex(sys.argv[1]), bytes.fromhex(sys.stdin.read()), hashlib.sha1).hexdigest())
' "${secret}")" || fail "computing the HMAC"
  [ -n "${response}" ] && [ "${response,,}" = "${expected}" ] \
    || fail "response '${response}' to challenge '${challenge}', expected '${expected}'"
}
test_response

# backup reads the same secret from the file; on this key it must give the
# same response again (-f: slot 2 is programmed)
yk otp delete -f 2 >/dev/null 2>&1
yk otp chalresp -f -g 2 >/dev/null 2>&1 || fail "programming a different secret"
output="$(sca security_key otp_chalresp backup -f --device "${serial}" --secret-file "${secret_file}" 2>&1)" \
  || fail "backup: ${output}"
echo "${output}"
test_response

echo "PASS"
