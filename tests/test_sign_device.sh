#!/bin/bash
# signing with a yubikey when two are attached (#255): every signing command
# (create crt, approve, create csr, create crl, revoke) must name the key it
# signs with in the pkcs#11 uri (token=YubiKey PIV #<serial>, through ykcs11),
# taking it from --device, else the entity's security_key_id. with neither,
# or with a --device that isn't attached, it must stop before openssl is run
# with the engine, so no pin reaches either key. create key --device uploads to
# the named key.
#
# no security key is used: the reader tools are stubbed as exported shell
# functions with two keys attached, and openssl is stubbed to record every
# call that uses the pkcs11 engine. every other openssl call goes to the real
# openssl.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

serial_a=11111111
serial_b=22222222
engine_log="${HOME}/openssl-engine.log"
piv_log="${HOME}/yubico-piv-tool.log"
# shellcheck disable=SC2317 # the stubs are called by sca
{
  opensc-tool() {
    [ "$1" = "--list-readers" ] || return 1
    printf 'Nr.  Card  Features  Name\n'
    printf '0    Yes             Yubico YubiKey OTP+FIDO+CCID 00 00\n'
    printf '1    Yes             Yubico YubiKey OTP+FIDO+CCID 01 00\n'
  }
  ykman() {
    [ "$1" = "--reader" ] || return 1
    case "$2" in
      *" 00 00" ) echo "Serial number: ${serial_a}" ;;
      *" 01 00" ) echo "Serial number: ${serial_b}" ;;
      * ) return 1 ;;
    esac
  }
  yubico-piv-tool() {
    [ "$1" = "--full-help" ] && { echo "--stdin-input"; return 0; }
    echo "yubico-piv-tool $*" >> "${piv_log}"
    cat >/dev/null
  }
  # each engine call is one line: the module, then the -key/-keyfile uri.
  # it fails unless STUB_ENGINE_OK is set, which stops the command there.
  openssl() {
    local arg uri='' next=false
    for arg in "$@"; do
      [ "${next}" = true ] && { uri="${arg}"; next=false; }
      [ "${arg}" = "-key" ] || [ "${arg}" = "-keyfile" ] && next=true
    done
    if [[ " $* " == *" -engine "* ]]; then
      echo "${PKCS11_MODULE_PATH} ${uri}" >> "${engine_log}"
      [ -n "${STUB_ENGINE_OK:-}" ]
      return
    fi
    command openssl "$@"
  }
}
export serial_a serial_b engine_log piv_log
export -f opensc-tool ykman yubico-piv-tool openssl
export security_key_wait_timeout=1

config="${HOME}/.sca/config/sca.config"
fake_ykcs11="${HOME}/libykcs11.so"
: > "${fake_ykcs11}"

# run_sca ARGS... - the built sca with stdin closed and a timeout; sets status
# and err
run_sca() {
  rm -f "${engine_log}"
  timeout -k 5 60 bash "${SCA}" "$@" </dev/null >/dev/null 2>"${HOME}/err"
  status=$?
  err=$(cat "${HOME}/err")
}

assert_contains() {
  [[ "$1" == *"$2"* ]] || fail "$3: '$2' not in '$1'"
}

# the uri, pin-source and all, expected for the subca key on a serial
uri_on() {
  echo "pkcs11:token=YubiKey%20PIV%20%23$1;id=%02;type=private;pin-source=file:${pin_file}"
}

sca config create all >/dev/null 2>&1 || fail "config create all"
sca config set ca test "Test Inc" >/dev/null 2>&1 || fail "config set ca"
sca config set subca ops Aharon Haravon Aharon A.H. >/dev/null 2>&1 || fail "config set subca"
sca config set user alice Aharon Haravon Aharon A.H. >/dev/null 2>&1 || fail "config set user"
sed -i "s|^export ykcs11_module_default=.*|export ykcs11_module_default=${fake_ykcs11}|" "${config}"
# clear_subca_id - no key configured for the subca: only --device can choose
# one. (sca config set can't set an empty value: an empty setting falls back
# to the default.)
clear_subca_id() {
  sed -i 's|^export subca_security_key_id_default=.*|export subca_security_key_id_default=|' "${config}"
  grep -qx "export subca_security_key_id_default=" "${config}" \
    || fail "could not clear subca_security_key_id_default"
}
clear_subca_id
# the subca's pin policy is 'once': give it a pin file, so pin-source is used
pin_file="${HOME}/.sca/keys/test/ops/private/test-ops-subca-yubikey-pin.txt"
mkdir -p "$(dirname "${pin_file}")"
echo 123456 > "${pin_file}"
# revoke needs a certificate to revoke
user_crt="${HOME}/.sca/keys/test/ops/users/alice/test-ops-alice-crt.pem"
mkdir -p "$(dirname "${user_crt}")"

# the signing commands, as "name|sca arguments before the entity|entity"
commands=(
  "create crt|create crt|user"
  "approve|approve|user"
  "create csr|create csr|subca"
  "create crl|create crl|subca"
  "revoke|revoke|user"
)

