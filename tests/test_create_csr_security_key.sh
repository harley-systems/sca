#!/bin/bash
# create csr with a security key: the engine call must be a valid 'openssl req'
# command line (-key, not -keyfile, which only 'openssl ca' has), must load the
# configured ykcs11 module for a yubikey (opensc hides a piv key until its slot
# holds a certificate, which a csr never has) and name the key's token by its
# serial, load the opensc module for any other token, and search this host's
# library folders when the configured module is missing. when openssl fails
# sca must report openssl's own stderr, redacted, rather than only "error
# while running the openssl command". the key file path must report it too.
#
# no security key is used: the reader tools are stubbed as exported shell
# functions, and openssl is stubbed to record and fail any call that uses the
# pkcs11 engine. every other openssl call goes to the real openssl. the
# library search folders are a single fake folder, so the result doesn't depend
# on what this host has installed.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

openssl_log="${HOME}/openssl-engine.log"
# shellcheck disable=SC2317 # the stubs are called by sca
{
  opensc-tool() {
    [ "$1" = "--serial" ] && { echo "00 11 22 33 44 55"; return 0; }
    [ "$1" = "--list-readers" ] || return 1
    printf 'Nr.  Card  Features  Name\n'
    printf '0    Yes             Yubico YubiKey OTP+FIDO+CCID 00 00\n'
  }
  ykman() { echo "Serial number: 5414483"; }
  p11tool() { return 0; }
  openssl() {
    local arg
    for arg in "$@"; do
      if [ "${arg}" = "-engine" ]; then
        {
          echo "PKCS11_MODULE_PATH=${PKCS11_MODULE_PATH}"
          printf '%s\n' "$@"
        } > "${openssl_log}"
        echo "stub-openssl-marker: req: Multiple digest or unknown options" >&2
        echo "stub-openssl-secret: pin-value=123456" >&2
        return 1
      fi
    done
    command openssl "$@"
  }
}
export openssl_log
export -f opensc-tool ykman p11tool openssl

config="${HOME}/.sca/config/sca.config"
fake_module="${HOME}/libykcs11.so"
fake_opensc_module="${HOME}/opensc-pkcs11.so"
: > "${fake_module}"
: > "${fake_opensc_module}"

lib_dir="${HOME}/libs"
mkdir -p "${lib_dir}"
export lib_dir

