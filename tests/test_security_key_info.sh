#!/bin/bash
# security_key info: the PIV section, with the PIN and PUK tries, the default
# value warning, the blocked PIN and PUK hints, every slot with a key or a
# certificate (a key-only slot, retired slots), its policies (firmware 5.3 and
# later, none on 5.2), and the entities configured for it; PIV with no ykman,
# or a piv info that fails. after it, a section for the key and one each for
# OpenPGP, FIDO2 and OTP, read with ykman info, openpgp info, fido info and
# otp info only, never anything that takes a PIN; ykman 4, 5.0 to 5.5 and 5.6
# layouts; the next-step hints; an
# application that is disabled, not available or can't be read; no ykman;
# and PIV that can't be read (no PIV tools, no PC/SC key, status fails), where
# the key is picked with ykman, a key without a serial included, and only no
# key seen by either check is an error.
#
# ykman, yubico-piv-tool, opensc-tool and the gpg tools are executable shims
# first on PATH, each logging its argv: ykman to $HOME/device/argv.log, with
# where its stdin comes from, and gpg, gpgconf and gpg-connect-agent to
# $HOME/device/gpg.log, which must stay empty; yubico-piv-tool to
# $HOME/device/piv.log. ykman prints the files in $HOME/device: info, openpgp,
# fido, otp, piv (piv info) and key-SLOT (piv keys info SLOT, "No key stored"
# without one); a fail_<file> file makes that call fail. yubico-piv-tool
# -a status lists a "Slot xx:" for each crt-xx file, with the PIN tries in
# pin_tries, and -a read-certificate prints it. ykman list and list --serials list the key, or the serials in
# $HOME/device/serials when there is one; with a no_serial file the key has
# no serial (a Security Key series key, read without --device), and with a
# no_keys file ykman lists none. with a no_pcsc file opensc-tool lists no
# reader.
#
# the sudo-with-a-touch line at the end of the FIDO2 section reads the
# mapping file (~/.config/Yubico/u2f_keys), sca's records
# (~/.sca/fido2_login/registered), and pam.d/sudo and pam_u2f.so under
# SCA_FIDO2_LOGIN_ROOT, a fake root. pamu2fcfg and sudo are shims that log
# to $HOME/device/pamu2fcfg.log and sudo.log, which must stay empty.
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
  "piv info" ) f=piv ;;
  "piv keys info "[0-9a-f][0-9a-f] )
    f=key-$4
    if [ ! -f "$D/$f" ] && [ ! -f "$D/fail_$f" ]; then
      echo "Error: No key stored in slot $(printf '%s' "$4" | tr 'a-f' 'A-F')." >&2
      exit 1
    fi ;;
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

# PIV: the certificates in the crt-SLOT files
cat > "${shim_dir}/yubico-piv-tool" <<'EOF'
#!/bin/bash
D="$HOME/device"
printf '%s\n' "$(printf '%q ' yubico-piv-tool "$@")" >> "$D/piv.log"
action='' slot=''
while [ $# -gt 0 ]; do
  case "$1" in
    -a ) action=$2; shift ;;
    -s ) slot=$2; shift ;;
  esac
  shift
done
case "$action" in
  status )
    printf 'Version:\t5.7.4\nSerial Number:\t%s\nCHUID:\tNo data available\nCCC:\tNo data available\n' "$(cat "$D/serial")"
    for f in "$D"/crt-*; do
      [ -f "$f" ] || continue
      printf 'Slot %s:\t\n\tAlgorithm:\tECCP256\n\tSubject DN:\tCN=x\n' "${f##*/crt-}"
    done
    printf 'PIN tries left:\t%s\n' "$(cat "$D/pin_tries" 2>/dev/null || echo 3)"
    exit 0 ;;
  read-certificate )
    if [ -f "$D/crt-$slot" ]; then cat "$D/crt-$slot"; exit 0; fi
    echo "Failed fetching certificate." >&2; exit 1 ;;
esac
exit 1
EOF

for tool in pamu2fcfg sudo; do
  cat > "${shim_dir}/${tool}" <<EOF
