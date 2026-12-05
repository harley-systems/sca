#!/bin/bash
# the offline sub-CA signing round trip (#314): a sub-CA host with its key on a
# YubiKey and an air-gapped root, each with its own HOME, swap the request and
# the certificate as .tgz archives on a transfer USB stick (here a folder), and
# the sub-CA host ends with a certificate that chains to the root, on its key.
# the commands are those of:
#   docs/air-gapped-operations.md › Sign Sub-CA Certificate
#   docs/procedures.md › Add New Administrator (Prepare New YubiKey, Sign
#     Sub-CA, Complete Setup)
# in the same order. they are written out here, as the doc fences mount the
# stick and use /mnt, which a test can't. the root and the sub-CA host share
# the ca name and organisation (with a space, as in tests/test_ca_flow.sh).
#
# no security key is used. the reader tools are the exported shell function
# stubs of tests/test_quick_start_subca.sh, with one key attached on the
# sub-CA host: yubico-piv-tool keeps the imported key and certificate in
# $stub_device, and openssl signs each pkcs11 engine call, and pkcs11-tool
# verify's test signature, with the key imported there. on the root
# (stub_side=root) no key is attached: every stub records its call in
# $root_tools_log and fails, and openssl runs as is unless it's asked for the
# engine.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

root_home="${HOME}/root"
subca_home="${HOME}/subca"
usb="${HOME}/usb"
mkdir -p "${root_home}" "${subca_home}" "${usb}"

