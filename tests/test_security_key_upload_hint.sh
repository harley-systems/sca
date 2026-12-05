#!/bin/bash
# security_key upload <entity> crt, and approve for an entity on a security
# key (create crt uploads its certificate): once the certificate is in the
# slot, sca prints on stderr the PKCS#11 module and the key's URI to give a TLS
# client. the URI carries no PIN and no pin-source, nothing prints a PIN, and a
# missing ykcs11 module changes the hint but not the exit status.
#
# the tools are stubbed as exported shell functions, as in
# test_security_key_secrets_argv.sh, with a PIV device kept in $HOME/device.
# the library search folders are a single empty folder, so the result doesn't
# depend on what this host has installed.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

# shellcheck disable=SC2317 # the stubs are called by sca
{
  opensc-tool() {
    [ "$1" = "--list-readers" ] || return 1
    printf 'Nr.  Card  Features  Name\n'
    printf '0    Yes             Yubico YubiKey OTP+FIDO+CCID 00 00\n'
  }
  # piv keys info/export answer from the public key in $HOME/device/pub-SLOT
  ykman() {
    if [ "$1 $3 $4" = "--device piv keys" ]; then
      [ -f "${HOME}/device/pub-$6" ] || { echo "ERROR: No key stored in slot $6." >&2; return 1; }
      case "$5" in
        info ) echo "Algorithm:              RSA2048" ;;
        export ) cat "${HOME}/device/pub-$6" ;;
      esac
      return
    fi
    echo "Serial number: 5414483"
  }
  yubico-piv-tool() {
    local action='' slot='' input='' stdin_input=false key
    while [ $# -gt 0 ]; do
      case "$1" in
        --full-help ) echo '      --stdin-input        Read sensitive values from stdin'; return 0 ;;
        --stdin-input ) stdin_input=true ;;
        -a ) action=$2; shift ;;
        -s ) slot=$2; shift ;;
        -i ) input=$2; shift ;;
        --reader ) shift ;;
      esac
      shift
    done
    case "$action" in
      import-certificate | delete-certificate )
        if [ "$stdin_input" != true ] || ! read -r key || [ "$key" != "$(cat "$HOME/device/key")" ]; then
          echo "Failed authentication" >&2
          return 1
        fi ;;
    esac
    case "$action" in
      read-certificate ) cat "$HOME/device/crt-$slot" 2>/dev/null || { echo "Failed fetching certificate." >&2; return 1; } ;;
      delete-certificate ) rm -f "$HOME/device/crt-$slot" ;;
      import-certificate ) cat "$input" > "$HOME/device/crt-$slot" ;;
      * ) return 1 ;;
    esac
  }
}
export -f opensc-tool ykman yubico-piv-tool

lib_dir="${HOME}/libs"
mkdir -p "${lib_dir}" "${HOME}/device"
export lib_dir