#!/bin/bash
printf '%s\n' "\$(printf '%q ' ${tool} "\$@")" >> "\$HOME/device/${tool}.log"
exit 1
EOF
done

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
root="$HOME/fido2-root"
export SCA_FIDO2_LOGIN_ROOT="$root"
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

# ykman 5.6 piv info for firmware 5.7.4: $1 the PIN tries, $2 the PUK tries
# ("3/3"), $3 the values still at their default ("pin puk mgmt", or ""), then
# the slots it lists, each with a key or a certificate
piv57() {
  local pin="$1" puk="$2" defaults="$3"
  shift 3
  printf 'PIV version:              5.7.4\nPIN tries remaining:      %s\n' "$pin"
  printf 'PUK tries remaining:      %s\nManagement key algorithm: AES192\n' "$puk"
  [[ " $defaults " == *" pin "* ]] && echo "WARNING: Using default PIN!"
  if [ "${puk%%/*}" = 0 ]; then
    echo "PUK is blocked"
  elif [[ " $defaults " == *" puk "* ]]; then
    echo "WARNING: Using default PUK!"
  fi
  [[ " $defaults " == *" mgmt "* ]] && echo "WARNING: Using default Management key!"
  printf 'CHUID: No data available\nCCC:   No data available\n'
  local slot
  for slot in "$@"; do
    printf 'Slot %s (SLOT):\n  Private key type: ECCP256\n\n' "$(printf '%s' "$slot" | tr 'a-f' 'A-F')"
  done
}

# ykman 5.6 piv info for firmware 5.2.7: no PUK tries, no default warnings,
# and only the slots with a certificate; $1 the PIN tries, then the slots
piv52() {
  printf 'PIV version:              5.2.7\nPIN tries remaining:      %s\n' "$1"
  printf 'Management key algorithm: TDES\nCHUID: No data available\nCCC:   No data available\n'
  shift
  local slot
  for slot in "$@"; do
    printf 'Slot %s (SLOT):\n  Private key type: EMPTY\n\n' "$(printf '%s' "$slot" | tr 'a-f' 'A-F')"
  done
}

# ykman piv keys info: $1 the slot, $2 the algorithm, $3 the PIN policy, $4
# the touch policy, as ykman names them
keyinfo() {
  printf 'Key slot:               %s (SLOT)\nAlgorithm:              %s\n' "$(printf '%s' "$1" | tr 'a-f' 'A-F')" "$2"
  printf 'Origin:                 GENERATED\nPIN required for use:   %s\nTouch required for use: %s\n' "$3" "$4"
}

# a self-signed certificate for the slot, with the common name given
crt() {
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
    -keyout "$D/key.pem" -out "$D/crt-$1" -subj "/CN=$2" -days 30 2>/dev/null \
    || fail "making the $1 certificate"
}

# a key with every application on, ykman 5.6, keys on the card, a FIDO2 PIN
# and both OTP slots programmed
reset_state() {
  rm -rf "$D" "$HOME/.sca" "$root" "$HOME/.config/Yubico"
  mkdir -p "$D"
  echo "$serial" > "$D/serial"
  : > "$D/argv.log"
  : > "$D/gpg.log"
  : > "$D/piv.log"
  sca config create all >/dev/null 2>&1 || fail "config create all"
  crt 9c "Test SubCA"
  piv57 3/3 3/3 "pin puk mgmt" 9c > "$D/piv"
  keyinfo 9c ECCP256 ONCE NEVER > "$D/key-9c"
  info5 > "$D/info"
  openpgp56 3 0 3 sig dec aut > "$D/openpgp"
  fido5 "8 attempt(s) remaining" > "$D/fido"
  otp programmed programmed > "$D/otp"
}

# the subject, expiry and algorithm lines of the certificate in a slot, as
# security_key info has always printed them
cert_lines() {
  local expires
  expires="$(openssl x509 -noout -enddate -in "$D/crt-$1" | sed 's/notAfter=//')"
  printf '  Subject:   %s\n  Expires:   %s\n  Algorithm: id-ecPublicKey' "$2" "$expires"
}