stub_serial=11111111
stub_device="${subca_home}/device"
root_tools_log="${HOME}/root-tools.log"
stub_side=''
mkdir -p "${stub_device}"
: > "${root_tools_log}"
# shellcheck disable=SC2317 # the stubs are called by sca
{
  # stub_root NAME ARGS... - on the root, record the call and fail
  stub_root() {
    [ "${stub_side}" = root ] || return 1
    echo "$*" >> "${root_tools_log}"
  }
  opensc-tool() {
    stub_root opensc-tool "$@" && return 1
    [ "$1" = "--info" ] && { echo "OpenSC 0.25.0 [gcc]"; return 0; }
    [ "$1" = "--list-readers" ] || return 1
    printf 'Nr.  Card  Features  Name\n'
    printf '0    Yes             Yubico YubiKey OTP+FIDO+CCID 00 00\n'
  }
  ykman() {
    stub_root ykman "$@" && return 1
    echo "Serial number: ${stub_serial}"
  }
  yubico-piv-tool() {
    stub_root yubico-piv-tool "$@" && return 1
    [ "$1" = "--full-help" ] && { echo "--stdin-input"; return 0; }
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
    stub_root pkcs11-tool "$@" && return 1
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
    stub_root openssl "$@" && return 1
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
export stub_serial stub_device root_tools_log
export -f stub_root opensc-tool ykman yubico-piv-tool pkcs11-tool openssl
unset security_key_wait_timeout

# on SIDE ARGS... - run sca ARGS on SIDE (root or subca), with its HOME, stdin
# closed, so a prompt fails instead of waiting, and a timeout; stderr goes to
# $HOME/err. on failure report it and stop the file, so one broken step
# doesn't cascade into unrelated failures
on() {
  local side=$1 status
  shift
  HOME="${HOME}/${side}" stub_side="${side}" \
    timeout -k 5 60 bash "${SCA}" "$@" </dev/null >/dev/null 2>"${HOME}/err"
  status=$?
  [ "${status}" -eq 0 ] && return 0
  fail "${side}: sca $* exited ${status}: $(cat "${HOME}/err")"
  test_done
}

# the root: its key in a file, as in tests/test_ca_flow.sh
on root config create all
on root config set ca mycompany "My Co"
on root config set ca use_security_key false
on root create key ca
on root create csr ca
on root create crt ca

# the sub-CA host: same ca name and organisation, its key on the YubiKey
on subca config create all
on subca config set ca mycompany "My Co"
fake_ykcs11="${subca_home}/libykcs11.so"
: > "${fake_ykcs11}"
subca_config="${subca_home}/.sca/config/sca.config"
sed -i "s|^export ykcs11_module_default=.*|export ykcs11_module_default=${fake_ykcs11}|" "${subca_config}"
grep -qx "export ykcs11_module_default=${fake_ykcs11}" "${subca_config}" || fail "setting ykcs11_module_default"

# Prepare New YubiKey, on the sub-CA host
on subca config set subca newadmin "New Admin" Admin New N.A.
on subca security_key init subca
on subca create key subca
mkdir -p "${subca_home}/secret"
cp -r "${subca_home}/.sca/keys" "${subca_home}/secret/"
shred -u "${subca_home}/.sca/keys/mycompany/newadmin/private/mycompany-newadmin-subca-key.pem"
on subca create csr subca
on subca export csr subca
csr_archive="mycompany-newadmin-subca-csr.pem.tgz"
assert_file_exists "${subca_home}/.sca/transfer/${csr_archive}" "export csr subca archive"
cp "${subca_home}/.sca/transfer/${csr_archive}" "${usb}/"

# Sign Sub-CA, on the root
mkdir -p "${root_home}/.sca/transfer"
cp "${usb}"/*.tgz "${root_home}/.sca/transfer/"
on root import
assert_file_exists "${root_home}/.sca/keys/mycompany/newadmin/mycompany-newadmin-subca-csr.pem" \
  "the sub-CA request on the root"
on root display csr subca newadmin
on root approve subca newadmin
grep -q "the certificate was not uploaded" "${HOME}/err" \
  || fail "approve subca on the root: no 'not uploaded' note: $(cat "${HOME}/err")"
crt_archive="mycompany-newadmin-subca-crt.pem.tgz"
assert_file_exists "${root_home}/.sca/transfer/${crt_archive}" "approve subca archive"
cp "${root_home}/.sca/transfer/${crt_archive}" "${usb}/"

# Complete Setup, on the sub-CA host
cp "${usb}/${crt_archive}" "${subca_home}/.sca/transfer/"
on subca import
subca_keys="${subca_home}/.sca/keys/mycompany"
ca_crt="${subca_keys}/mycompany-ca-crt.pem"
subca_crt="${subca_keys}/newadmin/mycompany-newadmin-subca-crt.pem"
assert_file_exists "${ca_crt}" "the root CA certificate on the sub-CA host"
assert_file_exists "${subca_crt}" "the sub-CA certificate on the sub-CA host"
assert_succeeds openssl verify -CAfile "${ca_crt}" "${subca_crt}"
on subca security_key upload subca crt
assert_eq "$(cat "${subca_crt}")" "$(cat "${stub_device}/crt-9c.pem" 2>/dev/null)" \
  "the certificate in slot 9c"
assert_eq "$(openssl pkey -in "${stub_device}/key-9c.pem" -pubout 2>/dev/null)" \
  "$(openssl x509 -in "${subca_crt}" -noout -pubkey 2>/dev/null)" \
  "the certificate is for the key in slot 9c"
on subca security_key verify subca

# import moved the archives it found to imported/. the root's own certificate
# archive, written by approve after its import, stays where it is
assert_eq "${root_home}/.sca/transfer/${crt_archive}" \
  "$(find "${root_home}/.sca/transfer" -maxdepth 1 -name '*.tgz')" \
  "archives in the root's transfer folder"
assert_eq "" "$(find "${subca_home}/.sca/transfer" -maxdepth 1 -name '*.tgz')" \
  "archives in the sub-CA host's transfer folder"
assert_file_exists "${root_home}/.sca/transfer/imported/${csr_archive}"
assert_file_exists "${subca_home}/.sca/transfer/imported/${csr_archive}"
assert_file_exists "${subca_home}/.sca/transfer/imported/${crt_archive}"

# nothing on the root tried to reach a security key
assert_eq "" "$(cat "${root_tools_log}")" "security key tools called on the root"

test_done