# run_sca ARGS... - the built sca with stdin closed and lib_dir as its only
# library search folder; sets status, out and err
run_sca() {
  # shellcheck disable=SC2016 # expanded by the inner bash
  out=$(SCA="${SCA}" timeout -k 5 60 bash -c '
    . "${SCA}"
    pkcs11_library_search_dirs() { echo "${lib_dir}"; }
    sca "$@"' run_sca "$@" </dev/null 2>"${HOME}/err")
  status=$?
  err=$(cat "${HOME}/err")
}

assert_contains() {
  [[ "$1" == *"$2"* ]] || fail "$3: '$2' not in '$1'"
}

# assert_hint MESSAGE MODULE_LINE - the hint for slot 9a, with no secret in it
assert_hint() {
  local expected="the certificate is in slot 9a. to use its key through PKCS#11:
  module: $2
  key:    pkcs11:id=%01;type=private"
  assert_contains "${err}" "${expected}" "$1: the hint"
  [[ "${out}${err}" == *"${pin}"* ]] && fail "$1: the PIN is in the output"
  [[ "${out}${err}" == *"${mgm_key}"* ]] && fail "$1: the management key is in the output"
  [[ "${out}${err}" == *pin-source* ]] && fail "$1: pin-source is in the output"
  [[ "${out}${err}" == *pin-value* ]] && fail "$1: pin-value is in the output"
}

# a software CA and sub-CA; the user's CSR from a key file, then the user is
# moved onto the (stubbed) yubikey, slot 9a, named by its serial
config="${HOME}/.sca/config/sca.config"
for args in "config create all" "config set ca test Test" "config set subca ops Ops Admin Ops O.A." \
  "config set user alice Alice Smith Alice A.S." "config set ca use_security_key false" \
  "config set subca use_security_key false" "create key ca" "create csr ca" \
  "create crt ca" "create key subca" "create csr subca" "approve subca" \
  "create key user" "create csr user" "config set user use_security_key true" \
  "config set user security_key_id 5414483"; do
  # shellcheck disable=SC2086 # split on purpose
  sca ${args} >/dev/null 2>&1 || fail "setup: sca ${args}"
done
fake_module="${HOME}/libykcs11.so"
: > "${fake_module}"
echo "export ykcs11_module=\"${fake_module}\"" >> "${config}"
pin=591736
mgm_key=0A1B2C3D4E5F60718293A4B5C6D7E8F90A1B2C3D4E5F6071
# setting VAR - the value of VAR in the loaded config and conventions
setting() {
  # shellcheck disable=SC2016 # expanded by the inner bash
  bash -c '. "$1"; . "$2"; echo "${!3}"' setting "${config}" "${HOME}/.sca/config/sca.conventions" "$1"
}
user_yubikey_pin_file="$(setting user_yubikey_pin_file)"
user_yubikey_key_file="$(setting user_yubikey_key_file)"
printf '%s' "${pin}" > "${user_yubikey_pin_file}"
printf '%s' "${mgm_key}" > "${user_yubikey_key_file}"
printf '%s' "${mgm_key}" > "${HOME}/device/key"
# the user's key is in 9a, so its certificate may go there
openssl pkey -in "$(setting user_key_file)" -pubout > "${HOME}/device/pub-9a" 2>/dev/null || \
  fail "setup: the user's public key in 9a"

# --- approve uploads the certificate, so it ends with the hint
run_sca approve user
assert_eq 0 "${status}" "exit status of approve user"
[ -s "${HOME}/device/crt-9a" ] || fail "approve user did not upload the certificate to 9a"
assert_hint "approve user" "${fake_module}"
[[ "${err}" == *"warning: could not check"* ]] && fail "approve user did not check the slot: ${err}"
[[ "${err}" == *"security_key upload"* ]] && fail "approve user asks for an upload it did itself: ${err}"

# --- upload crt over an occupied slot fails, and prints no hint
run_sca security_key upload user crt
assert_eq 1 "${status}" "exit status of upload crt into an occupied slot"
[[ "${err}" == *"to use its key through PKCS#11"* ]] && fail "a failed upload printed the hint"

# --- upload --force crt: the hint, on stderr only
run_sca security_key upload --force user crt
assert_eq 0 "${status}" "exit status of upload --force crt"
assert_hint "upload --force crt" "${fake_module}"
assert_eq "" "${out}" "stdout of upload crt"

# --- the configured module is missing: the one found in the library folders
rm -f "${fake_module}"
: > "${lib_dir}/libykcs11.so.2"
run_sca security_key upload --force user crt
assert_eq 0 "${status}" "exit status of upload crt with a ykcs11 module found by search"
assert_hint "module found by search" "${lib_dir}/libykcs11.so.2"

# --- no module anywhere: the URI anyway, the setting to fix, and exit 0
rm -f "${lib_dir}/libykcs11.so.2"
run_sca security_key upload --force user crt
assert_eq 0 "${status}" "exit status of upload crt with no ykcs11 module"
assert_hint "no module" "not found. set ykcs11_module in ${config} to the ykcs11 path"

# --- an entity on no security key: approve prints no hint
sca config set user use_security_key false >/dev/null 2>&1 || fail "config set user use_security_key false"
run_sca approve --force user
assert_eq 0 "${status}" "exit status of approve user without a security key"
[[ "${err}" == *"PKCS#11"* ]] && fail "approve without a security key printed the hint: ${err}"

test_done