# run_sca ARGS... - the built sca with stdin closed, a timeout and lib_dir as
# its only library search folder; sets status, out and err
run_sca() {
  # shellcheck disable=SC2016 # expanded by the inner bash
  out=$(SCA="${SCA}" TMPDIR="${HOME}/tmp" timeout -k 5 60 bash -c '
    . "${SCA}"
    pkcs11_library_search_dirs() { echo "${lib_dir}"; }
    sca "$@"' run_sca "$@" </dev/null 2>"${HOME}/err")
  status=$?
  err=$(cat "${HOME}/err")
}

assert_contains() {
  [[ "$1" == *"$2"* ]] || fail "$3: '$2' not in '$1'"
}

mkdir -p "${HOME}/tmp"
sca config create all >/dev/null 2>&1 || fail "config create all"
sca config set ca test "Test Inc" >/dev/null 2>&1 || fail "config set ca"
sca config set user alice Alice Smith Alice A.S. >/dev/null 2>&1 || fail "config set user"
sed -i -e "s|^export ykcs11_module_default=.*|export ykcs11_module_default=${fake_module}|" \
  -e "s|^export opensc_pkcs11_module_default=.*|export opensc_pkcs11_module_default=${fake_opensc_module}|" "${config}"
grep -qx "export ykcs11_module_default=${fake_module}" "${config}" \
  || fail "could not point ykcs11_module at ${fake_module}"
grep -qx "export opensc_pkcs11_module_default=${fake_opensc_module}" "${config}" \
  || fail "could not point opensc_pkcs11_module at ${fake_opensc_module}"
# the ca's pin policy is 'always': give it a pin file, so pin-source is used
pin_file="${HOME}/.sca/keys/test/private/test-ca-yubikey-pin.txt"
mkdir -p "$(dirname "${pin_file}")"
echo 123456 > "${pin_file}"

# --- the engine call: -key with the pkcs#11 uri, the configured ykcs11 module
run_sca create csr ca
assert_eq 1 "${status}" "exit status of create csr ca when openssl fails"
[ -f "${openssl_log}" ] || fail "create csr ca did not call openssl with -engine"
recorded="$(cat "${openssl_log}" 2>/dev/null)"
assert_eq req "$(sed -n 2p "${openssl_log}" 2>/dev/null)" "openssl subcommand"
grep -qx -- "-keyfile" "${openssl_log}" && fail "openssl req was given -keyfile"
grep -qx -- "-key" "${openssl_log}" || fail "openssl req was not given -key: ${recorded}"
assert_eq "pkcs11:token=YubiKey%20PIV%20%235414483;id=%05;type=private;pin-source=file:${pin_file}" \
  "$(grep -x -A1 -- "-key" "${openssl_log}" | tail -n 1)" "the -key argument"
assert_eq "PKCS11_MODULE_PATH=${fake_module}" "$(head -n 1 "${openssl_log}")" \
  "the pkcs#11 module openssl was given for a yubikey"

# --- the failure: openssl's stderr is reported, with secrets redacted
assert_contains "${err}" "create_csr: error while running the openssl command." "error keeps its first line"
assert_contains "${err}" "stub-openssl-marker: req: Multiple digest or unknown options" "error includes openssl's stderr"
assert_contains "${err}" "pin-value=<REDACTED>" "pin in openssl's stderr is redacted"
[[ "${err}" == *123456* ]] && fail "the pin reached the terminal: ${err}"
grep -q 123456 "${HOME}/.sca/log" 2>/dev/null && fail "the pin reached the log"
assert_eq "" "$(ls -A "${HOME}/tmp")" "files left in TMPDIR"

# --- with -d (verbosity vv) the captured stderr goes to the log too, redacted
rm -f "${openssl_log}"
run_sca -d create csr ca
assert_eq 1 "${status}" "exit status of create csr ca -d"
grep -q "stub-openssl-marker" "${HOME}/.sca/log" 2>/dev/null \
  || fail "-d: openssl's stderr is not in the log"
grep -q 123456 "${HOME}/.sca/log" 2>/dev/null && fail "-d: the pin reached the log"

# --- pin policy never (the user default): ykcs11 needs a login anyway, so the
# pin file is still handed over with pin-source, never the pin itself
sca config set user use_security_key true >/dev/null 2>&1 || fail "config set user use_security_key"
# setting VAR - the value of VAR in the loaded config and conventions
setting() {
  # shellcheck disable=SC2016 # expanded by the inner bash
  bash -c '. "$1"; . "$2"; echo "${!3}"' setting "${config}" "${HOME}/.sca/config/sca.conventions" "$1"
}
assert_eq never "$(setting user_yubikey_pin_policy)" "the user's default pin policy"
user_pin_file="$(setting user_yubikey_pin_file)"
mkdir -p "$(dirname "${user_pin_file}")"
echo 123456 > "${user_pin_file}"
rm -f "${openssl_log}"
run_sca create csr user
assert_eq 1 "${status}" "exit status of create csr user when openssl fails"
assert_eq "pkcs11:token=YubiKey%20PIV%20%235414483;id=%01;type=private;pin-source=file:${user_pin_file}" \
  "$(grep -x -A1 -- "-key" "${openssl_log}" 2>/dev/null | tail -n 1)" "the -key argument with pin policy never"
grep -q 123456 "${openssl_log}" 2>/dev/null && fail "pin policy never: the pin is on openssl's command line"
# an empty pin file means no pin: no pin-source, so openssl prompts
: > "${user_pin_file}"
rm -f "${openssl_log}"
run_sca create csr user
assert_eq "pkcs11:token=YubiKey%20PIV%20%235414483;id=%01;type=private" \
  "$(grep -x -A1 -- "-key" "${openssl_log}" 2>/dev/null | tail -n 1)" "the -key argument with an empty pin file"
sca config set user use_security_key false >/dev/null 2>&1 || fail "config set user use_security_key false"

# --- any other token type keeps the opensc module
sca config set ca security_key_type pkcs11 >/dev/null 2>&1 || fail "config set ca security_key_type pkcs11"
sca config set ca security_key_id 00-11-22-33-44-55 >/dev/null 2>&1 || fail "config set ca security_key_id"
rm -f "${openssl_log}"
run_sca create csr ca
assert_eq 1 "${status}" "exit status of create csr ca with a pkcs11 token"
assert_eq "PKCS11_MODULE_PATH=${fake_opensc_module}" "$(head -n 1 "${openssl_log}" 2>/dev/null)" \
  "the pkcs#11 module openssl was given for a pkcs11 token"
sca config set ca security_key_type yubikey >/dev/null 2>&1 || fail "config set ca security_key_type yubikey"
sca config set ca security_key_id 5414483 >/dev/null 2>&1 || fail "config set ca security_key_id 5414483"

# --- a missing configured ykcs11 module: the one found in the library folders
rm -f "${openssl_log}" "${fake_module}"
: > "${lib_dir}/libykcs11.so.2"
run_sca create csr ca
assert_eq 1 "${status}" "exit status of create csr ca with a ykcs11 module found by search"
assert_eq "PKCS11_MODULE_PATH=${lib_dir}/libykcs11.so.2" "$(head -n 1 "${openssl_log}" 2>/dev/null)" \
  "the pkcs#11 module openssl was given when the configured one is missing"

# --- a ykcs11 module missing everywhere is named before anything else is tried
rm -f "${openssl_log}" "${lib_dir}/libykcs11.so.2"
run_sca create csr ca
assert_eq 1 "${status}" "exit status with a missing ykcs11 module"
assert_contains "${err}" "ykcs11 PKCS#11 module not found at '${fake_module}'" "missing module message"
[ -f "${openssl_log}" ] && fail "openssl was called with a missing ykcs11 module"

# --- the key file path: a corrupt key file reports openssl's stderr too
sca config set ca use_security_key false >/dev/null 2>&1 || fail "config set ca use_security_key false"
ca_key="${HOME}/.sca/keys/test/private/test-ca-key.pem"
echo "not a key" > "${ca_key}"
run_sca create csr ca
assert_eq 1 "${status}" "exit status of create csr ca with a corrupt key file"
assert_contains "${err}" "create_csr: error while running the openssl command." "key file: error keeps its first line"
[ "$(printf '%s\n' "${err}" | wc -l)" -gt 1 ] \
  || fail "key file: openssl's stderr is not in the error: ${err}"
[ -f "${openssl_log}" ] && fail "the key file path used the pkcs11 engine"
assert_eq "" "$(ls -A "${HOME}/tmp")" "key file: files left in TMPDIR"

# --- and a good key file still makes a csr, printing nothing new
rm -f "${ca_key}"
sca create key ca >/dev/null 2>&1 || fail "create key ca"
run_sca create csr ca
assert_eq 0 "${status}" "exit status of create csr ca with a key file"
assert_eq "" "${out}" "stdout of a successful create csr"
assert_eq "" "${err}" "stderr of a successful create csr"
assert_succeeds command openssl req -verify -noout -in "${HOME}/.sca/keys/test/test-ca-csr.pem"

test_done