piv_head=$'YubiKey PIV Slot Information\n============================\n\n'

# the PIV part of the default key: factory PIN, PUK and management key, a
# certificate and a key in 9c, which is the subca's slot
piv_part() {
  printf 'YubiKey PIV Slot Information\n============================\n\n'
  printf 'PIN tries left: 3 of 3\nPUK tries left: 3 of 3\n'
  printf 'the PIN, PUK and management key are still the factory defaults: set them with sca security_key init --device %s subca\n\n' "$serial"
  printf 'Slot 9c (Digital Signature) - subca:\n%s\n' "$(cert_lines 9c "Test SubCA")"
  printf '  Key:       present, ECCP256\n  Policies:  PIN once, touch never'
}

# the PIV calls that read and change nothing: ykman piv info and piv keys info
# with --device and stdin closed, yubico-piv-tool -a status and
# -a read-certificate with --reader. $1 names the case
check_piv_calls() {
  local bad
  bad="$(grep -E "^ykman .*piv" "$D/argv.log" | \
    grep -vE "^ykman --device ${serial} piv (info|keys info [0-9a-f]{2})  < /dev/null$")"
  [ -z "$bad" ] || fail "$1: ykman piv calls other than the read-only ones: '$bad'"
  bad="$(grep -vE "^yubico-piv-tool --reader .* -a (status|read-certificate -s [0-9a-f]{2}) $" "$D/piv.log")"
  [ -z "$bad" ] || fail "$1: yubico-piv-tool calls other than the read-only ones: '$bad'"
}

