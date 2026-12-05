#!/bin/bash
# security_key upload checks what the PIV slot holds before writing to it
# (#306), from the slot's metadata (ykman piv keys info/export, firmware 5.3
# and later):
#   - a key goes into an occupied slot only with --force: import-key replaces
#     the key in the slot for good;
#   - a certificate goes in only when it is for the slot's key, --force or not,
#     and never into a slot with no key. nothing is deleted when it is refused;
#   - a slot that can't be checked (firmware before 5.3) gets one warning, and
#     the upload goes on as before.
#
# no security key is used. the tools are stubbed as exported shell functions
# with one key attached, as in tests/test_create_crt_upload.sh. the slots live
# in ${stub_slots}: SERIAL-SLOT.pub is the slot's public key (none: the slot holds
# no key), SERIAL-SLOT.crt its certificate, and SERIAL.old makes the key one
# without slot metadata. yubico-piv-tool records every call in ${piv_log}.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

stub_serial=33333333
stub_slots="${HOME}/slots"
piv_log="${HOME}/yubico-piv-tool.log"
mkdir -p "${stub_slots}"
# shellcheck disable=SC2317 # the stubs are called by sca
{
  opensc-tool() {
    [ "$1" = "--list-readers" ] || return 1
    printf 'Nr.  Card  Features  Name\n'
    printf '0    Yes             Yubico YubiKey OTP+FIDO+CCID 00 00\n'
  }
  ykman() {
    echo "ykman $*" >> "${piv_log}"
    if [ "$1 $3 $4" = "--device piv keys" ]; then
      if [ -f "${stub_slots}/$2.old" ]; then
        echo "ERROR: This action requires YubiKey 5.3.0 or later." >&2
        return 1
      fi
      [ -f "${stub_slots}/$2-$6.pub" ] || { echo "ERROR: No key stored in slot $6." >&2; return 1; }
      case "$5" in
        info )
          echo "Key slot:               $6"
          echo "Algorithm:              ECCP256"
          echo "Origin:                 IMPORTED"
        ;;
        export ) cat "${stub_slots}/$2-$6.pub" ;;
      esac
      return
    fi
    [ "$1 $3" = "--reader info" ] && echo "Serial number: ${stub_serial}"
  }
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
    cat >/dev/null
    case "${action}" in
      read-certificate ) cat "${stub_slots}/${stub_serial}-${slot}.crt" 2>/dev/null || \
        { echo "Failed fetching certificate." >&2; return 1; } ;;
      delete-certificate ) rm -f "${stub_slots}/${stub_serial}-${slot}.crt" ;;
      import-certificate ) cp "${input}" "${stub_slots}/${stub_serial}-${slot}.crt" ;;
      import-key ) openssl pkey -in "${input}" -pubout > "${stub_slots}/${stub_serial}-${slot}.pub" ;;
    esac
  }
}
export stub_serial stub_slots piv_log
export -f opensc-tool ykman yubico-piv-tool
unset security_key_wait_timeout

# run_sca ARGS... - the built sca with stdin closed; sets status and err
run_sca() {
  rm -f "${piv_log}"
  timeout -k 5 60 bash "${SCA}" "$@" </dev/null >/dev/null 2>"${HOME}/err"
  status=$?
  err=$(cat "${HOME}/err")
}

assert_contains() {
  [[ "$1" == *"$2"* ]] || fail "$3: '$2' not in '$1'"
}

# assert_not_run NAME ACTION... - yubico-piv-tool ran none of the actions
assert_not_run() {
  local name="$1" action
  shift
  for action in "$@"; do
    grep -q -- "-a ${action}" "${piv_log}" 2>/dev/null && fail "${name}: ${action} was run"
  done
}

# assert_quiet NAME - no warning, and no management key, in the output
assert_quiet() {
  [[ "${err}" == *"warning: "* ]] && fail "$1: a warning: ${err}"
  [[ "${err}" == *"${mgm_key}"* ]] && fail "$1: the management key is in the output"
}

