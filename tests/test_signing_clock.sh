#!/bin/bash
# signing clock check (#331): create crt, approve, create crl and revoke refuse
# to sign when the system clock is earlier than the signing CA's newest
# certificate or CRL, and change nothing. the first self-signed ca, with
# nothing issued yet, is not refused.
#
# software keys only. the tools that could reach a security key are stubbed
# to record the call and fail, as in test_create_crt_force.sh. the clock is
# faked with an exported date() function, which reaches bash "$SCA" without
# a PATH shim (/tmp may be noexec).
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

key_tools_log="${HOME}/key-tools.log"
: > "${key_tools_log}"
# shellcheck disable=SC2317 # the stubs are called by sca
{
  ykman() { echo "ykman $*" >> "${key_tools_log}"; return 1; }
  yubico-piv-tool() { echo "yubico-piv-tool $*" >> "${key_tools_log}"; return 1; }
  pkcs11-tool() { echo "pkcs11-tool $*" >> "${key_tools_log}"; return 1; }
  p11tool() { echo "p11tool $*" >> "${key_tools_log}"; return 1; }
  gpg() { echo "gpg $*" >> "${key_tools_log}"; return 1; }
}
export key_tools_log
export -f ykman yubico-piv-tool pkcs11-tool p11tool gpg

# the fake clock: an old time for the check's date call, the real date
# otherwise. every faked call is logged.
date_log="${HOME}/date.log"
# shellcheck disable=SC2317 # called by sca
fake_date() {
  if [ "$*" = "-u +%Y-%m-%d %H:%M:%S" ]; then
    echo "faked" >> "${date_log}"
    echo "2020-01-01 00:00:03"
    return 0
  fi
  command date "$@"
}
export date_log
old_clock() { eval 'date() { fake_date "$@"; }'; export -f date fake_date; }
real_clock() { unset -f date; export -n date; }

run_sca() {
  timeout -k 5 60 bash "${SCA}" "$@" </dev/null >/dev/null 2>"${HOME}/err"
  status=$?
  err=$(cat "${HOME}/err")
}

step() {
  run_sca "$@"
  [ "${status}" -eq 0 ] && return 0
  fail "sca $* exited ${status}: ${err}"
  test_done
}

sha() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }

step config create all
step config set ca test "Test Inc"
step config set subca ops Aharon Haravon Aharon A.H.
step config set service service web
step config set ca use_security_key false
step config set subca use_security_key false

# --- case 5: the first self-signed ca has nothing to predate, so even an old
# clock does not stop it
step create key ca
step create csr ca
: > "${date_log}"
old_clock
step create crt ca
real_clock
assert_eq "" "$(cat "${date_log}")" "create crt ca, fresh setup: clock read"

step create key subca
step create csr subca
step approve subca
step create key service
step create csr service
step approve service
step create crl subca

keys="${HOME}/.sca/keys/test"
subca_dir="${keys}/ops"
subca_crt="${subca_dir}/test-ops-subca-crt.pem"
service_crt="${subca_dir}/services/web/test-ops-web-crt.pem"
config="${HOME}/.sca/config/sca.config"
db="${subca_dir}/test-ops-subca-db.txt"
newcerts="${subca_dir}/newcerts"
crl="${subca_dir}/test-ops-subca-crl.pem"
crl_srl="${subca_dir}/test-ops-subca-crl-srl.txt"
assert_file_exists "${service_crt}"
assert_file_exists "${db}"
assert_file_exists "${crl}"
assert_file_exists "${crl_srl}"

