#!/bin/bash
# PIV SSH on the test key with sca security_key piv_ssh: generate a 9a (user)
# key with touch policy never, check that public_key prints the key ykman
# exports from 9a, load the card into a private ssh-agent with setup --agent
# (the PIN from the user's PIN file, never on a command line or in the log),
# then sign with ssh-keygen -Y sign through the agent and verify the
# signature. a 9c key stands in for a SubCA key: setup --agent must warn that
# the agent can use it too.
#
# this RESETS the PIV application of the key, on exit too, pass or fail: run
# it only through the fixture broker, against a test key:
#   yubikey-fixture run tests/hw/piv_ssh.sh "$(git rev-parse HEAD)" 4
# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

build_sca
work="$(exec_dir piv_ssh)" || exit 1
export HOME="${work}/home"
# /tmp is noexec, and sca runs its askpass helper from TMPDIR
export TMPDIR="${work}/tmp"
mkdir -m 700 "${HOME}" "${TMPDIR}"

agent_pid=''
cleanup() {
  local rc=$?
  [ -n "${agent_pid}" ] && kill "${agent_pid}" 2>/dev/null
  if ! yk piv reset -f >/dev/null 2>&1; then
    echo "FAIL: cleanup: could not reset PIV" >&2
    rc=1
  fi
  exit "${rc}"
}
trap cleanup EXIT

# every ssh-add call sca makes is recorded with its argv, then handed to the
# real tool
export REAL_SSH_ADD ARGV_LOG="${work}/argv"
REAL_SSH_ADD="$(command -v ssh-add)" || fail "ssh-add not found"
ssh-add() {
  echo "ssh-add $*" >> "${ARGV_LOG}"
  "${REAL_SSH_ADD}" "$@"
}
export -f ssh-add

# step NAME COMMAND... - run a command, show its output, stop if it fails
step() {
  local name="$1"
  shift
  echo "== ${name}"
  "$@" > "${work}/out" 2>&1
  local rc=$?
  cat "${work}/out"
  [ "${rc}" -eq 0 ] || fail "${name}"
}

# the key type and base64 fields of an OpenSSH public key
key_fields() {
  awk '{ print $1, $2 }' "$1"
}

yk piv reset -f >/dev/null || fail "piv reset"
yk piv keys generate -m "${mgmt_key}" -a ECCP256 --pin-policy once --touch-policy never \
  9a "${work}/9a.pem" >/dev/null || fail "generating the 9a key"
# a self-signed certificate, as a user's slot holds one: ykcs11 exposes the key
# through it on any firmware
yk piv certificates generate -m "${mgmt_key}" -P "${pin}" -s CN=sca-piv-ssh-test \
  9a "${work}/9a.pem" >/dev/null || fail "a certificate for the 9a key"
yk piv keys generate -m "${mgmt_key}" -a ECCP256 --pin-policy once --touch-policy never \
  9c "${work}/9c.pem" >/dev/null || fail "generating the 9c key"

sca config create all >/dev/null 2>&1 || fail "config create all"
# an identity of its own, not the placeholders of a fresh config
sca config set ca test "Test Inc" >/dev/null 2>&1 || fail "config set ca"
sca config set subca ops Ops Admin Ops O.A. >/dev/null 2>&1 || fail "config set subca"
sca config set user alice Alice Smith Alice A.S. >/dev/null 2>&1 || fail "config set user"
pin_file="${HOME}/.sca/keys/test/ops/users/alice/private/test-ops-alice-yubikey-pin.txt"
mkdir -p "$(dirname "${pin_file}")"
(umask 077; printf '%s\n' "${pin}" > "${pin_file}")

# --- public_key is the key ykman exports from 9a
step "security_key piv_ssh public_key" sca -d security_key piv_ssh public_key -o "${work}/sca.pub"
yk piv keys export 9a "${work}/ykman.pem" >/dev/null || fail "ykman piv keys export 9a"
ssh-keygen -i -m PKCS8 -f "${work}/ykman.pem" > "${work}/ykman.pub" || fail "converting ykman's key"
cat "${work}/sca.pub"
[ "$(key_fields "${work}/sca.pub")" = "$(key_fields "${work}/ykman.pub")" ] || \
  fail "public_key is not the key in 9a"
grep -q " piv:${YUBIKEY_FIXTURE_SERIAL}:9a\$" "${work}/sca.pub" || fail "public_key comment"

# --- setup prints the module, which a private ssh-agent must be allowed to load
step "security_key piv_ssh setup" sca security_key piv_ssh setup
module="$(sed -n 's/^ *PKCS11Provider //p' "${work}/out")"
[ -f "${module}" ] || fail "setup printed no module that exists: '${module}'"
agent_args=(-s -a "${work}/agent.sock")
case "$(readlink -f "${module}")" in
  /usr/lib*/* | /usr/local/lib*/* ) ;;
  * ) agent_args+=(-P "$(dirname "$(readlink -f "${module}")")/*") ;;
esac
eval "$(ssh-agent "${agent_args[@]}")" >/dev/null || fail "starting ssh-agent"
agent_pid="${SSH_AGENT_PID}"

# --- setup --agent loads the card, and warns about the 9c key
step "security_key piv_ssh setup --agent" sca -d security_key piv_ssh setup --agent < /dev/null
grep -q "slots 9c" "${work}/out" || fail "setup --agent does not warn about the 9c key"
"${REAL_SSH_ADD}" -L > "${work}/agent.pub" || fail "ssh-add -L lists no key"
cat "${work}/agent.pub"
grep -qF -- "$(key_fields "${work}/sca.pub")" "${work}/agent.pub" || fail "the agent does not hold the 9a key"

# --- sign through the agent with the 9a key, and verify
echo "sca piv_ssh hardware test" > "${work}/data"
step "ssh-keygen -Y sign" ssh-keygen -Y sign -f "${work}/sca.pub" -n file "${work}/data"
echo "sca-piv-ssh-test namespaces=\"file\" $(key_fields "${work}/sca.pub")" > "${work}/allowed_signers"
step "ssh-keygen -Y verify" ssh-keygen -Y verify -f "${work}/allowed_signers" -I sca-piv-ssh-test \
  -n file -s "${work}/data.sig" < "${work}/data"

# --- the PIN was never on a command line or in the log
echo "== command lines"
cat "${ARGV_LOG}"
grep -q '^ssh-add -s ' "${ARGV_LOG}" || fail "sca did not run ssh-add -s"
if grep -qF -- "${pin}" "${ARGV_LOG}" "${HOME}/.sca/log"; then
  fail "the PIN is on a command line or in the log"
fi

echo "PASS"
