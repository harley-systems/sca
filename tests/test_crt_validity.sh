#!/bin/bash
# validity of the x509 certificates sca signs (#458). a user, host or service
# certificate is valid for crt_validity_days (820 by default: apple devices
# refuse a tls server certificate valid for more than 825 days), whichever
# entity signs it, and --days on create crt, create crt_pub_ssh and approve
# wins over the setting. the root and the subca certificates keep the
# template's 3650 days. a bad value stops before anything is signed or
# written, and a service or host certificate valid for more than 825 days
# gets a note. an existing home, with no crt_validity_days in its config and
# 3650 days under [ subca ] in its template, gets 820 days too.
#
# software keys only. the tools that could reach a security key are stubbed
# to record the call and fail, as in test_ca_flow.sh.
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

# run_sca ARGS... - the built sca with stdin closed and a timeout; sets
# status and err
run_sca() {
  timeout -k 5 60 bash "${SCA}" "$@" </dev/null >/dev/null 2>"${HOME}/err"
  status=$?
  err=$(cat "${HOME}/err")
}

# step ARGS... - run sca ARGS; on failure report it and stop the file
step() {
  run_sca "$@"
  [ "${status}" -eq 0 ] && return 0
  fail "sca $* exited ${status}: ${err}"
  test_done
}

# days CRT - notAfter - notBefore of CRT, in whole days
days() {
  local start end
  start=$(openssl x509 -in "$1" -noout -startdate | cut -d= -f2)
  end=$(openssl x509 -in "$1" -noout -enddate | cut -d= -f2)
  echo $(( ($(date -u -d "${end}" +%s) - $(date -u -d "${start}" +%s)) / 86400 ))
}

# assert_days EXPECTED CRT MESSAGE
assert_days() {
  if [ -f "$2" ]; then
    assert_eq "$1" "$(days "$2")" "$3: days"
  else
    fail "$3: $2 missing"
  fi
}

sha() { sha256sum "$1" | cut -d' ' -f1; }
baks() { find "$(dirname "$1")" -maxdepth 1 -name "$(basename "$1").*.bak" | sort; }
# snapshot - every file under ~/.sca but the log, with its sha256
snapshot() {
  find "${HOME}/.sca" -type f ! -name '*.log' -print0 | sort -z | xargs -0 sha256sum
}

note="note: this certificate is valid for more than 825 days"
config="${HOME}/.sca/config/sca.config"
keys="${HOME}/.sca/keys/test"
ca_crt="${keys}/test-ca-crt.pem"
subca_crt="${keys}/ops/test-ops-subca-crt.pem"
service_crt="${keys}/ops/services/web/test-ops-web-crt.pem"
host_crt="${keys}/ops/hosts/nas/test-ops-nas-crt.pem"
user_crt="${keys}/ops/users/alice/test-ops-alice-crt.pem"

step config create all
step config set ca test "Test Inc"
step config set subca ops Ops Admin Ops O.A.
step config set ca use_security_key false
step config set subca use_security_key false
step create key ca
step create csr ca
step create crt ca
step create key subca
step create csr subca
step approve subca
assert_days 3650 "${ca_crt}" "root certificate"
assert_days 3650 "${subca_crt}" "subca certificate"

# a fresh config: 820 days for a service, a host and a user, and no note
step request service web
assert_eq "" "${err}" "stderr of request service web"
step approve service web
assert_days 820 "${service_crt}" "service from a fresh config"
[[ "${err}" == *"${note}"* ]] && fail "approve service at the default printed the 825 day note: ${err}"
step request host nas
step approve host nas
assert_days 820 "${host_crt}" "host from a fresh config"
[[ "${err}" == *"${note}"* ]] && fail "approve host at the default printed the 825 day note: ${err}"
step request user alice "Alice Smith" Smith Alice A.S.
step approve user alice
assert_days 820 "${user_crt}" "user from a fresh config"

# the setting, from the environment and from sca.config; --days wins over it
# (create crt signs for the current user, host and service)
step config set user alice
step config set host nas
step config set service web
crt_validity_days=30 step approve --force user alice
assert_days 30 "${user_crt}" "crt_validity_days=30 in the environment"
crt_validity_days=30 step approve --force --days 10 user alice
assert_days 10 "${user_crt}" "approve --days 10 over crt_validity_days=30"
crt_validity_days=30 step create crt --force --days 12 user
assert_days 12 "${user_crt}" "create crt --days 12 over crt_validity_days=30"
crt_validity_days=30 step create crt_pub_ssh --force --days 14 user
assert_days 14 "${user_crt}" "create crt_pub_ssh --days 14 over crt_validity_days=30"
sed -i 's/^export crt_validity_days_default=820$/export crt_validity_days_default=45/' "${config}"
grep -qx 'export crt_validity_days_default=45' "${config}" \
  || fail "sca.config has no crt_validity_days_default=820 line to change"
step approve --force service web
assert_days 45 "${service_crt}" "crt_validity_days_default=45 in sca.config"
step approve --force --days 7 service web
assert_days 7 "${service_crt}" "approve --days 7 over crt_validity_days_default=45"
sed -i 's/^export crt_validity_days_default=45$/export crt_validity_days_default=820/' "${config}"