# state - every file a signing could change, with its sha256
state() {
  local f
  for f in "${subca_dir}"/test-ops-subca-* "${newcerts}"/* "${crl}" "${crl_srl}" "${service_crt}" \
    "${subca_crt}" "${config}"; do
    [ -f "$f" ] && echo "$f $(sha "$f")"
  done
  find "${subca_dir}" -name '*.new' -o -name '*.bak'
}

# assert_refused NAME WHAT - the command exited 1 with the message
assert_refused() {
  assert_eq 1 "${status}" "$1: exit status"
  [[ "${err}" == *"the system clock (2020-01-01 00:00:03 UTC) is earlier than this CA's "*" ("*"). $2 signed now would be backdated. set the clock to the current UTC time (for example: sudo date -u -s 'YYYY-MM-DD HH:MM:SS') and try again."* ]] \
    || fail "$1: message: ${err}"
}

# --- case 1: the clock is before the ca's certificate
before=$(state)
old_clock
for cmd in "create crt --force service:create crt:a certificate" \
  "approve -f service:approve:a certificate" \
  "approve -f service web2:approve:a certificate" \
  "create crl subca:create crl:a CRL" \
  "revoke service:revoke:a revocation"; do
  IFS=: read -r args name what <<<"${cmd}"
  : > "${date_log}"
  read -ra argv <<<"${args}"
  run_sca "${argv[@]}"
  assert_refused "${args}" "${what}"
  [[ "${err}" == "${name}: "* ]] || fail "${args}: message does not start with '${name}: ': ${err}"
  [ -s "${date_log}" ] || fail "${args}: the fake clock was not used"
  assert_eq "${before}" "$(state)" "${args}: files changed"
done

# --- case 4: the check runs before the security key is reached
step config set subca use_security_key true
before=$(state)
: > "${key_tools_log}"
run_sca create crt --force service
assert_refused "create crt, security key" "a certificate"
assert_eq "" "$(cat "${key_tools_log}")" "create crt, security key: key tools called"
real_clock
step config set subca use_security_key false

# the crl-serial file is not created by a refused create crl either
rm -f "${crl_srl}"
old_clock
run_sca create crl subca
assert_eq 1 "${status}" "create crl, no crl serial: exit status"
[ -e "${crl_srl}" ] && fail "create crl, no crl serial: ${crl_srl} written"
real_clock
echo "01" > "${crl_srl}"

# future_openssl ARGS... - openssl ca made to date what it signs at the end
# of 2099, so sca's own files hold a time later than the real clock
# shellcheck disable=SC2317 # called by sca
future_openssl() {
  if [ "$1" = ca ]; then
    case " $* " in
      *" -gencrl "*) set -- "$@" -crl_lastupdate 20991231000000Z -crl_nextupdate 21000101000000Z ;;
      *) set -- "$@" -startdate 20991231000000Z -enddate 21000101000000Z ;;
    esac
  fi
  command openssl "$@"
}
future_clock() { eval 'openssl() { future_openssl "$@"; }'; export -f openssl future_openssl; }
present_clock() { unset -f openssl; export -n openssl; }

# --- case 3: a CRL newer than the clock, with the real clock
future_clock
step create crl subca
present_clock
before=$(state)
run_sca create crl subca
assert_eq 1 "${status}" "create crl, future CRL: exit status"
[[ "${err}" == *"is earlier than this CA's CRL (2099-12-31 00:00:00 UTC, ${crl})"* ]] \
  || fail "create crl, future CRL: message: ${err}"
assert_eq "${before}" "$(state)" "create crl, future CRL: files changed"
rm -f "${crl}"

# --- case 2: a leaf issued "later" than the clock, with the real clock
future_clock
step create crt --force service
present_clock
serial=$(openssl x509 -noout -serial -in "${service_crt}" | cut -d= -f2)
future_leaf="${newcerts}/${serial}.pem"
assert_file_exists "${future_leaf}"
before=$(state)
run_sca create crt --force service
assert_eq 1 "${status}" "create crt, future leaf: exit status"
[[ "${err}" == *"is earlier than this CA's newest certificate (2099-12-31 00:00:00 UTC, ${future_leaf})"* ]] \
  || fail "create crt, future leaf: message: ${err}"
assert_eq "${before}" "$(state)" "create crt, future leaf: files changed"

# an unreadable newcerts file is warned about and skipped, not fatal
rm -f "${future_leaf}"
echo "not a certificate" > "${newcerts}/FF.pem"
step create crt --force service
[[ "${err}" == *"warning: create crt: could not read the start date of ${newcerts}/FF.pem"* ]] \
  || fail "unreadable newcerts file: no warning: ${err}"
rm -f "${newcerts}/FF.pem"

# with a correct clock everything signs again
step approve -f service
step create crl subca
step revoke service

assert_eq "" "$(cat "${key_tools_log}")" "security key tools were called"

test_done