# a software ca, subca and user, then the user moved onto the (stubbed) key:
# its key file stays, to be uploaded
for args in "config create all" "config set ca test Test" "config set subca ops Aharon Haravon Aharon A.H." \
  "config set user alice Aharon Haravon Aharon A.H." "config set ca use_security_key false" \
  "config set subca use_security_key false" "config set user use_security_key false" \
  "create key ca" "create csr ca" "create crt ca" "create key subca" "create csr subca" \
  "approve subca" "create key user" "create csr user" "approve user" \
  "config set user use_security_key true" "config set user security_key_id ${stub_serial}"; do
  # shellcheck disable=SC2086 # split on purpose
  sca ${args} >/dev/null 2>&1 || fail "setup: sca ${args}"
done
user_dir="${HOME}/.sca/keys/test/ops/users/alice"
user_key="${user_dir}/private/test-ops-alice-key.pem"
user_crt="${user_dir}/test-ops-alice-crt.pem"
assert_file_exists "${user_key}" "setup: the user's key"
assert_file_exists "${user_crt}" "setup: the user's certificate"
mgm_key=0A1B2C3D4E5F60718293A4B5C6D7E8F90A1B2C3D4E5F6071
printf '%s' "${mgm_key}" > "${user_dir}/private/test-ops-alice-yubikey-key.txt"
slot_pub="${stub_slots}/${stub_serial}-9a.pub"
slot_crt="${stub_slots}/${stub_serial}-9a.crt"
# another key, as the slot may hold
other_pub="${HOME}/other-pub.pem"
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 2>/dev/null | \
  openssl pkey -pubout > "${other_pub}" 2>/dev/null || fail "setup: another key"

# --- key into an empty slot: imported, and the slot was read first
run_sca security_key upload user key
assert_eq 0 "${status}" "upload key, empty slot: exit status (${err})"
grep -q -- "-a import-key" "${piv_log}" 2>/dev/null || fail "upload key, empty slot: not imported"
assert_contains "$(grep -m 1 -e "piv keys info" -e "-a import-key" "${piv_log}")" \
  "ykman --device ${stub_serial} piv keys info 9a" "upload key, empty slot: the slot read before the import"
assert_quiet "upload key, empty slot"

# --- key into an occupied slot: refused, naming the slot, serial, algorithm
cp "${other_pub}" "${slot_pub}"
run_sca security_key upload user key
assert_eq 1 "${status}" "upload key, occupied slot: exit status"
assert_contains "${err}" "slot 9a of the security key ${stub_serial} already holds a private key (ECCP256)" \
  "upload key, occupied slot: the error"
assert_contains "${err}" "--force" "upload key, occupied slot: the error names --force"
assert_contains "${err}" "can't be undone" "upload key, occupied slot: the error says it is for good"
assert_not_run "upload key, occupied slot" import-key
assert_eq "$(cat "${other_pub}")" "$(cat "${slot_pub}")" "upload key, occupied slot: the slot's key"
[[ "${err}" == *"${mgm_key}"* ]] && fail "upload key, occupied slot: the management key is in the output"

# --- create key --force passes --force on: the key is replaced
cp "${other_pub}" "${slot_pub}"
run_sca create key --force user
assert_eq 0 "${status}" "create key --force user, occupied slot: exit status (${err})"
grep -q -- "-a import-key" "${piv_log}" 2>/dev/null || fail "create key --force user: not imported"
assert_eq "$(openssl pkey -in "${user_key}" -pubout 2>/dev/null)" "$(cat "${slot_pub}")" \
  "create key --force user: the slot's key"

