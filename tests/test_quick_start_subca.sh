#!/bin/bash
# README Quick Start step 2 (#308): the sub-CA on a YubiKey, run in order as
# the README shows it, gives no error and puts the key and the certificate on
# the key once each: 'create key' uploads the key and 'approve' the
# certificate, so the steps have no upload of their own. The key file
# 'create key' leaves behind is named on stderr, and the README's backup and
# delete steps work on it. procedures.md › Create Sub-CA (on YubiKey) runs the
# same commands.
#
# the commands are read from the README's step-2 fence, so the test follows
# the doc. step 1 is set up here as tests/test_ca_flow.sh does, with the root
# CA key in a file: the README's step 1 doesn't run 'security_key init ca'.
#
# no security key is used. the reader tools are stubbed as exported shell
# functions with one key attached, as in tests/test_create_crt_upload.sh (the
# stub variables are prefixed: sca's own locals, such as 'serial', would
# shadow them):
# yubico-piv-tool records every call and keeps the imported key and
# certificate in $HOME/device, and openssl signs each pkcs11 engine call, and
# pkcs11-tool verify's test signature, with the key imported there.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

repo="$(dirname "${tests_dir}")"
stub_serial=11111111
stub_device="${HOME}/device"
piv_log="${HOME}/yubico-piv-tool.log"
mkdir -p "${stub_device}"
# shellcheck disable=SC2317 # the stubs are called by sca
{
  opensc-tool() {
    [ "$1" = "--info" ] && { echo "OpenSC 0.25.0 [gcc]"; return 0; }
    [ "$1" = "--list-readers" ] || return 1
    printf 'Nr.  Card  Features  Name\n'
    printf '0    Yes             Yubico YubiKey OTP+FIDO+CCID 00 00\n'
  }
  ykman() { echo "Serial number: ${stub_serial}"; }
  yubico-piv-tool() {
    [ "$1" = "--full-help" ] && { echo "--stdin-input"; return 0; }
    echo "yubico-piv-tool $*" >> "${piv_log}"
    local action='' slot='' input=''
    while [ $# -gt 0 ]; do
      case "$1" in
        -a ) action=$2; shift ;;
        -s ) slot=$2; shift ;;
        -i ) input=$2; shift ;;
      esac
      shift
    done
    case "${action}" in
      read-certificate ) cat "${stub_device}/crt-${slot}.pem" 2>/dev/null; return 0 ;;
      import-key ) cp "${input}" "${stub_device}/key-${slot}.pem" ;;
      import-certificate ) cp "${input}" "${stub_device}/crt-${slot}.pem" ;;
    esac
    cat >/dev/null
  }
  # verify's test signature, made with the key imported into slot 9c: it
  # fails while the slot holds no key
  pkcs11-tool() {
    local stub_in='' stub_out=''
    while [ $# -gt 0 ]; do
      case "$1" in
        -i ) stub_in=$2; shift ;;
        -o ) stub_out=$2; shift ;;
      esac
      shift
    done
    command openssl dgst -sha256 -sign "${stub_device}/key-9c.pem" \
      -out "${stub_out}" "${stub_in}"
  }
  # an engine call runs the real openssl with the key imported into slot 9c
  # (the sub-ca's) in place of the engine key
  openssl() {
    if [[ " $* " != *" -engine "* ]]; then
      command openssl "$@"
      return
    fi
    local stub_args=() stub_arg stub_next=''
    for stub_arg in "$@"; do
      case "${stub_next}" in
        skip ) stub_next=''; continue ;;
        key ) stub_args+=("${stub_device}/key-9c.pem"); stub_next=''; continue ;;
      esac
      case "${stub_arg}" in
        -engine | -keyform ) stub_next=skip; continue ;;
        -key | -keyfile ) stub_next=key ;;
      esac
      stub_args+=("${stub_arg}")
    done
    command openssl "${stub_args[@]}"
  }
}
export stub_serial stub_device piv_log
export -f opensc-tool ykman yubico-piv-tool pkcs11-tool openssl
unset security_key_wait_timeout