# every check that holds in each case: exit 0, only the read-only ykman calls
# with stdin closed, no gpg tool. with no piv_expected, the PIV part is the
# default one, and first
run_info() {
  local label="$1"
  shift
  output="$(sca security_key info "$@" 2>&1)"
  assert_eq 0 "$?" "$label: exit code"
  local piv
  piv="${piv_expected:-$(piv_part)}"
  [ "${output:0:${#piv}}" = "$piv" ] || fail "$label: the PIV part: expected '$piv', got '$output'"
  local bad
  # security_key_id reads the serial with ykman --reader READER info
  bad="$(grep -vE "^ykman --reader .* info  < |^ykman --device ${serial} (info|openpgp info|fido info|otp info|piv info|piv keys info [0-9a-f]{2})  < /dev/null$|^ykman list (--serials )? < /dev/null$" "$D/argv.log")"
  [ -z "$bad" ] || fail "$label: ykman calls other than the read-only ones, or with stdin open: '$bad'"
  [ ! -s "$D/gpg.log" ] || fail "$label: gpg tools called: '$(cat "$D/gpg.log")'"
  [ ! -s "$D/pamu2fcfg.log" ] || fail "$label: pamu2fcfg called: '$(cat "$D/pamu2fcfg.log")'"
  [ ! -s "$D/sudo.log" ] || fail "$label: sudo called: '$(cat "$D/sudo.log")'"
  check_piv_calls "$label"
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
has "5.6" "touch never"$'\n\n'"YubiKey $serial"$'\n'"================"$'\n\n'"Model:    YubiKey 5 NFC"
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

# --- PIV: the read-only calls, one piv info and one piv keys info per slot
assert_eq 1 "$(calls "piv info")" "piv: piv info calls"
assert_eq 1 "$(calls "piv keys info 9c")" "piv: piv keys info 9c calls"
assert_eq 1 "$(calls "piv keys info")" "piv: piv keys info calls"
assert_eq 1 "$(grep -c -- "-a status" "$D/piv.log")" "piv: status calls"

# --- PIV: tries left, values no longer the defaults: no hint
reset_state
piv57 2/3 3/3 "" 9c > "$D/piv"
piv_expected="${piv_head}PIN tries left: 2 of 3
PUK tries left: 3 of 3

Slot 9c" run_info "piv tries" --device "$serial"
hasnt "piv tries" "factory default"
hasnt "piv tries" "unblock_pin"
hasnt "piv tries" "security_key reset"

# --- PIV: only the PIN is still the default
reset_state
piv57 3/3 3/3 "pin" 9c > "$D/piv"
piv_expected="${piv_head}PIN tries left: 3 of 3
PUK tries left: 3 of 3
the PIN is still the factory default: set it with sca security_key init --device $serial subca

Slot 9c" run_info "piv default pin" --device "$serial"
hasnt "piv default pin" "PUK and"

# --- PIV: the PUK and the management key are still the defaults
reset_state
piv57 3/3 3/3 "puk mgmt" 9c > "$D/piv"
piv_expected="$piv_head" run_info "piv default puk" --device "$serial"
has "piv default puk" "the PUK and management key are still the factory defaults: set them with sca security_key init --device $serial subca"

# --- PIV: the PIN blocked, the PUK not: unblock_pin
reset_state
piv57 0/3 3/3 "" 9c > "$D/piv"
piv_expected="${piv_head}PIN tries left: blocked
PUK tries left: 3 of 3
the PIN is blocked: unblock it with the PUK: sca security_key unblock_pin --device $serial subca

Slot 9c" run_info "piv pin blocked" --device "$serial"
hasnt "piv pin blocked" "security_key reset"

# --- PIV: the PIN and the PUK blocked: reset
reset_state
piv57 0/3 0/3 "" 9c > "$D/piv"
piv_expected="$piv_head" run_info "piv pin and puk blocked" --device "$serial"
has "piv pin and puk blocked" "PIN tries left: blocked"$'\n'"PUK tries left: blocked"$'\n'
has "piv pin and puk blocked" "the PIN and the PUK are blocked: only a PIV reset recovers the key, and it erases every PIV key and certificate on it: sca security_key reset --device $serial subca"
hasnt "piv pin and puk blocked" "unblock_pin"

# --- PIV: the PUK blocked alone: reset, should the PIN be blocked too
reset_state
piv57 3/3 0/3 "" 9c > "$D/piv"
piv_expected="$piv_head" run_info "piv puk blocked" --device "$serial"
has "piv puk blocked" "the PUK is blocked: if the PIN gets blocked too, only a PIV reset recovers the key, and it erases every PIV key and certificate on it: sca security_key reset --device $serial subca"
hasnt "piv puk blocked" "unblock_pin"

# --- PIV: a certificate in retired slot 83, the ca's, and a key without a
# certificate in slot 95, with their policies; two entities: <entity>
reset_state
echo "export ca_pkcs11_id=06" >> "$HOME/.sca/config/sca.config"
crt 83 "Test CA"
piv57 3/3 3/3 "pin puk mgmt" 9c 83 95 > "$D/piv"
keyinfo 83 RSA2048 ALWAYS CACHED > "$D/key-83"
keyinfo 95 ECCP384 NEVER NEVER > "$D/key-95"
piv_expected="${piv_head}PIN tries left: 3 of 3
PUK tries left: 3 of 3
the PIN, PUK and management key are still the factory defaults: set them with sca security_key init --device $serial <entity>

Slot 9c (Digital Signature) - subca:
$(cert_lines 9c "Test SubCA")
  Key:       present, ECCP256
  Policies:  PIN once, touch never

Slot 83 (Retired Key 2) - ca:
$(cert_lines 83 "Test CA")
  Key:       present, RSA2048
  Policies:  PIN always, touch cached

Slot 95 (Retired Key 20):
  Certificate: none
  Key:       present, ECCP384
  Policies:  PIN never, touch never

YubiKey $serial" run_info "piv retired and key-only" --device "$serial"
assert_eq 3 "$(calls "piv keys info")" "piv retired and key-only: piv keys info calls"

# --- PIV: a certificate with no key; a slot ykman lists that piv keys info
# can't read
reset_state
crt 9a "Test Auth"
piv57 3/3 3/3 "" 9a 9c > "$D/piv"
printf 'Error: Failed to read metadata\n' > "$D/fail_key-9c"
piv_expected="$piv_head" run_info "piv no key" --device "$serial"
has "piv no key" "Slot 9a (PIV Authentication):"$'\n'"$(cert_lines 9a "Test Auth")"$'\n'"  Key:       none"$'\n\n'
has "piv no key" "  Key:       (could not read: Error: Failed to read metadata)"$'\n\n'"YubiKey"

# --- PIV: two entities on one slot, and one configured for another key
reset_state
{
  echo "export user_use_security_key=true"
  echo "export user_pkcs11_id=02"
  echo "export host_use_security_key=true"
  echo "export host_security_key_id=1111111"
  echo "export host_pkcs11_id=02"
} >> "$HOME/.sca/config/sca.config"
piv_expected="$piv_head" run_info "piv two entities" --device "$serial"
has "piv two entities" "Slot 9c (Digital Signature) - subca, user:"
has "piv two entities" "sca security_key init --device $serial <entity>"
hasnt "piv two entities" "host"

# --- PIV: nothing in the slots
reset_state
rm "$D/crt-9c" "$D/key-9c"
piv57 3/3 3/3 "pin puk mgmt" > "$D/piv"
piv_expected="${piv_head}PIN tries left: 3 of 3
PUK tries left: 3 of 3
the PIN, PUK and management key are still the factory defaults: set them with sca security_key init --device $serial <entity>

No keys or certificates in the PIV slots.

YubiKey $serial" run_info "piv empty" --device "$serial"
assert_eq 0 "$(calls "piv keys info")" "piv empty: piv keys info calls"

# --- PIV on firmware 5.2: no PUK tries, no policies, no piv keys info
reset_state
crt 82 "Test CA"
piv52 3 9c 82 > "$D/piv"
piv_expected="${piv_head}PIN tries left: 3
PUK tries left: (not reported by this firmware)

Slot 9c (Digital Signature) - subca:
$(cert_lines 9c "Test SubCA")
  Key:       (not reported by this firmware)
  Policies:  (not reported by this firmware)

Slot 82 (Retired Key 1) - ca:
$(cert_lines 82 "Test CA")
  Key:       (not reported by this firmware)
  Policies:  (not reported by this firmware)

YubiKey $serial" run_info "piv 5.2" --device "$serial"
assert_eq 0 "$(calls "piv keys info")" "piv 5.2: piv keys info calls"

# --- PIV on firmware 5.2, the PIN blocked: unblock_pin (the PUK isn't known)
reset_state
piv52 0 9c > "$D/piv"
piv_expected="$piv_head" run_info "piv 5.2 pin blocked" --device "$serial"
has "piv 5.2 pin blocked" "PIN tries left: blocked"
has "piv 5.2 pin blocked" "sca security_key unblock_pin --device $serial subca"

# --- PIV: piv info fails: said so, then what yubico-piv-tool reads
reset_state
printf 'Error: Failed to connect to the PIV application\n' > "$D/fail_piv"
echo 2 > "$D/pin_tries"
piv_expected="${piv_head}PIV details: could not read: Error: Failed to connect to the PIV application
PIN tries left: 2

Slot 9c (Digital Signature) - subca:
$(cert_lines 9c "Test SubCA")

YubiKey $serial" run_info "piv info fails" --device "$serial"
assert_eq 0 "$(calls "piv keys info")" "piv info fails: piv keys info calls"
hasnt "piv info fails" "need ykman"
has "piv info fails" "PIN: set, 8 tries left"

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

# --- sudo with a touch: one line at the end of the FIDO2 section
user="$(id -un)"
handle="khAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
handle2="khBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB"
touch_prefix="sudo with a touch:"
see_status="see: sca security_key fido2_login status"
install_first="install pam_u2f with: sca install --fido2, then"

# the mapping file, with the user's handles given
u2f_keys() {
  mkdir -p "$HOME/.config/Yubico"
  local line="$user" h
  for h in "$@"; do line="$line:$h,pubkey,es256,+presence"; done
  printf '%s\n' "$line" > "$HOME/.config/Yubico/u2f_keys"
}

# sca's record of a key: $1 the serial, $2 the handle
u2f_record() {
  mkdir -p "$HOME/.sca/fido2_login"
  printf '%s %s %s\n' "$1" "$user" "${2:0:16}" >> "$HOME/.sca/fido2_login/registered"
}

# pam.d/sudo under the fake root: $1 block (sca's lines), other (a pam_u2f
# line sca didn't add) or plain
pam_sudo() {
  mkdir -p "$root/etc/pam.d"
  {
    echo "#%PAM-1.0"
    echo "# auth sufficient pam_u2f.so, commented out"
    case "$1" in
      block ) printf '%s\n%s\n' "# added by sca security_key fido2_login enable sudo" \
        "auth       sufficient   pam_u2f.so cue" ;;
      other ) echo "auth sufficient pam_u2f.so" ;;
    esac
    echo "@include common-auth"
  } > "$root/etc/pam.d/sudo"
}