# --- upload --force key: replaced
cp "${other_pub}" "${slot_pub}"
run_sca security_key upload --force user key
assert_eq 0 "${status}" "upload --force key, occupied slot: exit status (${err})"
grep -q -- "-a import-key" "${piv_log}" 2>/dev/null || fail "upload --force key: not imported"
assert_eq "$(openssl pkey -in "${user_key}" -pubout 2>/dev/null)" "$(cat "${slot_pub}")" \
  "upload --force key: the slot's key"
assert_quiet "upload --force key"

# the user's certificate is for the key now in the slot. create key --force
# made a new key, so it gets a new certificate
for args in "config set user use_security_key false" "create csr --force user" \
  "approve -f user" "config set user use_security_key true"; do
  # shellcheck disable=SC2086 # split on purpose
  sca ${args} >/dev/null 2>&1 || fail "setup: sca ${args}"
done

# --- crt for the slot's key: uploaded
run_sca security_key upload user crt
assert_eq 0 "${status}" "upload crt, matching key: exit status (${err})"
assert_eq "$(cat "${user_crt}")" "$(cat "${slot_crt}" 2>/dev/null)" "upload crt, matching key: the slot's certificate"
assert_contains "${err}" "the certificate is in slot 9a" "upload crt, matching key: the hint"
assert_quiet "upload crt, matching key"

# --- crt over the slot's certificate, for the same key: only with --force
run_sca security_key upload user crt
assert_eq 1 "${status}" "upload crt, occupied: exit status"
assert_not_run "upload crt, occupied" delete-certificate import-certificate
run_sca security_key upload --force user crt
assert_eq 0 "${status}" "upload --force crt, matching key: exit status (${err})"
assert_quiet "upload --force crt, matching key"

# --- crt for another key: refused, --force or not, and nothing changed
cp "${other_pub}" "${slot_pub}"
crt_before="$(cat "${slot_crt}")"
for force in '' --force; do
  # shellcheck disable=SC2086 # empty on purpose
  run_sca security_key upload ${force} user crt
  assert_eq 1 "${status}" "upload ${force} crt, another key: exit status"
  assert_contains "${err}" "is not for the key in slot 9a of the security key ${stub_serial}" \
    "upload ${force} crt, another key: the error"
  assert_not_run "upload ${force} crt, another key" delete-certificate import-certificate
  assert_eq "${crt_before}" "$(cat "${slot_crt}" 2>/dev/null)" "upload ${force} crt, another key: the slot's certificate"
  [[ "${err}" == *"${mgm_key}"* ]] && fail "upload ${force} crt, another key: the management key is in the output"
done

# --- crt into a slot with no key: refused, the key comes first
rm -f "${slot_pub}" "${slot_crt}"
run_sca security_key upload --force user crt
assert_eq 1 "${status}" "upload crt, no key: exit status"
assert_contains "${err}" "slot 9a of the security key ${stub_serial} holds no private key" "upload crt, no key: the error"
assert_contains "${err}" "sca security_key upload user key" "upload crt, no key: the error names the key upload"
assert_not_run "upload crt, no key" delete-certificate import-certificate

# --- no slot metadata (firmware before 5.3): one warning, then as before
touch "${stub_slots}/${stub_serial}.old"
cp "${other_pub}" "${slot_pub}"
run_sca security_key upload user key
assert_eq 0 "${status}" "upload key, before 5.3: exit status (${err})"
assert_eq 1 "$(grep -c "^warning: could not check what slot 9a of the key ${stub_serial} holds" <<<"${err}")" \
  "upload key, before 5.3: the warning"
assert_contains "${err}" "5.3.0" "upload key, before 5.3: the reason"
grep -q -- "-a import-key" "${piv_log}" 2>/dev/null || fail "upload key, before 5.3: not imported"
run_sca security_key upload user crt
assert_eq 0 "${status}" "upload crt, before 5.3: exit status (${err})"
assert_eq 1 "$(grep -c "^warning: " <<<"${err}")" "upload crt, before 5.3: the warning"
grep -q -- "-a import-certificate" "${piv_log}" 2>/dev/null || fail "upload crt, before 5.3: not imported"
[[ "${err}" == *"${mgm_key}"* ]] && fail "upload, before 5.3: the management key is in the output"
rm -f "${stub_slots}/${stub_serial}.old"

