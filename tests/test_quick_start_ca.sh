#!/bin/bash
# README Quick Start step 1 (#313): the root CA on its own YubiKey, run in
# order as the README shows it on a fresh configuration, gives no error and
# leaves a self-signed root certificate for the user's organization and
# domain. 'create key' puts the key in slot 82 and 'create crt' the
# certificate, once each, and the README's backup and delete steps work on the
# key file 'create key' leaves behind. procedures.md › Create Root CA and
# air-gapped-operations.md › Create Root CA run the same commands.
#
# the commands are read from the README's step-1 fence, so the test follows
# the doc.
#
# no security key is used. the reader tools are stubbed as exported shell
# functions with one key attached, as in tests/test_quick_start_subca.sh, but
# with the key imported into slot 82 (the ca's): yubico-piv-tool records every
# call and keeps the imported key and certificate in $HOME/device, and openssl
# signs each pkcs11 engine call, and pkcs11-tool verify's test signature, with
# that key.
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
  # verify's test signature, made with the key imported into slot 82: it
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
    command openssl dgst -sha256 -sign "${stub_device}/key-82.pem" \
      -out "${stub_out}" "${stub_in}"
  }
  # an engine call runs the real openssl with the key imported into slot 82
  # (the ca's) in place of the engine key
  openssl() {
    if [[ " $* " != *" -engine "* ]]; then
      command openssl "$@"
      return
    fi
    local stub_args=() stub_arg stub_next=''
    for stub_arg in "$@"; do
      case "${stub_next}" in
        skip ) stub_next=''; continue ;;
        key ) stub_args+=("${stub_device}/key-82.pem"); stub_next=''; continue ;;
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

readme_steps="$(fence_commands "${repo}/README.md" "### 1. Initialize Your CA")"
[ -n "${readme_steps}" ] || fail "no commands found in README.md step 1"
assert_eq "${readme_steps}" \
  "$(fence_commands "${repo}/docs/procedures.md" "### Create Root CA (Offline)" | grep -v '^sudo ')" \
  "README.md step 1 and procedures.md › Create Root CA run the same commands"
assert_eq "${readme_steps}" \
  "$(fence_commands "${repo}/docs/air-gapped-operations.md" "#### Create Root CA" | grep -v '^sudo ')" \
  "README.md step 1 and air-gapped-operations.md › Create Root CA run the same commands"

# a fresh configuration, as after installing
config="${HOME}/.sca/config/sca.config"
fake_ykcs11="${HOME}/libykcs11.so"
: > "${fake_ykcs11}"
sca config create all >/dev/null 2>&1 || fail "sca config create all"
sed -i "s|^export ykcs11_module_default=.*|export ykcs11_module_default=${fake_ykcs11}|" "${config}"
grep -qx "export ykcs11_module_default=${fake_ykcs11}" "${config}" || fail "setting ykcs11_module_default"

# step 1, as the README shows it. the placeholder is this test's name, and the
# offline storage is a folder in HOME
secret="${HOME}/secret"
mkdir -p "${secret}"
all_err=''
while IFS= read -r line; do
  line="${line//<ca>/mycompany}"
  line="${line//\/mnt\/secret/${secret}}"
  case "${line}" in
    "sca "* | "cp "* | "shred "* ) ;;
    * ) fail "step 1: a command this test doesn't know: ${line}"; continue ;;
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
  assert_eq 0 "${status}" "step 1: ${line}: exit status (${err})"
  all_err+="${err}"$'\n'
done <<<"${readme_steps}"

# a self-signed root for the user's organization and domain: not the shipped
# caps_name, and not the domain doubled (mycompany.mycompany.com)
ca_crt="${HOME}/.sca/keys/mycompany/mycompany-ca-crt.pem"
assert_file_exists "${ca_crt}" "the root CA certificate"
assert_succeeds openssl verify -CAfile "${ca_crt}" "${ca_crt}"
subject="$(openssl x509 -in "${ca_crt}" -noout -subject -nameopt multiline 2>/dev/null)"
[[ "${subject}" == *"organizationName"*"= My Company"* ]] || \
  fail "the subject's organization is not 'My Company': ${subject}"
[[ "${subject}" == *"emailAddress"*"= it@mycompany.com"* ]] || \
  fail "the subject's email is not it@mycompany.com: ${subject}"

# the key and the certificate went into slot 82 once each
assert_eq 1 "$(grep -c -- "-a import-key" "${piv_log}")" "import-key calls ($(cat "${piv_log}"))"
assert_eq 1 "$(grep -c -- "-a import-certificate" "${piv_log}")" "import-certificate calls"
assert_eq "$(cat "${ca_crt}")" "$(cat "${stub_device}/crt-82.pem" 2>/dev/null)" \
  "the certificate in slot 82"
assert_eq "$(openssl pkey -in "${stub_device}/key-82.pem" -pubout 2>/dev/null)" \
  "$(openssl x509 -in "${ca_crt}" -noout -pubkey 2>/dev/null)" \
  "the certificate is for the key in slot 82"
[[ "${all_err}" == *"was not uploaded"* ]] && fail "step 1: a 'was not uploaded' note: ${all_err}"

# the README's backup and delete steps: the key is in the backup, not on disk,
# and was gone before csr and crt (they warn when it is still there)
ca_key="${HOME}/.sca/keys/mycompany/private/mycompany-ca-key.pem"
[ -e "${ca_key}" ] && fail "the ca key file is still on disk"
backup_key="${secret}/keys/mycompany/private/mycompany-ca-key.pem"
assert_file_exists "${backup_key}" "the ca key in the offline backup"
assert_eq "$(cat "${stub_device}/key-82.pem")" "$(cat "${backup_key}" 2>/dev/null)" \
  "the backup is the key on the security key"
[[ "${all_err}" == *"also exists at"* ]] && fail "step 1: an 'also exists at' warning: ${all_err}"

# no doc keeps the old step-1 command, which config set rejects
for doc in README.md docs/procedures.md docs/air-gapped-operations.md \
  docs/demo-walkthrough.md docs/configuration.md src/config/set/help/reference.md; do
  grep -n "sca config set domain" "${repo}/${doc}" && fail "${doc}: 'sca config set domain'"
done

test_done
