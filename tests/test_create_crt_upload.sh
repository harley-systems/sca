#!/bin/bash
# create crt (and so approve) for an entity on a security key (#299): the new
# certificate is uploaded to the entity's key only when the key with its
# security_key_id is attached. the sub-ca holder signs a user's request while
# the user keeps their key, so otherwise approve neither waits for that key nor
# fails: it writes the crt, pub and pub_ssh files and prints a note on stderr.
# a self-signed certificate still goes to the key that signed it (--device).
#
# no security key is used. the reader tools are stubbed as exported shell
# functions with two keys attached (A holds the subca key, B is another key),
# yubico-piv-tool records every call, and openssl signs each pkcs11 engine call
# with the signer's key file instead, as in tests/test_sign_device.sh.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

serial_a=11111111
serial_b=22222222
engine_log="${HOME}/openssl-engine.log"
piv_log="${HOME}/yubico-piv-tool.log"
soft_keys="${HOME}/soft-keys"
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
  # an engine call is logged (module and uri), then run by the real openssl
  # with the key file of the signer (-name) in place of the engine key. the
  # locals are prefixed: openssl.ini reads ${ENV::name}, which a local 'name'
  # would shadow.
  openssl() {
    if [[ " $* " != *" -engine "* ]]; then
      command openssl "$@"
      return
    fi
    local stub_args=() stub_arg stub_uri='' stub_signer='' stub_next=''
    for stub_arg in "$@"; do
      case "${stub_next}" in
        skip ) stub_next=''; continue ;;
        keyfile ) stub_uri="${stub_arg}"; stub_next=''; continue ;;
        signer ) stub_signer="${stub_arg}"; stub_next='' ;;
      esac
      case "${stub_arg}" in
        -engine | -keyform ) stub_next=skip; continue ;;
        -keyfile ) stub_next=keyfile; continue ;;
        -name ) stub_next=signer ;;
      esac
      stub_args+=("${stub_arg}")
    done
    echo "${PKCS11_MODULE_PATH} ${stub_uri}" >> "${engine_log}"
    command openssl "${stub_args[@]}" -keyfile "${soft_keys}/${stub_signer}-key.pem"
  }
}
export serial_a serial_b engine_log piv_log soft_keys
export -f opensc-tool ykman yubico-piv-tool openssl
# no security_key_wait_timeout: a wait for an absent key would take the default
# 10 s (stdin is not a tty), which the 3 s limit below catches
unset security_key_wait_timeout

config="${HOME}/.sca/config/sca.config"
fake_ykcs11="${HOME}/libykcs11.so"
: > "${fake_ykcs11}"

# run_sca ARGS... - the built sca with stdin closed and a timeout; sets status,
# err and seconds (how long it took)
run_sca() {
  rm -f "${engine_log}" "${piv_log}"
  local start=${SECONDS}
  timeout -k 5 60 bash "${SCA}" "$@" </dev/null >/dev/null 2>"${HOME}/err"
  status=$?
  seconds=$((SECONDS - start))
  err=$(cat "${HOME}/err")
}

assert_contains() {
  [[ "$1" == *"$2"* ]] || fail "$3: '$2' not in '$1'"
}

# a software ca and subca, then both moved onto (stubbed) keys: their key
# files go to soft_keys, where only the openssl stub finds them
for args in "config create all" "config set ca test Test" "config set subca subca ops" \
  "config set user user alice" "config set ca use_security_key false" \
  "config set subca use_security_key false" "create key ca" "create csr ca" \
  "create crt ca" "create key subca" "create csr subca" "approve subca" \
  "create key user" "create csr user"; do
  # shellcheck disable=SC2086 # split on purpose
  sca ${args} >/dev/null 2>&1 || fail "setup: sca ${args}"
done
keys="${HOME}/.sca/keys/test"
mkdir -p "${soft_keys}"
mv "${keys}/private/test-ca-key.pem" "${soft_keys}/ca-key.pem" || fail "setup: moving the ca key"
mv "${keys}/ops/private/test-ops-subca-key.pem" "${soft_keys}/subca-key.pem" || fail "setup: moving the subca key"
sed -i "s|^export ykcs11_module_default=.*|export ykcs11_module_default=${fake_ykcs11}|" "${config}"
for args in "config set ca use_security_key true" "config set subca use_security_key true" \
  "config set subca security_key_id ${serial_a}" "config set user use_security_key true"; do
  # shellcheck disable=SC2086 # split on purpose
  sca ${args} >/dev/null 2>&1 || fail "setup: sca ${args}"
done
# the user's management key: the upload reads it, and it must not be printed
mgm_key=0A1B2C3D4E5F60718293A4B5C6D7E8F90A1B2C3D4E5F6071
user_dir="${keys}/ops/users/alice"
mkdir -p "${user_dir}/private"
printf '%s' "${mgm_key}" > "${user_dir}/private/test-ops-alice-yubikey-key.txt"
user_crt="${user_dir}/test-ops-alice-crt.pem"
user_pub="${user_dir}/test-ops-alice-pub.pem"
user_pub_ssh="${user_dir}/test-ops-alice-pub.ssh"