pam_module() {
  mkdir -p "$root/usr/lib/x86_64-linux-gnu/security"
  : > "$root/usr/lib/x86_64-linux-gnu/security/pam_u2f.so"
}

# the sudo-with-a-touch line of the output, after the credentials hint
touch_line() {
  printf '%s\n' "$output" | grep -A1 '^list the credentials with: ' | sed -n 2p
}

# runs info and checks the line: $1 the label, $2 the line expected. stderr
# must be empty
check_touch() {
  local label="$1" expected="$2"
  sca security_key info --device "$serial" 2>"$D/stderr" >/dev/null
  assert_eq "" "$(cat "$D/stderr")" "$label: stderr"
  : > "$D/argv.log"
  run_info "$label" --device "$serial"
  assert_eq "$expected" "$(touch_line)" "$label: line"
  assert_eq 1 "$(printf '%s\n' "$output" | grep -c "^$touch_prefix")" "$label: lines"
}

# f: nothing set up, no pam_u2f: the install, then register. nothing created
reset_state
check_touch "touch off, no module" "$touch_prefix off. $install_first set it up with: sca security_key fido2_login register"
[ -e "$HOME/.config/Yubico" ] && fail "touch off, no module: ~/.config/Yubico created"
[ -e "$HOME/.sca/fido2_login" ] && fail "touch off, no module: ~/.sca/fido2_login created"
assert_eq 1 "$(calls "fido info")" "touch off, no module: fido info calls"

