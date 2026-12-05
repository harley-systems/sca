#!/bin/bash
# sca security_key init --backup on a real yubikey: the sub-CA is set up on the
# test key (init, create key, a certificate), then PIV is reset with ykman, so
# that the same key stands in for a factory-fresh backup key. init --backup
# --device puts the sub-CA's pin, puk and management key on it from the files,
# changing none of them, and a second run is refused since the key no longer
# has its defaults. the sub-CA's key and certificate then go on it with upload
# --device, and verify --device signs with them, with the pin from the file.
# touch policy never throughout: nothing can touch the key.
#
# the sub-CA's security_key_id is set to a made-up serial before --backup, so
# that the test key counts as a backup key and not the sub-CA's own.
#
# this RESETS the PIV application of the key, on exit too, pass or fail: run
# it only through the fixture broker, against a test key:
#   yubikey-fixture run tests/hw/piv_init_backup.sh "$(git rev-parse HEAD)" 4
# shellcheck source=tests/hw/lib.sh
. "$(dirname "$0")/lib.sh"

[ "${YUBIKEY_FIXTURE_SERIAL}" = 38263298 ] || \
  fail "this resets PIV: it runs on the test key 38263298 only, not '${YUBIKEY_FIXTURE_SERIAL}'"

build_sca
work="$(exec_dir piv_init_backup)" || exit 1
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

# step NAME COMMAND... - run a command with stdin closed, show its output, stop
# if it fails
step() {
  local name="$1"
  shift
  echo "== ${name}"
  "$@" < /dev/null > "${work}/out" 2>&1
  local rc=$?
  cat "${work}/out"
  [ "${rc}" -eq 0 ] || fail "${name}"
}

# the sub-CA's files, with their modes and contents, and the config
files_state() {
  find "${HOME}/.sca" -path "${HOME}/.sca/log*" -prune -o -type f -print | sort | \
    while read -r f; do echo "${f} $(stat -c '%a' "${f}") $(sha256sum < "${f}")"; done
}

defaults() {
  yk piv info 2>&1 | grep -c '^WARNING: Using default'
}

yk piv reset -f >/dev/null || fail "piv reset"

sca config create all >/dev/null 2>&1 || fail "config create all"
cat >> "${HOME}/.sca/config/sca.config" <<EOF
export subca_security_key_id=${YUBIKEY_FIXTURE_SERIAL}
export subca_yubikey_touch_policy=never
EOF

# the sub-CA, on what is for now its own key
step "security_key init subca" sca security_key init subca
step "create key subca" sca create key subca
key_file="$(find "${HOME}/.sca" -name '*-subca-key.pem')"
crt_file="$(dirname "$(dirname "${key_file}")")/$(basename "${key_file%key.pem}")crt.pem"
openssl req -x509 -new -key "${key_file}" -subj /CN=sca-piv-init-backup-test -days 1 \
  -out "${crt_file}" || fail "a certificate to upload"

# the key, reset, is now the backup key of a sub-CA whose own key is elsewhere
yk piv reset -f >/dev/null || fail "piv reset to make the backup key"
[ "$(defaults)" = 3 ] || fail "after the reset: the key does not report its three defaults: $(yk piv info 2>&1)"
echo "export subca_security_key_id=99999999" >> "${HOME}/.sca/config/sca.config"
before="$(files_state)"

step "security_key init --backup --device subca" \
  sca security_key init --backup --device "${YUBIKEY_FIXTURE_SERIAL}" subca
grep -q "sca security_key upload --device ${YUBIKEY_FIXTURE_SERIAL} subca key" "${work}/out" || \
  fail "init --backup: the next steps do not name upload --device key"
[ "$(files_state)" = "${before}" ] || fail "init --backup changed a file"
[ "$(defaults)" = 0 ] || fail "init --backup: the key still has a default: $(yk piv info 2>&1)"
echo "the key has no default pin, puk or management key, and no file changed"

# a second run: the key no longer has its defaults, and nothing is tried
echo "== security_key init --backup again"
if sca security_key init --backup --device "${YUBIKEY_FIXTURE_SERIAL}" subca \
  < /dev/null > "${work}/out" 2>&1; then
  cat "${work}/out"
  fail "a second init --backup was not refused"
fi
cat "${work}/out"
grep -q "does not have its factory" "${work}/out" || fail "second run: not refused for the defaults"
yk piv info 2>&1 | grep -q '^PIN tries remaining: *3/3' || fail "second run: spent a pin retry"
yk piv info 2>&1 | grep -q '^PUK tries remaining: *3/3' || fail "second run: spent a puk retry"
[ "$(files_state)" = "${before}" ] || fail "second run changed a file"

# the next steps init --backup printed: the key and certificate go on the
# backup key with the management key from the file, and it signs with the pin
# from the file
step "security_key upload --device subca key" \
  sca security_key upload --device "${YUBIKEY_FIXTURE_SERIAL}" subca key
step "security_key upload --device subca crt" \
  sca security_key upload --device "${YUBIKEY_FIXTURE_SERIAL}" subca crt
step "security_key verify --device subca" \
  sca security_key verify --device "${YUBIKEY_FIXTURE_SERIAL}" subca
grep -q SUCCESS "${work}/out" || fail "verify --device did not sign"

echo "PASS"
