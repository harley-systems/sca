#!/bin/bash
# security_key info: after the PIV slots, which it prints as before, it shows
# a section for the key and one each for OpenPGP, FIDO2 and OTP, read with
# ykman info, openpgp info, fido info and otp info only, never anything that
# takes a PIN; ykman 4, 5.0 to 5.5 and 5.6 layouts; the next-step hints; an
# application that is disabled, not available or can't be read; no ykman;
# and PIV that can't be read (no PIV tools, no PC/SC key, status fails), where
# the key is picked with ykman, a key without a serial included, and only no
# key seen by either check is an error.
#
# ykman, yubico-piv-tool, opensc-tool and the gpg tools are executable shims
# first on PATH, each logging its argv: ykman to $HOME/device/argv.log, with
# where its stdin comes from, and gpg, gpgconf and gpg-connect-agent to
# $HOME/device/gpg.log, which must stay empty. ykman prints the files in
# $HOME/device: info, openpgp, fido and otp; a fail_<file> file makes that
# call fail. ykman list and list --serials list the key, or the serials in
# $HOME/device/serials when there is one; with a no_serial file the key has
# no serial (a Security Key series key, read without --device), and with a
# no_keys file ykman lists none. with a no_pcsc file opensc-tool lists no
# reader.
# shellcheck source=tests/lib.sh
. "$(dirname "$0")/lib.sh"

# next to the built sca rather than in TMPDIR, which may be mounted noexec
shim_dir="$(mktemp -d "$(dirname "${SCA}")/test-info.XXXXXX")" || exit 2
test_cleanup+=("${shim_dir}")

cat > "${shim_dir}/ykman" <<'EOF'
#!/bin/bash
D="$HOME/device"
printf '%s < %s\n' "$(printf '%q ' ykman "$@")" "$(readlink /proc/$$/fd/0)" >> "$D/argv.log"
case "$*" in
  list )
    [ -f "$D/no_keys" ] && exit 0
    if [ -f "$D/no_serial" ]; then
      echo "Security Key NFC by Yubico (5.7.4) [FIDO]"
    elif [ -f "$D/serials" ]; then
      while read -r s; do echo "YubiKey 5 NFC (5.7.4) [OTP+FIDO+CCID] Serial: $s"; done < "$D/serials"
    else
      echo "YubiKey 5 NFC (5.7.4) [OTP+FIDO+CCID] Serial: $(cat "$D/serial")"
    fi
    exit 0 ;;
  "list --serials" )
    [ -f "$D/no_keys" ] || [ -f "$D/no_serial" ] && exit 0
    if [ -f "$D/serials" ]; then cat "$D/serials"; else cat "$D/serial"; fi
    exit 0 ;;
esac
case "$1" in
  --reader ) printf 'Serial number: %s\n' "$(cat "$D/serial")"; exit 0 ;;
  --device ) [ "$2" = "$(cat "$D/serial")" ] || { echo "Error: device $2 not found" >&2; exit 1; }
    shift 2 ;;
  * ) [ -f "$D/no_serial" ] || { echo "Error: unexpected ykman call" >&2; exit 2; } ;;
esac
case "$*" in
  info ) f=info ;;
  "openpgp info" ) f=openpgp ;;
  "fido info" ) f=fido ;;
  "otp info" ) f=otp ;;
  * ) echo "Error: unexpected ykman call" >&2; exit 2 ;;
esac
if [ -f "$D/fail_$f" ]; then
  cat "$D/fail_$f" >&2
  exit 1
fi
cat "$D/$f"
EOF

cat > "${shim_dir}/opensc-tool" <<'EOF'
#!/bin/bash
[ "$1" = "--list-readers" ] || exit 1
[ -f "$HOME/device/no_pcsc" ] && { echo "No smart card readers found."; exit 0; }
printf 'Nr.  Card  Features  Name\n'
printf '0    Yes             Yubico YubiKey OTP+FIDO+CCID 00 00\n'
EOF

# PIV: a certificate in slot 9c only
cat > "${shim_dir}/yubico-piv-tool" <<'EOF'
#!/bin/bash
action='' slot=''
while [ $# -gt 0 ]; do
  case "$1" in
    -a ) action=$2; shift ;;
    -s ) slot=$2; shift ;;
  esac
  shift