# --- an export that isn't a public key: can't check, not a mismatch
printf -- '-----BEGIN PUBLIC KEY-----\nZ2FyYmFnZQ==\n-----END PUBLIC KEY-----\n' > "${slot_pub}"
rm -f "${slot_crt}"
run_sca security_key upload user crt
assert_eq 0 "${status}" "upload crt, unreadable export: exit status (${err})"
assert_eq 1 "$(grep -c "^warning: could not check" <<<"${err}")" "upload crt, unreadable export: the warning"

# --- a saved pin or touch policy yubico-piv-tool would refuse (#402): config
# set refuses it, so it is written by hand. upload key stops before the key is
# waited for: nothing at all runs on the key
sca_config="${HOME}/.sca/config/sca.config"
cp "${sca_config}" "${sca_config}.orig"
rm -f "${slot_pub}" "${slot_crt}"
for bad in "pin sometimes 'never', 'once' and 'always'" \
  "touch allways 'never', 'always' and 'cached'" "touch '' 'never', 'always' and 'cached'"; do
  read -r policy value allowed <<<"${bad}"
  [ "${value}" = "''" ] && value=''
  sed -i "s/^export user_yubikey_${policy}_policy_default=.*/export user_yubikey_${policy}_policy_default=${value}/" "${sca_config}"
  grep -qx "export user_yubikey_${policy}_policy_default=${value}" "${sca_config}" || \
    fail "setup: user_yubikey_${policy}_policy '${value}' not saved"
  name="upload key, ${policy} policy '${value}'"
  run_sca security_key upload user key
  assert_eq 1 "${status}" "${name}: exit status"
  assert_contains "${err}" "security_key_upload: user_yubikey_${policy}_policy is '${value}' in sca.config; allowed values are ${allowed}. fix it with: sca config set user yubikey_${policy}_policy <value>" \
    "${name}: the error"
  [ -s "${piv_log}" ] && fail "${name}: the key was used: $(cat "${piv_log}")"
  [ -e "${slot_pub}" ] && fail "${name}: a key was imported"
  cp "${sca_config}.orig" "${sca_config}"
done

# --- both invalid: the pin policy is named first
sed -i -e "s/^export user_yubikey_pin_policy_default=.*/export user_yubikey_pin_policy_default=sometimes/" \
  -e "s/^export user_yubikey_touch_policy_default=.*/export user_yubikey_touch_policy_default=allways/" "${sca_config}"
run_sca security_key upload user key
assert_eq 1 "${status}" "upload key, both policies bad: exit status"
assert_contains "${err}" "user_yubikey_pin_policy is 'sometimes'" "upload key, both policies bad: the error"

# --- a bad policy doesn't stop a certificate upload, which doesn't use it
openssl pkey -in "${user_key}" -pubout > "${slot_pub}" 2>/dev/null
run_sca security_key upload user crt
assert_eq 0 "${status}" "upload crt, bad policies: exit status (${err})"
grep -q -- "-a import-certificate" "${piv_log}" 2>/dev/null || fail "upload crt, bad policies: not imported"
cp "${sca_config}.orig" "${sca_config}"

# --- valid policies again: the key goes in as before, with them on import-key
rm -f "${slot_pub}" "${slot_crt}"
run_sca security_key upload user key
assert_eq 0 "${status}" "upload key, valid policies: exit status (${err})"
grep -q -- "--pin-policy=never --touch-policy=always -a import-key" "${piv_log}" 2>/dev/null || \
  fail "upload key, valid policies: import-key argv: $(cat "${piv_log}")"

# --- ykman never gets a pin or the management key
grep -q "${mgm_key}" "${piv_log}" 2>/dev/null && fail "the management key is on a command line"

test_done