# assert_user_files NAME - approve wrote the user's crt, pub and pub_ssh
assert_user_files() {
  assert_file_exists "${user_crt}" "$1: the crt"
  assert_file_exists "${user_pub}" "$1: the pub"
  assert_file_exists "${user_pub_ssh}" "$1: the pub_ssh"
  openssl verify -CAfile "${keys}/test-ca-crt.pem" -untrusted "${keys}/ops/test-ops-subca-crt.pem" \
    "${user_crt}" >/dev/null 2>&1 || fail "$1: the user crt does not chain to the ca"
}

# assert_no_upload NAME - no certificate was imported, and nothing waited
assert_no_upload() {
  grep -q import-certificate "${piv_log}" 2>/dev/null && \
    fail "$1: the certificate was uploaded: $(cat "${piv_log}")"
  [[ "${err}" == *"please insert"* ]] && fail "$1: waited for a key: ${err}"
  [[ "${err}" == *"detected insertion"* || "${err}" == *"security_key_wait_for"* ]] && \
    fail "$1: waited for a key: ${err}"
  [ "${seconds}" -le 3 ] || fail "$1: took ${seconds} seconds"
  [[ "${err}" == *"${mgm_key}"* ]] && fail "$1: the management key is in the output"
}

# --- (a) the user's key is not attached: no wait, no upload, a note
sca config set user security_key_id 99999999 >/dev/null 2>&1 || fail "config set user security_key_id"
run_sca approve user
assert_eq 0 "${status}" "approve, user key not attached: exit status (${err})"
assert_user_files "approve, user key not attached"
note="note: user's security key (serial 99999999) is not attached, so the certificate was not uploaded. on the machine with that key, run: sca security_key upload user crt"
assert_contains "${err}" "${note}" "approve, user key not attached: the note"
assert_eq 1 "$(grep -c "^note: " <<<"${err}")" "approve, user key not attached: notes"
assert_no_upload "approve, user key not attached"
assert_contains "$(cat "${engine_log}" 2>/dev/null)" "token=YubiKey%20PIV%20%23${serial_a};" \
  "approve, user key not attached: signed on the subca's key"
[ -n "$(find "${HOME}/.sca" -name test-ops-alice-crt.pem.tgz)" ] || \
  fail "approve, user key not attached: export crt_pub_ssh did not run"

# --- (b) the user's key (B) is attached: uploaded through B's reader
sca config set user security_key_id "${serial_b}" >/dev/null 2>&1 || fail "config set user security_key_id"
run_sca approve -f user
assert_eq 0 "${status}" "approve, user key attached: exit status (${err})"
assert_user_files "approve, user key attached"
assert_contains "$(grep import-certificate "${piv_log}" 2>/dev/null)" \
  "--reader Yubico YubiKey OTP+FIDO+CCID 01 00" "approve, user key attached: the upload's reader"
[[ "${err}" == *"note: "* ]] && fail "approve, user key attached: a note: ${err}"
assert_contains "${err}" "the certificate is in slot 9a" "approve, user key attached: the pkcs11 hint"
[[ "${err}" == *"${mgm_key}"* ]] && fail "approve, user key attached: the management key is in the output"

# --- (c) no serial configured for the user: no upload, the other note
sed -i 's|^export user_security_key_id_default=.*|export user_security_key_id_default=|' "${config}"
grep -qx "export user_security_key_id_default=" "${config}" || fail "could not clear user_security_key_id_default"
run_sca approve -f user
assert_eq 0 "${status}" "approve, no user serial: exit status (${err})"
assert_user_files "approve, no user serial"
assert_contains "${err}" "note: no security key serial is configured for user, so the certificate was not uploaded. on the machine with that key, run: sca security_key upload user crt" \
  "approve, no user serial: the note"
assert_no_upload "approve, no user serial"

# --- (d) a self-signed ca on a key, with --device B: uploaded to B
run_sca create crt -f --device "${serial_b}" ca
assert_eq 0 "${status}" "create crt --device ${serial_b} ca: exit status (${err})"
assert_contains "$(cat "${engine_log}" 2>/dev/null)" "token=YubiKey%20PIV%20%23${serial_b};" \
  "create crt --device ${serial_b} ca: signed on B"
assert_contains "$(grep import-certificate "${piv_log}" 2>/dev/null)" \
  "--reader Yubico YubiKey OTP+FIDO+CCID 01 00" "create crt --device ${serial_b} ca: the upload's reader"
[[ "${err}" == *"note: "* ]] && fail "create crt --device ${serial_b} ca: a note: ${err}"

test_done