# g: the tools, nothing registered
reset_state
pam_module
pam_sudo block
check_touch "touch off" "$touch_prefix off. set it up with: sca security_key fido2_login register"

# g: another key registered: --backup
reset_state
pam_module
pam_sudo block
u2f_keys "$handle2"
u2f_record 12345678 "$handle2"
check_touch "touch other serial" "$touch_prefix off. set it up with: sca security_key fido2_login register --backup"

# g: a stale record (its handle is no longer in the mapping file)
reset_state
pam_module
pam_sudo block
u2f_keys "$handle2"
u2f_record "$serial" "$handle"
check_touch "touch stale record" "$touch_prefix off. set it up with: sca security_key fido2_login register --backup"

# g: a record but no mapping file
reset_state
pam_module
pam_sudo block
u2f_record "$serial" "$handle"
check_touch "touch no mapping file" "$touch_prefix off. set it up with: sca security_key fido2_login register"

# c: registered and sca's block
reset_state
pam_module
pam_sudo block
u2f_keys "$handle2" "$handle"
u2f_record 12345678 "$handle2"
u2f_record "$serial" "$handle"
check_touch "touch on" "$touch_prefix on for this key"

# d: registered, a pam_u2f line sca didn't add
reset_state
pam_module
pam_sudo other
u2f_keys "$handle"
u2f_record "$serial" "$handle"
check_touch "touch other line" "$touch_prefix registered; sudo has a pam_u2f line sca didn't add. $see_status"

# e: registered, no block
reset_state
pam_module
pam_sudo plain
u2f_keys "$handle"
u2f_record "$serial" "$handle"
check_touch "touch not on" "$touch_prefix registered, not on. turn it on with: sca security_key fido2_login enable sudo"