# fence_commands FILE HEADING - the command lines (no comments or blank lines)
# of the first shell fence after the line HEADING in FILE
fence_commands() {
  awk -v heading="$2" '
    $0 == heading { found = 1; next }
    found && !in_fence && /^```(bash|sh)$/ { in_fence = 1; next }
    in_fence && /^```/ { exit }
    in_fence && !/^[ \t]*(#|$)/ { print }
  ' "$1"
}

readme_steps="$(fence_commands "${repo}/README.md" "### 2. Setup Sub-CA on YubiKey")"
procedures_steps="$(fence_commands "${repo}/docs/procedures.md" "### Create Sub-CA (on YubiKey)")"
[ -n "${readme_steps}" ] || fail "no commands found in README.md step 2"
assert_eq "${readme_steps}" "${procedures_steps}" \
  "README.md step 2 and procedures.md › Create Sub-CA run the same commands"

# step 1, with the root CA key in a file
config="${HOME}/.sca/config/sca.config"
fake_ykcs11="${HOME}/libykcs11.so"
: > "${fake_ykcs11}"
for args in "config create all" "config set ca mycompany" \
  "config set ca use_security_key false" "create key ca" "create csr ca" "create crt ca"; do
  # shellcheck disable=SC2086 # split on purpose
  sca ${args} >/dev/null 2>&1 || fail "step 1: sca ${args}"
done
sed -i "s|^export ykcs11_module_default=.*|export ykcs11_module_default=${fake_ykcs11}|" "${config}"
grep -qx "export ykcs11_module_default=${fake_ykcs11}" "${config}" || fail "setting ykcs11_module_default"

# step 2, as the README shows it. the placeholders are this test's names, and
# the offline storage is a folder in HOME
secret="${HOME}/secret"
mkdir -p "${secret}"
all_err=''
while IFS= read -r line; do
  line="${line//<ca>/mycompany}"
  line="${line//<subca>/admin}"
  line="${line//\/mnt\/secret/${secret}}"
  case "${line}" in
    "sca "* | "cp "* | "shred "* ) ;;
    * ) fail "step 2: a command this test doesn't know: ${line}"; continue ;;
  esac
  # shellcheck disable=SC2001 # the README's ~ is the test's HOME
  line="$(sed "s|~/|${HOME}/|g" <<<"${line}")"
  rm -f "${HOME}/err"
  # sca runs with stdin closed and a timeout, as a prompt or a wait must fail
  if [[ "${line}" == "sca "* ]]; then
    eval "timeout -k 5 60 bash \"\${SCA}\" ${line#sca }" </dev/null >/dev/null 2>"${HOME}/err"
  else
    eval "${line}" </dev/null >/dev/null 2>"${HOME}/err"
  fi
  status=$?
  err="$(cat "${HOME}/err")"
  assert_eq 0 "${status}" "step 2: ${line}: exit status (${err})"
  all_err+="${err}"$'\n'
  [ "${line}" = "sca create key subca" ] && key_note="${err}"
done <<<"${readme_steps}"

subca_key="${HOME}/.sca/keys/mycompany/admin/private/mycompany-admin-subca-key.pem"
assert_eq "note: the private key is also in ${subca_key}. back it up offline, then delete it: sca uses the copy on the security key." \
  "$(grep "^note: the private key" <<<"${key_note}")" "create key subca: the key-file note"

# the key and the certificate went onto the key once each
assert_eq 1 "$(grep -c -- "-a import-key" "${piv_log}")" "import-key calls ($(cat "${piv_log}"))"
assert_eq 1 "$(grep -c -- "-a import-certificate" "${piv_log}")" "import-certificate calls"
[[ "${all_err}" == *"was not uploaded"* ]] && fail "step 2: a 'was not uploaded' note: ${all_err}"

# the README's backup and delete steps: the key is in the backup, not on disk
[ -e "${subca_key}" ] && fail "the sub-ca key file is still on disk"
backup_key="${secret}/keys/mycompany/admin/private/mycompany-admin-subca-key.pem"
assert_file_exists "${backup_key}" "the sub-ca key in the offline backup"
assert_eq "$(cat "${stub_device}/key-9c.pem")" "$(cat "${backup_key}" 2>/dev/null)" \
  "the backup is the key on the security key"

# the certificate on the key is the one approve wrote, and chains to the root
subca_crt="${HOME}/.sca/keys/mycompany/admin/mycompany-admin-subca-crt.pem"
assert_eq "$(cat "${subca_crt}")" "$(cat "${stub_device}/crt-9c.pem" 2>/dev/null)" \
  "the certificate in slot 9c"
assert_succeeds openssl verify -CAfile "${HOME}/.sca/keys/mycompany/mycompany-ca-crt.pem" "${subca_crt}"
assert_eq "$(openssl pkey -in "${stub_device}/key-9c.pem" -pubout 2>/dev/null)" \
  "$(openssl x509 -in "${subca_crt}" -noout -pubkey 2>/dev/null)" \
  "the certificate is for the key in slot 9c"

# the upload the steps used to end with now fails: the slot is taken
timeout -k 5 60 bash "${SCA}" security_key upload subca crt </dev/null >/dev/null 2>"${HOME}/err" \
  && fail "upload subca crt after approve succeeded"
grep -q "already contains a certificate" "${HOME}/err" || \
  fail "upload subca crt after approve: $(cat "${HOME}/err")"

test_done