for line in "${commands[@]}"; do
  IFS='|' read -r name verb entity <<<"${line}"
  read -ra verb <<<"${verb}"
  # revoke needs the certificate; create crt and approve refuse to replace it
  rm -f "${user_crt}"
  [ "${name}" = revoke ] && : > "${user_crt}"

  # --- nothing chosen: refused before any engine call
  run_sca "${verb[@]}" "${entity}"
  assert_eq 1 "${status}" "${name}, nothing chosen: exit status"
  assert_contains "${err}" "more than one security key is attached (serials: ${serial_a}, ${serial_b})" \
    "${name}, nothing chosen: message"
  [ -f "${engine_log}" ] && fail "${name}, nothing chosen: openssl ran with the engine: $(cat "${engine_log}")"

  # --- an unknown --device: refused before any engine call
  run_sca "${verb[0]}" "${verb[@]:1}" --device 1 "${entity}"
  assert_eq 1 "${status}" "${name} --device 1: exit status"
  assert_contains "${err}" "no security key with serial '1' is attached (attached: ${serial_a}, ${serial_b})." \
    "${name} --device 1: message"
  [ -f "${engine_log}" ] && fail "${name} --device 1: openssl ran with the engine: $(cat "${engine_log}")"

  # --- --device B: B's token, through ykcs11
  run_sca "${verb[0]}" "${verb[@]:1}" --device "${serial_b}" "${entity}"
  assert_eq "${fake_ykcs11} $(uri_on "${serial_b}")" "$(head -n 1 "${engine_log}" 2>/dev/null)" \
    "${name} --device ${serial_b}: module and uri"

  # --- security_key_id B: B
  sca config set subca security_key_id "${serial_b}" >/dev/null 2>&1 || fail "config set subca security_key_id"
  run_sca "${verb[@]}" "${entity}"
  assert_eq "${fake_ykcs11} $(uri_on "${serial_b}")" "$(head -n 1 "${engine_log}" 2>/dev/null)" \
    "${name}, security_key_id ${serial_b}: module and uri"

  # --- security_key_id A and --device B: --device wins
  sca config set subca security_key_id "${serial_a}" >/dev/null 2>&1 || fail "config set subca security_key_id"
  run_sca "${verb[0]}" "${verb[@]:1}" --device "${serial_b}" "${entity}"
  assert_eq "${fake_ykcs11} $(uri_on "${serial_b}")" "$(head -n 1 "${engine_log}" 2>/dev/null)" \
    "${name}, security_key_id ${serial_a} and --device ${serial_b}: module and uri"
  clear_subca_id
done

# --- create crt --force and approve -f keep the old certificate when the
# signing fails (#298): an unknown --device, and an engine call that exits 0
# but writes no certificate (the stub writes no -out)
printf -- '-----BEGIN CERTIFICATE-----\nold\n-----END CERTIFICATE-----\n' > "${user_crt}"
old_sha=$(sha256sum "${user_crt}" | cut -d' ' -f1)
for line in "create crt --force|1|" "approve -f|1|" "create crt --force|${serial_b}|1" \
  "approve -f|${serial_b}|1"; do
  IFS='|' read -r verb serial engine_ok <<<"${line}"
  read -ra verb <<<"${verb}"
  name="${verb[*]} --device ${serial}${engine_ok:+, engine writes nothing}"
  STUB_ENGINE_OK="${engine_ok}" run_sca "${verb[@]}" --device "${serial}" user
  assert_eq 1 "${status}" "${name}: exit status"
  assert_eq "${old_sha}" "$(sha256sum "${user_crt}" | cut -d' ' -f1)" "${name}: certificate sha256"
  compgen -G "${user_crt}.*.bak" >/dev/null && fail "${name}: a .bak was made: $(ls "${user_crt}".*.bak)"
  [ -e "${user_crt}.new" ] && fail "${name}: ${user_crt}.new left behind"
done

# --- revoke --device B: the regenerated crl is signed on B too
: > "${user_crt}"
STUB_ENGINE_OK=1 run_sca revoke --device "${serial_b}" user
assert_eq 0 "${status}" "revoke --device ${serial_b}, signing succeeds: exit status"
assert_eq 2 "$(wc -l < "${engine_log}" 2>/dev/null)" "revoke --device ${serial_b}: engine calls (revoke, crl)"
assert_eq "${fake_ykcs11} $(uri_on "${serial_b}")" "$(sed -n 2p "${engine_log}" 2>/dev/null)" \
  "revoke --device ${serial_b}: the crl's module and uri"

# --- create key --device B: the key is uploaded through B's reader
mgmt_file="${HOME}/.sca/keys/test/ops/private/test-ops-subca-yubikey-key.txt"
[ -f "${mgmt_file}" ] || echo 010203040506070801020304050607080102030405060708 > "${mgmt_file}"
rm -f "${piv_log}"
run_sca create key --device "${serial_b}" subca
assert_eq 0 "${status}" "create key --device ${serial_b}: exit status (${err})"
assert_contains "$(cat "${piv_log}" 2>/dev/null)" "--reader Yubico YubiKey OTP+FIDO+CCID 01 00" \
  "create key --device ${serial_b}: the reader of the upload"
run_sca create key -f subca
assert_eq 1 "${status}" "create key, nothing chosen: exit status"
assert_contains "${err}" "more than one security key is attached" "create key, nothing chosen: message"

test_done
