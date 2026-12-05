#!/bin/bash
# sca security_key oath on the test key, with no touch: add the RFC 6238 test
# secret from a file and check its code against one computed here, add a URI
# with period=60 and digits=8 and check that too (the key stores it as
# 60/ID), check that a second add of either is refused, that code and delete act on exactly the name given when another
# name contains it, and that a password-protected key is refused without a
# terminal. the secret must never be in sca's output or log. the OATH
# application is reset before and after, whatever happens.
#
# not tested here: --backup-device (one test key only; the unit test covers
# it), --touch (nothing is ever touched), and typing an OATH password (no
# terminal).
# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

# shellcheck disable=SC2317 # called by the trap
cleanup() {
  yk oath reset -f >/dev/null 2>&1
  rm -rf /tmp/home
}
trap cleanup EXIT

echo "ykman: $(ykman --version)"

# sca, with a throwaway HOME
build_sca
mkdir -m 700 /tmp/home
export HOME=/tmp/home
serial="${YUBIKEY_FIXTURE_SERIAL}"

yk oath reset -f >/dev/null || fail "oath reset"
[ -z "$(yk oath accounts list)" ] || fail "accounts are left after 'oath reset'"

# the RFC 6238 SHA1 test secret ("12345678901234567890"), and another one
secret=GEZDGNBVGY3DMOJQGEZDGNBVGY3DMOJQ
other=JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP

# totp SECRET DIGITS PERIOD OFFSET - the code for now + OFFSET periods. the
# throwaway test secret on python's argv is fine here, and only here
totp() {
  python3 -c '
import base64, hashlib, hmac, struct, sys, time
key = base64.b32decode(sys.argv[1])
digits, period, offset = int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
counter = int(time.time()) // period + offset
mac = hmac.new(key, struct.pack(">Q", counter), hashlib.sha1).digest()
o = mac[-1] & 0x0f
value = (struct.unpack(">I", mac[o:o + 4])[0] & 0x7fffffff) % 10 ** digits
print(str(value).zfill(digits))
' "$@"
}

# check_code NAME SECRET DIGITS PERIOD - sca's code for NAME is the TOTP of
# SECRET for this period, or the one before or after (the call may straddle a
# boundary)
check_code() {
  local name=$1 output code
  output="$(sca security_key oath code --device "${serial}" "${name}" </dev/null 2>&1)" \
    || fail "code ${name}: ${output}"
  echo "${output}"
  code="$(printf '%s\n' "${output}" | awk 'NF { last = $NF } END { print last }')"
  [ "${output}" = "${name}  ${code}" ] || fail "code ${name} printed '${output}'"
  local offset expected=''
  for offset in -1 0 1; do
    expected="${expected} $(totp "$2" "$3" "$4" "${offset}")" || fail "computing the TOTP"
  done
  [[ " ${expected} " == *" ${code} "* ]] || fail "code ${name}: '${code}', expected one of${expected}"
}

# a base32 secret from a file, with -d: not in the output, nor in the log
(umask 077; printf '%s\n' "${secret,,}" > /tmp/home/secret.txt)
output="$(sca -d security_key oath add --device "${serial}" --secret-file /tmp/home/secret.txt \
  --issuer sca-hwtest rfc6238 </dev/null 2>&1)" || fail "add: ${output}"
echo "${output}"
case "${output,,}" in *"${secret,,}"*) fail "add printed the secret" ;; esac
grep -qiF -- "${secret}" /tmp/home/.sca/log && fail "the secret is in ~/.sca/log"
yk oath accounts list | grep -qx 'sca-hwtest:rfc6238' || fail "the account is not on the key: $(yk oath accounts list)"
check_code sca-hwtest:rfc6238 "${secret}" 6 30

# a second add is refused, and the account is kept
output="$(sca security_key oath add --device "${serial}" --secret-file /tmp/home/secret.txt \
  --issuer sca-hwtest rfc6238 </dev/null 2>&1)" && fail "a second add without -f succeeded: ${output}"