# a leaf the root signs follows the setting too, not [ ca ] default_days
crt_validity_days=40 step approve --force --sign-by ca user alice
assert_days 40 "${user_crt}" "approve --sign-by ca with crt_validity_days=40"
assert_succeeds openssl verify -CAfile "${ca_crt}" "${user_crt}"

# the setting never applies to the subca, --days does
crt_validity_days=30 step approve --force subca
assert_days 3650 "${subca_crt}" "subca with crt_validity_days=30"
step approve --force --days 1000 subca
assert_days 1000 "${subca_crt}" "approve --days 1000 subca"
step approve --force subca
assert_days 3650 "${subca_crt}" "subca after --days 1000"
# the leaves were signed by the old subca key: same key, so re-sign for the
# checks below to verify against the chain
step approve --force service web

# a service or host certificate valid for more than 825 days gets the note
step approve --force --days 900 service web
assert_days 900 "${service_crt}" "approve --days 900 service"
[[ "${err}" == *"${note}"* ]] || fail "approve --days 900 service: no 825 day note: ${err}"
step create crt --force --days 826 host
[[ "${err}" == *"${note}"* ]] || fail "create crt --days 826 host: no 825 day note: ${err}"
step create crt --force --days 825 host
[[ "${err}" == *"${note}"* ]] && fail "create crt --days 825 host printed the 825 day note: ${err}"
step create crt --force --days 900 user
[[ "${err}" == *"${note}"* ]] && fail "create crt --days 900 user printed the 825 day note: ${err}"
step approve --force service web

# a bad --days or setting: exit 1 with the message, nothing signed, written or
# backed up, and approve leaves the config as it was
step request user bob "Bob B" B Bob BB
before=$(snapshot)
service_sha=$(sha "${service_crt}")
service_baks=$(baks "${service_crt}")
# rejected SOURCE VALUE ARGS... - sca ARGS fails on VALUE for SOURCE
rejected() {
  local source=$1 value=$2
  shift 2
  run_sca "$@"
  assert_eq 1 "${status}" "exit status of sca $*"
  assert_eq "sca ${cmd}: invalid value '${value}' for ${source}. it must be a whole number of days from 1 to 999999." \
    "${err}" "stderr of sca $*"
  assert_eq "${before}" "$(snapshot)" "files under ~/.sca after sca $*"
}
cmd=approve
for value in 0 -5 abc '' 1.5 '10 ' 0010 1234567 '1;touch pwned'; do
  rejected --days "${value}" approve --force --days "${value}" service web
  rejected --days "${value}" approve --days "${value}" user bob
done
for value in 0 -5 abc 1.5; do
  crt_validity_days="${value}" rejected crt_validity_days "${value}" approve --force service web
  crt_validity_days="${value}" rejected crt_validity_days "${value}" approve user bob
done
rejected --days 0 approve --force --days 0 subca
cmd="create crt"
rejected --days 0 create crt --force --days 0 service
rejected --days '' create crt --force --days '' subca
crt_validity_days=abc rejected crt_validity_days abc create crt --force service
cmd="create crt"
rejected --days x create crt_pub_ssh --force --days x service
[ -e "${HOME}/pwned" ] || [ -e pwned ] && fail "a --days value was run as a command"
assert_eq "${service_sha}" "$(sha "${service_crt}")" "service certificate after the rejected runs"
assert_eq "${service_baks}" "$(baks "${service_crt}")" "service .bak files after the rejected runs"
[ -e "${keys}/ops/users/bob/test-ops-bob-crt.pem" ] && fail "a rejected approve created bob's certificate"
# the setting does not stop a subca, which does not use it
crt_validity_days=abc step approve --force subca
assert_days 3650 "${subca_crt}" "subca with crt_validity_days=abc"

# an existing home: a config with no crt_validity_days, and a template that
# says 3650 under [ subca ]
template="${HOME}/.sca/config/openssl_template.ini"
sed -i '/crt_validity_days/d' "${config}" "${HOME}/.sca/config/sca.conventions"
grep -q crt_validity_days "${config}" "${HOME}/.sca/config/sca.conventions" \
  && fail "crt_validity_days is still in the config"
awk '/^\[ subca \]/ { s = 1 } /^\[ / && !/^\[ subca \]/ { s = 0 }
  s && /^default_days/ { $0 = "default_days                = 3650" } { print }' \
  "${template}" > "${template}.new" && mv "${template}.new" "${template}"
step config create all
grep -A20 '^\[ subca \]' "${HOME}/.sca/config/subca.ini" | grep -qE '^default_days *= *3650$' \
  || fail "subca.ini does not have the old 3650 default_days"
step approve --force service web
assert_days 820 "${service_crt}" "service in an existing home"
step approve --force subca
assert_days 3650 "${subca_crt}" "subca in an existing home"

assert_eq "" "$(cat "${key_tools_log}")" "security key tools were called"

test_done