# e: registered, no sudo PAM file
reset_state
pam_module
u2f_keys "$handle"
u2f_record "$serial" "$handle"
check_touch "touch no pam file" "$touch_prefix registered, not on. turn it on with: sca security_key fido2_login enable sudo"

# e: registered, no block, no module
reset_state
pam_sudo plain
u2f_keys "$handle"
u2f_record "$serial" "$handle"
check_touch "touch not on, no module" "$touch_prefix registered, not on. $install_first turn it on with: sca security_key fido2_login enable sudo"

# e: an unreadable PAM file counts as no block, and adds nothing to stderr
if [ "$(id -u)" != 0 ]; then
  reset_state
  pam_module
  pam_sudo block
  chmod 000 "$root/etc/pam.d/sudo"
  u2f_keys "$handle"
  u2f_record "$serial" "$handle"
  check_touch "touch unreadable pam file" "$touch_prefix registered, not on. turn it on with: sca security_key fido2_login enable sudo"
  chmod 600 "$root/etc/pam.d/sudo"
fi

# a: the mapping file is a symlink: the warning, whatever else is set up
reset_state
pam_module
pam_sudo block
u2f_keys "$handle"
u2f_record "$serial" "$handle"
mv "$HOME/.config/Yubico/u2f_keys" "$HOME/u2f_keys"
ln -s "$HOME/u2f_keys" "$HOME/.config/Yubico/u2f_keys"
check_touch "touch symlink" "$touch_prefix warning: $HOME/.config/Yubico/u2f_keys is a symlink. $see_status"

# no line when FIDO2 is disabled, or fido info fails
reset_state
info5 Enabled Disabled > "$D/info"
run_info "touch fido disabled" --device "$serial"
hasnt "touch fido disabled" "$touch_prefix"
reset_state
printf 'Error: No access to FIDO device\n' > "$D/fail_fido"
run_info "touch fido fails" --device "$serial"
hasnt "touch fido fails" "$touch_prefix"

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

# --- no ykman: the PIN tries and the certificates yubico-piv-tool reads, one
# line naming what needs ykman, and one line instead of the four sections
reset_state
crt 83 "Test CA"
noykman_path="$HOME/bin-noykman"
mkdir -p "$noykman_path"
for tool in bash cat getopt grep awk sed wc tr mkdir rm head cut sort dirname \
    basename readlink date expr openssl yubico-piv-tool opensc-tool; do
  ln -s "$(command -v "$tool")" "$noykman_path/$tool"
done
output="$(PATH="$noykman_path" sca security_key info 2>&1)"
assert_eq 0 "$?" "no ykman: exit code"
expected="$(printf 'YubiKey PIV Slot Information\n============================\n\n'
  printf 'PIN tries left: 3\n'
  printf 'PUK tries, default warnings, key-only slots and policies need ykman: install it with sca install --yubikey-support\n\n'
  printf 'Slot 9c (Digital Signature) - subca:\n%s\n\n' "$(cert_lines 9c "Test SubCA")"
  printf 'Slot 83 (Retired Key 2):\n%s\n\n' "$(cert_lines 83 "Test CA")"
  printf "ykman not found: install it with sca install --yubikey-support to see the key's OpenPGP, FIDO2 and OTP applications.")"
assert_eq "$expected" "$output" "no ykman: output"
assert_eq "" "$(cat "$D/argv.log")" "no ykman: ykman calls"
check_piv_calls "no ykman"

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
      basename readlink date expr id openssl yubico-piv-tool opensc-tool ykman; do
    for skip in "$@"; do [ "$tool" = "$skip" ] && continue 2; done
    ln -s "$(command -v "$tool")" "$dir/$tool"
  done
  echo "$dir"
}

# f: the module but no pamu2fcfg on PATH
reset_state
pam_module
path="$(nopiv_path)"
PATH="$path" check_touch "touch off, no pamu2fcfg" "$touch_prefix off. $install_first set it up with: sca security_key fido2_login register"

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
has "no serial" "sudo with a touch: sca can't tell for a key with no serial. see: sca security_key fido2_login status"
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