echo "${output}" | grep -q "already has the account 'sca-hwtest:rfc6238'" \
  || fail "a second add gave the wrong error: ${output}"

# a URI: 8 digits, a 60 s period, the issuer in the label
(umask 077; printf 'otpauth://totp/sca-hwtest%%3Auri?secret=%s&period=60&digits=8\n' "${other}" > /tmp/home/uri.txt)
output="$(sca security_key oath add --device "${serial}" --secret-file /tmp/home/uri.txt </dev/null 2>&1)" \
  || fail "add from a URI: ${output}"
echo "${output}"
case "${output,,}" in *"${other,,}"*) fail "add from a URI printed the secret" ;; esac
check_code sca-hwtest:uri "${other}" 8 60
# the key stores it as 60/sca-hwtest:uri: a second add is refused all the same
yk oath accounts list
output="$(sca security_key oath add --device "${serial}" --secret-file /tmp/home/uri.txt </dev/null 2>&1)" \
  && fail "a second add of the 60 s account without -f succeeded: ${output}"
echo "${output}" | grep -q "already has the account '60/sca-hwtest:uri'" \
  || fail "a second add of the 60 s account gave the wrong error: ${output}"

# list shows them all
output="$(sca security_key oath list --device "${serial}" </dev/null 2>&1)" || fail "list: ${output}"
echo "${output}"
echo "${output}" | grep -q '^2 OATH account(s) on the YubiKey' || fail "list counts wrong: ${output}"

# names that contain each other: a:b and a:bc, as ykman's queries match
# substrings. code and delete must act on exactly the name given
(umask 077; printf '%s\n' "${other}" > /tmp/home/other.txt)
sca security_key oath add --device "${serial}" --secret-file /tmp/home/secret.txt a:b </dev/null >/dev/null 2>&1 \
  || fail "adding a:b"
sca security_key oath add --device "${serial}" --secret-file /tmp/home/other.txt a:bc </dev/null >/dev/null 2>&1 \
  || fail "adding a:bc"
check_code a:b "${secret}" 6 30
check_code a:bc "${other}" 6 30
output="$(sca security_key oath delete -f --device "${serial}" a:b </dev/null 2>&1)" || fail "delete a:b: ${output}"
echo "${output}"
accounts="$(yk oath accounts list)"
printf '%s\n' "${accounts}" | grep -qx 'a:b' && fail "a:b is still on the key: ${accounts}"
printf '%s\n' "${accounts}" | grep -qx 'a:bc' || fail "deleting a:b deleted a:bc: ${accounts}"
output="$(sca security_key oath code --device "${serial}" a:b </dev/null 2>&1)" && fail "code for a deleted account succeeded: ${output}"
# the 60 s account deleted by the name without its period
output="$(sca security_key oath delete -f --device "${serial}" sca-hwtest:uri </dev/null 2>&1)" \
  || fail "delete sca-hwtest:uri: ${output}"
echo "${output}"
accounts="$(yk oath accounts list)"
printf '%s\n' "${accounts}" | grep -q 'sca-hwtest:uri' && fail "sca-hwtest:uri is still on the key: ${accounts}"
printf '%s\n' "${accounts}" | grep -qx 'sca-hwtest:rfc6238' || fail "deleting sca-hwtest:uri deleted another: ${accounts}"

# an OATH password: refused without a terminal, before anything is read
yk oath access change -n sca-hwtest-password >/dev/null || fail "setting an OATH password"
yk oath info
for mode in list "add --secret-file /tmp/home/other.txt new"; do
  # shellcheck disable=SC2086 # the mode's words are split on purpose
  output="$(sca security_key oath $mode --device "${serial}" </dev/null 2>&1)" \
    && fail "${mode} on a password-protected key without a terminal succeeded: ${output}"
  echo "${output}" | grep -q 'protected by a password' || fail "${mode} with a password: ${output}"
done

echo "PASS"