done
case "$action" in
  status ) echo "Version: 5.7.4"; exit 0 ;;
  read-certificate )
    if [ "$slot" = 9c ]; then cat "$HOME/device/9c.pem"; exit 0; fi
    echo "Failed fetching certificate." >&2; exit 1 ;;
esac
exit 1
EOF

for tool in gpg gpgconf gpg-connect-agent; do
  cat > "${shim_dir}/${tool}" <<EOF
#!/bin/bash
printf '%s\n' "\$(printf '%q ' ${tool} "\$@")" >> "\$HOME/device/gpg.log"
exit 0
EOF
done
chmod +x "${shim_dir}"/*

PATH="${shim_dir}:${PATH}"
if [ "$(command -v ykman)" != "${shim_dir}/ykman" ]; then
  echo "error: can't run the ykman shim in ${shim_dir} (noexec?)" >&2
  exit 2
fi

D="$HOME/device"
serial=38263298
fpr="0123 4567 89AB CDEF 0123  4567 89AB CDEF 0123 4567"

# ykman 5 info, as ykman 5.6.1 prints it for the test key; $1 sets the USB
# state of OpenPGP, $2 of FIDO2 and $3 of Yubico OTP
info5() {
  printf 'Device type: YubiKey 5 NFC\nSerial number: %s\nFirmware version: 5.7.4\n' "$serial"
  printf 'Form factor: Keychain (USB-A)\nEnabled USB interfaces: OTP, FIDO, CCID\nNFC transport is enabled\n\n'
  printf 'Applications\tUSB    \tNFC    \n'
  printf 'Yubico OTP  \t%s\tEnabled\n' "${3:-Enabled}"
  printf 'FIDO U2F    \tEnabled\tEnabled\n'
  printf 'FIDO2       \t%s\tEnabled\n' "${2:-Enabled}"
  printf 'OATH        \tEnabled\tEnabled\nPIV         \tEnabled\tEnabled\n'
  printf 'OpenPGP     \t%s\tEnabled\n' "${1:-Enabled}"
  printf 'YubiHSM Auth\tEnabled\tEnabled\n'
}

# ykman 4 info for a key without NFC: OTP, not Yubico OTP, no NFC column, and
# a header with no USB/NFC column names (ykman's print_app_status_table)
info4() {
  printf 'Device type: YubiKey 5C\nSerial number: %s\nFirmware version: 5.2.7\n' "$serial"
  printf 'Form factor: Keychain (USB-C)\nEnabled USB interfaces: OTP+FIDO+CCID\n\n'
  printf 'Applications\n'
  printf 'OTP     \tEnabled\t\nFIDO U2F\tEnabled\t\nFIDO2   \tEnabled\t\n'
  printf 'OATH    \tEnabled\t\nPIV     \tEnabled\t\nOpenPGP \tEnabled\t\n'
}

# ykman 5 info for a key without NFC: the header is "Applications" alone and
# the state column is padded to its widest value; $1 sets the USB state of
# OpenPGP, $2 of FIDO2 and $3 of Yubico OTP
info5usb() {
  printf 'Device type: YubiKey 5C Nano\nSerial number: %s\nFirmware version: 5.4.3\n' "$serial"
  printf 'Form factor: Nano (USB-C)\nEnabled USB interfaces: OTP, FIDO, CCID\n\n'
  printf 'Applications\n'
  printf 'Yubico OTP  \t%-13s\t\n' "${3:-Enabled}"
  printf 'FIDO U2F    \t%-13s\t\n' Enabled
  printf 'FIDO2       \t%-13s\t\n' "${2:-Enabled}"
  printf 'OATH        \t%-13s\t\nPIV         \t%-13s\t\n' Enabled Enabled
  printf 'OpenPGP     \t%-13s\t\n' "${1:-Enabled}"
  printf 'YubiHSM Auth\t%-13s\t\n' Enabled
}

# ykman 5.6 openpgp info: $1 user, $2 reset code, $3 admin PIN tries, then
# the keys on the card (sig, dec, aut)
openpgp56() {
  printf '%-27s %s\n' 'OpenPGP version:' 3.4 'Application version:' 5.7.4 \
    'PIN tries remaining:' "$1" 'Reset code tries remaining:' "$2" \
    'Admin PIN tries remaining:' "$3" 'Require PIN for signature:' Once \
    'KDF enabled:' False
  shift 3
  local k
  for k in "$@"; do
    case "$k" in
      sig ) printf '%-27s\n' 'Signature key:' ;;
      dec ) printf '%-27s\n' 'Decryption key:' ;;
      aut ) printf '%-27s\n' 'Authentication key:' ;;
    esac
    printf '  Fingerprint:  %s\n  Touch policy: %s\n\n' "$fpr" "$([ "$k" = sig ] && echo 'On (fixed)' || echo Off)"
  done
}

# ykman 5.0 to 5.5 openpgp info
openpgp5() {
  printf 'OpenPGP version:            3.4\nApplication version:        5.4.3\n'
  printf 'PIN tries remaining:        %s\nReset code tries remaining: %s\nAdmin PIN tries remaining:  %s\n' "$1" "$2" "$3"
  printf 'Require PIN for signature:  Once\nKDF enabled:                False\n'
  printf 'Touch policies:\n  Signature key:      Cached\n  Encryption key:     Off\n'
  printf '  Authentication key: Off\n  Attestation key:    Off\n'
}

fido5() {
  printf 'AAGUID:                       d7781e5d-e353-46aa-afe2-3ca49f13332a\n'
  printf 'PIN:                          %s\n' "$1"
  printf 'Minimum PIN length:           4\nAlways Require UV:            Off\n'
}

otp() {
  printf 'Slot 1: %s\nSlot 2: %s\n' "$1" "$2"
}

# a key with every application on, ykman 5.6, keys on the card, a FIDO2 PIN
# and both OTP slots programmed
reset_state() {
  rm -rf "$D" "$HOME/.sca"
  mkdir -p "$D"
  echo "$serial" > "$D/serial"
  : > "$D/argv.log"
  : > "$D/gpg.log"
  sca config create all >/dev/null 2>&1 || fail "config create all"
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
    -keyout "$D/9c.key" -out "$D/9c.pem" -subj "/CN=Test SubCA" -days 30 2>/dev/null \
    || fail "making the 9c certificate"
  info5 > "$D/info"
  openpgp56 3 0 3 sig dec aut > "$D/openpgp"
  fido5 "8 attempt(s) remaining" > "$D/fido"
  otp programmed programmed > "$D/otp"
}

# the PIV part, as security_key info printed it before the new sections
piv_part() {
  local expires
  expires="$(openssl x509 -noout -enddate -in "$D/9c.pem" | sed 's/notAfter=//')"
  printf 'YubiKey PIV Slot Information\n============================\n\n'
  printf 'Slot 9c (Digital Signature):\n  Subject:   Test SubCA\n'
  printf '  Expires:   %s\n  Algorithm: id-ecPublicKey\n\n' "$expires"
  printf "Note: Use 'sca security_key verify <entity>' to test if private keys are present.\n"
}

# every check that holds in each case: exit 0, the PIV part unchanged and
# first, only the read-only ykman calls with stdin closed, no gpg tool
run_info() {
  local label="$1"
  shift
  output="$(sca security_key info "$@" 2>&1)"
  assert_eq 0 "$?" "$label: exit code"
  local piv
  piv="$(piv_part)"
  [ "${output:0:${#piv}}" = "$piv" ] || fail "$label: the PIV part changed: '$output'"
  local bad
  # security_key_id reads the serial with ykman --reader READER info
  bad="$(grep -vE "^ykman --reader .* info  < |^ykman --device ${serial} (info|openpgp info|fido info|otp info)  < /dev/null$|^ykman list (--serials )? < /dev/null$" "$D/argv.log")"
  [ -z "$bad" ] || fail "$label: ykman calls other than the read-only ones, or with stdin open: '$bad'"
  [ ! -s "$D/gpg.log" ] || fail "$label: gpg tools called: '$(cat "$D/gpg.log")'"
}

# a slot line of the OpenPGP section
slot() {
  printf '  %-16s%s' "$1:" "$2"
}

has() {
  [[ "$output" == *"$2"* ]] || fail "$1: no '$2' in: '$output'"
}

hasnt() {
  [[ "$output" != *"$2"* ]] || fail "$1: '$2' in: '$output'"
}

calls() {
  grep -c -- "--device ${serial} $1 " "$D/argv.log"
}

# --- everything on, ykman 5.6: four headings in order, after the PIV part
reset_state
run_info "5.6" --device "$serial"
headings="$(printf '%s\n' "$output" | awk 'prev != "" && /^=+$/ && length($0) == length(prev) { print prev } { prev = $0 }')"
assert_eq "$(printf 'YubiKey PIV Slot Information\nYubiKey %s\nOpenPGP\nFIDO2\nOTP' "$serial")" "$headings" "5.6: headings"
has "5.6" "present."$'\n\n'"YubiKey $serial"$'\n'"================"$'\n\n'"Model:    YubiKey 5 NFC"
has "5.6" "Firmware: 5.7.4"
has "5.6" "  OTP:          enabled"
has "5.6" "  OpenPGP:      enabled"
has "5.6" "PIN tries left: user 3, reset code 0, admin 3"
has "5.6" "$(slot signature "$fpr, touch policy fixed")"
has "5.6" "$(slot encryption "$fpr, touch policy off")"
has "5.6" "$(slot authentication "$fpr, touch policy off")"
hasnt "5.6" "openpgp_init"
hasnt "5.6" "openpgp_unblock_pin"
hasnt "5.6" "openpgp_reset"
hasnt "5.6" "listed from ykman 5.6"
has "5.6" "PIN: set, 8 tries left"
has "5.6" "list the credentials with: sca security_key fido2_credentials list --device $serial (asks for the FIDO2 PIN)"
hasnt "5.6" "ykman fido credentials"
hasnt "5.6" "fido credentials list"
hasnt "5.6" "fido2_init"
has "5.6" "Slot 1: programmed"
has "5.6" "Slot 2: programmed"
hasnt "5.6" "otp_chalresp"
assert_eq 1 "$(calls info)" "5.6: ykman info calls"
assert_eq 1 "$(calls "openpgp info")" "5.6: openpgp info calls"
assert_eq 1 "$(calls "fido info")" "5.6: fido info calls"
assert_eq 1 "$(calls "otp info")" "5.6: otp info calls"

# --- without --device, the only key attached
reset_state
run_info "no --device"
has "no --device" "YubiKey $serial"
has "no --device" "PIN: set, 8 tries left"

# --- ykman 5.6, no key on the card: empty slots and the openpgp_init hint
reset_state
openpgp56 3 0 3 > "$D/openpgp"
run_info "5.6 no keys" --device "$serial"
has "5.6 no keys" "$(slot signature "(empty)")"
has "5.6 no keys" "$(slot encryption "(empty)")"
has "5.6 no keys" "$(slot authentication "(empty)")"
has "5.6 no keys" "sca security_key openpgp_init --device $serial"
has "5.6 no keys" "sca security_key openpgp_key"

# --- ykman 5.6, only a signature key
reset_state
openpgp56 3 0 3 sig > "$D/openpgp"
run_info "5.6 sig only" --device "$serial"
has "5.6 sig only" "$(slot signature "$fpr, touch policy fixed")"
has "5.6 sig only" "$(slot encryption "(empty)")"
hasnt "5.6 sig only" "openpgp_init"

# --- ykman 5.0 to 5.5: touch policies, and where to see the keys
reset_state
openpgp5 3 0 3 > "$D/openpgp"
run_info "5.5" --device "$serial"
has "5.5" "PIN tries left: user 3, reset code 0, admin 3"
has "5.5" "$(slot signature "cached")"
has "5.5" "$(slot attestation "off")"
has "5.5" "which slots hold a key is listed from ykman 5.6 on (gpg --card-status shows it)"
hasnt "5.5" "(empty)"
hasnt "5.5" "openpgp_init"

# --- user PIN blocked: unblock with the admin PIN
reset_state
openpgp56 0 0 3 sig > "$D/openpgp"
run_info "user blocked" --device "$serial"
has "user blocked" "PIN tries left: user 0, reset code 0, admin 3"
has "user blocked" "sca security_key openpgp_unblock_pin --device $serial"
hasnt "user blocked" "--reset-code"
hasnt "user blocked" "openpgp_reset"

# --- user and admin PIN blocked, the reset code has tries: --reset-code
reset_state
openpgp56 0 3 0 sig > "$D/openpgp"
run_info "user+admin blocked, reset code" --device "$serial"
has "user+admin blocked, reset code" "sca security_key openpgp_unblock_pin --device $serial --reset-code"
has "user+admin blocked, reset code" "sca security_key openpgp_reset --device $serial"

# --- admin PIN blocked: openpgp_reset, which deletes the keys
reset_state
openpgp56 3 0 0 sig > "$D/openpgp"
run_info "admin blocked" --device "$serial"
has "admin blocked" "deletes the OpenPGP keys: sca security_key openpgp_reset --device $serial"
hasnt "admin blocked" "openpgp_unblock_pin"

# --- FIDO2, ykman 5: not set, blocked
reset_state
fido5 "Not set" > "$D/fido"
run_info "fido not set" --device "$serial"
has "fido not set" "PIN: not set. set one with: sca security_key fido2_init --device $serial"
has "fido not set" "sca security_key fido2_credentials list --device $serial"
reset_state
fido5 "Blocked" > "$D/fido"
run_info "fido blocked" --device "$serial"
has "fido blocked" "PIN: blocked."
has "fido blocked" "sca security_key fido2_reset --device $serial"
hasnt "fido blocked" "fido2_init"

# --- FIDO2, ykman 4 wording
reset_state
info4 > "$D/info"
printf 'PIN is set, with 5 attempt(s) remaining.\n' > "$D/fido"
run_info "fido 4 set" --device "$serial"
has "fido 4 set" "PIN: set, 5 tries left"
printf 'PIN is not set.\n' > "$D/fido"
run_info "fido 4 not set" --device "$serial"
has "fido 4 not set" "sca security_key fido2_init --device $serial"
printf 'PIN is set, but has been blocked.\n' > "$D/fido"
run_info "fido 4 blocked" --device "$serial"
has "fido 4 blocked" "PIN: blocked."
printf 'PIN is temporarily blocked. Remove and re-insert the YubiKey to unblock.\n' > "$D/fido"
run_info "fido 4 power cycle" --device "$serial"
has "fido 4 power cycle" "unplug it and plug it back in"

# --- ykman 4 info: OTP named OTP, no NFC column
reset_state
info4 > "$D/info"
run_info "ykman 4 info" --device "$serial"
has "ykman 4 info" "Model:    YubiKey 5C"
has "ykman 4 info" "Firmware: 5.2.7"
has "ykman 4 info" "  OTP:          enabled"
has "ykman 4 info" "  OpenPGP:      enabled"
has "ykman 4 info" "Slot 1: programmed"

# --- ykman 5 info on a key without NFC: header "Applications" alone
reset_state
info5usb Disabled Enabled "Not available" > "$D/info"
run_info "ykman 5 usb only" --device "$serial"
has "ykman 5 usb only" "Model:    YubiKey 5C Nano"
has "ykman 5 usb only" "  OTP:          not available"
has "ykman 5 usb only" "  FIDO2:        enabled"
has "ykman 5 usb only" "  OpenPGP:      disabled"
has "ykman 5 usb only" "  YubiHSM Auth: enabled"
has "ykman 5 usb only" "OpenPGP is disabled on this key. enable it with: ykman --device $serial config usb --enable OPENPGP"
has "ykman 5 usb only" "OTP is not available on this key."
hasnt "ykman 5 usb only" "could not parse"
assert_eq 0 "$(calls "openpgp info")" "ykman 5 usb only: openpgp info calls"
assert_eq 0 "$(calls "otp info")" "ykman 5 usb only: otp info calls"

# --- OTP slot 2 empty: the otp_chalresp hint
reset_state
otp programmed empty > "$D/otp"
run_info "otp slot 2 empty" --device "$serial"
has "otp slot 2 empty" "Slot 2: empty"
has "otp slot 2 empty" "sca security_key otp_chalresp setup --device $serial"

# --- an application disabled, one not available: said so, info not called
reset_state
info5 Disabled Enabled "Not available" > "$D/info"
run_info "disabled" --device "$serial"
has "disabled" "  OpenPGP:      disabled"
has "disabled" "  OTP:          not available"
has "disabled" "OpenPGP is disabled on this key. enable it with: ykman --device $serial config usb --enable OPENPGP"
has "disabled" "OTP is not available on this key."
assert_eq 0 "$(calls "openpgp info")" "disabled: openpgp info calls"
assert_eq 0 "$(calls "otp info")" "disabled: otp info calls"
has "disabled" "PIN: set, 8 tries left"
reset_state
info5 Enabled Disabled > "$D/info"
run_info "fido disabled" --device "$serial"
has "fido disabled" "ykman --device $serial config usb --enable FIDO2"
assert_eq 0 "$(calls "fido info")" "fido disabled: fido info calls"

# --- fido info fails: reported, the next sections still shown, exit 0
reset_state
printf 'WARNING: something\nError: No access to FIDO device\n\n' > "$D/fail_fido"
run_info "fido fails" --device "$serial"
has "fido fails" "could not read: Error: No access to FIDO device"
has "fido fails" "sca install --fido2"
has "fido fails" "Slot 1: programmed"

# --- openpgp info fails: the scdaemon hint
reset_state
printf 'Error: Failed to connect\n' > "$D/fail_openpgp"
run_info "openpgp fails" --device "$serial"
has "openpgp fails" "could not read: Error: Failed to connect"
has "openpgp fails" "gpgconf --kill scdaemon"
has "openpgp fails" "PIN: set, 8 tries left"

# --- ykman info fails: the sections are still read
reset_state
printf 'Error: Failed\n' > "$D/fail_info"
run_info "info fails" --device "$serial"
has "info fails" "could not read: Error: Failed"
has "info fails" "PIN tries left: user 3, reset code 0, admin 3"
has "info fails" "Slot 2: programmed"

# --- a serial that isn't a number: one line instead of the four sections
reset_state
echo "abc123" > "$D/serial"
output="$(sca security_key info 2>&1)"
assert_eq 0 "$?" "serial not a number: exit code"
has "serial not a number" "the key's serial could not be read with ykman (got 'abc123')"
hasnt "serial not a number" "OpenPGP"$'\n'"======="
assert_eq 0 "$(grep -c -- "--device" "$D/argv.log")" "serial not a number: ykman --device calls"

# --- no ykman: one line instead of the four sections, the PIV part as before
reset_state
noykman_path="$HOME/bin-noykman"
mkdir -p "$noykman_path"
for tool in bash cat getopt grep awk sed wc tr mkdir rm head cut sort dirname \
    basename readlink date expr openssl yubico-piv-tool opensc-tool; do
  ln -s "$(command -v "$tool")" "$noykman_path/$tool"
done
output="$(PATH="$noykman_path" sca security_key info 2>&1)"
assert_eq 0 "$?" "no ykman: exit code"
assert_eq "$(piv_part)"$'\n\n'"ykman not found: install it with sca install --yubikey-support to see the key's OpenPGP, FIDO2 and OTP applications." \
  "$output" "no ykman: output"
assert_eq "" "$(cat "$D/argv.log")" "no ykman: ykman calls"

# every check that holds when PIV can't be read but ykman sees the key: exit
# 0, nothing on stderr, the PIV heading with the reason and no Note line, then
# the four sections, and only the read-only ykman calls with stdin closed. $2
# is the reason, $3 the serial in the heading ('' for none)
run_info_nopiv() {
  local label="$1" reason="$2" key="$3"
  shift 3
  output="$(sca security_key info "$@" 2>"$D/stderr")"
  assert_eq 0 "$?" "$label: exit code"
  assert_eq "" "$(cat "$D/stderr")" "$label: stderr"
  local piv
  piv="$(printf 'YubiKey PIV Slot Information\n============================\n\nPIV: not read: %s' "$reason")"
  [ "${output:0:${#piv}}" = "$piv" ] || fail "$label: the PIV part: '$output'"
  hasnt "$label" "Note: Use"
  headings="$(printf '%s\n' "$output" | awk 'prev != "" && /^=+$/ && length($0) == length(prev) { print prev } { prev = $0 }')"
  assert_eq "$(printf 'YubiKey PIV Slot Information\nYubiKey %s\nOpenPGP\nFIDO2\nOTP' "${key:-(no serial)}")" "$headings" "$label: headings"
  local bad device_re="--device ${serial} "
  [ -z "$key" ] && device_re=""
  bad="$(grep -vE "^ykman --reader .* info  < |^ykman ${device_re}(info|openpgp info|fido info|otp info)  < /dev/null$|^ykman list (--serials )? < /dev/null$" "$D/argv.log")"
  [ -z "$bad" ] || fail "$label: ykman calls other than the read-only ones, or with stdin open: '$bad'"
  [ ! -s "$D/gpg.log" ] || fail "$label: gpg tools called: '$(cat "$D/gpg.log")'"
}

# a PATH with the shims and the tools sca needs, but without the ones named
nopiv_path() {
  local dir="$HOME/bin-$1" tool skip
  rm -rf "$dir"
  mkdir -p "$dir"
  for tool in bash cat getopt grep awk sed wc tr mkdir rm head cut sort dirname \
      basename readlink date expr openssl yubico-piv-tool opensc-tool ykman; do
    for skip in "$@"; do [ "$tool" = "$skip" ] && continue 2; done
    ln -s "$(command -v "$tool")" "$dir/$tool"
  done
  echo "$dir"
}

piv_tool_missing="yubico-piv-tool not found (install it with sca install --yubikey-support)"
no_pcsc="no smart-card (PC/SC) interface lists this key: a Security Key series key has none; on a YubiKey 5, check that CCID is enabled and pcscd is running"

# --- yubico-piv-tool missing, ykman present: the PIV reason, then the sections
reset_state
path="$(nopiv_path yubico-piv-tool)"
PATH="$path" run_info_nopiv "no yubico-piv-tool" "$piv_tool_missing" "$serial"
has "no yubico-piv-tool" "Serial:   $serial"
has "no yubico-piv-tool" "PIN tries left: user 3, reset code 0, admin 3"
has "no yubico-piv-tool" "PIN: set, 8 tries left"
has "no yubico-piv-tool" "Slot 2: programmed"
assert_eq 1 "$(calls "fido info")" "no yubico-piv-tool: fido info calls"
reset_state
PATH="$path" run_info_nopiv "no yubico-piv-tool --device" "$piv_tool_missing" "$serial" --device "$serial"
reset_state
output="$(PATH="$path" sca security_key info --device 99999999 2>&1)" && fail "no yubico-piv-tool, unknown --device: exit code 0"
has "no yubico-piv-tool, unknown --device" "no security key with serial '99999999' is attached (attached: $serial)"
hasnt "no yubico-piv-tool, unknown --device" "OpenPGP"
reset_state
printf '%s\n' "$serial" 12345678 > "$D/serials"
output="$(PATH="$path" sca security_key info 2>&1)" && fail "no yubico-piv-tool, two keys: exit code 0"
has "no yubico-piv-tool, two keys" "more than one security key is attached (serials: $serial, 12345678)"

# --- opensc-tool missing
reset_state
path="$(nopiv_path opensc-tool)"
PATH="$path" run_info_nopiv "no opensc-tool" \
  "opensc-tool not found (install it with sca install --yubikey-support)" "$serial"

# --- PIV connect fails while ykman sees the key
reset_state
cat > "${shim_dir}/yubico-piv-tool" <<'EOF'
#!/bin/bash
echo "Failed to connect to yubikey." >&2
exit 1
EOF
run_info_nopiv "piv connect fails" "could not connect" "$serial"
has "piv connect fails" "PIN: set, 8 tries left"
run_info_nopiv "piv connect fails --device" "could not connect" "$serial" --device "$serial"

# --- PIV status fails otherwise: its last line is the reason
reset_state
cat > "${shim_dir}/yubico-piv-tool" <<'EOF'
#!/bin/bash
printf 'something\nFailed to select PIV application.\n\n' >&2
exit 1
EOF
run_info_nopiv "piv status fails" "Failed to select PIV application." "$serial"

# --- PC/SC lists no key, ykman does: picked with ykman
reset_state
touch "$D/no_pcsc"
run_info_nopiv "no pcsc" "$no_pcsc" "$serial"
run_info_nopiv "no pcsc --device" "$no_pcsc" "$serial" --device "$serial"
output="$(sca security_key info --device 99999999 2>&1)" && fail "no pcsc, unknown --device: exit code 0"
has "no pcsc, unknown --device" "no security key with serial '99999999' is attached (attached: $serial)"

# --- PC/SC lists a key, but not the one asked for: that one is read with ykman
reset_state
echo 12345678 > "$D/serials"
output="$(sca security_key info --device 12345678 2>&1)"
assert_eq 0 "$?" "pcsc other key: exit code"
has "pcsc other key" "PIV: not read: $no_pcsc"

# --- a FIDO-only key with no serial: every ykman call without --device
reset_state
touch "$D/no_pcsc" "$D/no_serial"
{
  printf 'Device type: Security Key NFC by Yubico\nFirmware version: 5.7.4\n'
  printf 'Form factor: Keychain (USB-A)\nEnabled USB interfaces: FIDO\n\n'
  printf 'Applications\tUSB          \tNFC          \n'
  printf 'Yubico OTP  \tNot available\tNot available\n'
  printf 'FIDO U2F    \tEnabled      \tEnabled      \n'
  printf 'FIDO2       \tEnabled      \tEnabled      \n'
  printf 'OATH        \tNot available\tNot available\n'
  printf 'PIV         \tNot available\tNot available\n'
  printf 'OpenPGP     \tNot available\tNot available\n'
} > "$D/info"
fido5 "Not set" > "$D/fido"
run_info_nopiv "no serial" "$no_pcsc" ""
has "no serial" "Serial:   (none)"
has "no serial" "Model:    Security Key NFC by Yubico"
has "no serial" "OpenPGP is not available on this key."
has "no serial" "OTP is not available on this key."
has "no serial" "PIN: not set. set one with: sca security_key fido2_init"$'\n'
has "no serial" "list the credentials with: sca security_key fido2_credentials list (asks for the FIDO2 PIN)"
hasnt "no serial" "--device "
assert_eq 0 "$(grep -c -- "--device" "$D/argv.log")" "no serial: ykman --device calls"
assert_eq 1 "$(grep -c -- "^ykman fido info " "$D/argv.log")" "no serial: fido info calls"

# --- no key seen by either check: exit 1, one message naming both
reset_state
touch "$D/no_pcsc" "$D/no_keys"
output="$(sca security_key info 2>"$D/stderr")" && fail "no key: exit code 0"
assert_eq "" "$output" "no key: stdout"
assert_eq 1 "$(wc -l < "$D/stderr")" "no key: stderr lines"
output="$(cat "$D/stderr")"
has "no key" "No YubiKey detected."
has "no key" "PC/SC"
has "no key" "'ykman list' lists none"
assert_eq 0 "$(grep -c -- "--device" "$D/argv.log")" "no key: ykman --device calls"
reset_state
touch "$D/no_keys"
cat > "${shim_dir}/yubico-piv-tool" <<'EOF'
#!/bin/bash
echo "Failed to connect to yubikey." >&2
exit 1
EOF
output="$(sca security_key info 2>&1)" && fail "no key, piv connect fails: exit code 0"
has "no key, piv connect fails" "No YubiKey detected. PIV (PC/SC): could not connect; 'ykman list' lists none."

# --- neither yubico-piv-tool nor ykman: one message naming the install
reset_state
path="$(nopiv_path yubico-piv-tool ykman)"
output="$(PATH="$path" sca security_key info 2>"$D/stderr")" && fail "no tools: exit code 0"
assert_eq "" "$output" "no tools: stdout"
assert_eq 1 "$(wc -l < "$D/stderr")" "no tools: stderr lines"
output="$(cat "$D/stderr")"
has "no tools" "ykman is not installed"
has "no tools" "sca install --yubikey-support"

test_done
