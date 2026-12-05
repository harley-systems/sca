security_key_info() {
  local device=''
  local OPTS
  OPTS=$(getopt -o h --long help,device: -n "sca security_key info" -- "$@") || error "failed parsing options. use sca security_key info -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_info_help
        return
        ;;
      --device )
        device=$2
        shift;shift
        ;;
      -- )
        shift
        break
        ;;
      * )
        break
        ;;
    esac
  done

  log_detailed "security_key_info: started (device:'$device')"

  # PIV is read only when it can be. when it can't, piv_reason says why, and
  # the key is picked with ykman instead, so a key without PIV, or a setup
  # without the PIV tools, still shows its other applications.
  local piv_reason='' selected_device='' tool
  for tool in yubico-piv-tool opensc-tool; do
    if ! command -v "$tool" &> /dev/null; then
      piv_reason="$tool not found (install it with sca install --yubikey-support)"
      break
    fi
  done
  if [ -z "$piv_reason" ]; then
    # security_key_select_device is called only when it can succeed: its
    # errors are printed as soon as it fails. with more than one key and no
    # --device, it still refuses.
    local attached
    attached=$(security_key_id --security-key-type yubikey | awk '$2 != "-" && $2 != "" { print $1 }')
    log_detailed "security_key_info: PC/SC keys:'$(printf '%s' "$attached" | tr '\n' ' ')'"
    if { [ -z "$device" ] && [ -n "$attached" ]; } || \
        { [ -n "$device" ] && printf '%s\n' "$attached" | grep -qxF -- "$device"; }; then
      # every yubico-piv-tool call names the reader of the selected key. left
      # to itself, yubico-piv-tool reads whichever key it finds first.
      selected_device=$(security_key_select_device "$device") || exit $?
    else
      piv_reason="no smart-card (PC/SC) interface lists this key: a Security "\
"Key series key has none; on a YubiKey 5, check that CCID is enabled and "\
"pcscd is running"
    fi
  fi
  local reader_option=()
  [ -n "$selected_device" ] && reader_option=(--reader "${selected_device#*$'\t'}")

  local status_output
  if [ -z "$piv_reason" ]; then
    status_output=$(yubico-piv-tool "${reader_option[@]}" -a status 2>&1)
    if [ $? -ne 0 ]; then
      if printf '%s\n' "$status_output" | grep -q "Failed to connect"; then
        piv_reason="could not connect"
      else
        piv_reason=$(security_key_info_last_line "$status_output")
        piv_reason=${piv_reason:-yubico-piv-tool -a status failed}
      fi
    fi
  fi
  log_detailed "security_key_info: piv_reason:'$piv_reason' selected_device:'$selected_device'"

  if [ -n "$piv_reason" ]; then
    # the serial of the key PC/SC picked, if it did; else ykman picks one
    local serial="${selected_device%%$'\t'*}"
    if ! command -v ykman &> /dev/null; then
      error "No YubiKey can be read: PIV: $piv_reason, and ykman is not "\
"installed. install them with sca install --yubikey-support." 1
    fi
    if [ -z "$(ykman list </dev/null 2>/dev/null | awk 'NF')" ]; then
      error "No YubiKey detected. PIV (PC/SC): $piv_reason; 'ykman list' "\
"lists none. Please insert a YubiKey." 1
    fi
    if [ -z "$selected_device" ]; then
      serial=$(security_key_ykman_select_device security_key_info "$device") || exit $?
    fi
    security_key_info_heading "YubiKey PIV Slot Information"
    echo ""
    echo "PIV: not read: $piv_reason"
    if [ -z "$selected_device" ]; then
      security_key_info_applications "$serial" ykman
    else
      security_key_info_applications "$serial"
    fi
    log_detailed "security_key_info: finished"
    return 0
  fi

  echo "YubiKey PIV Slot Information"
  echo "============================"
  echo ""

  # Slots to check (standard + first retired slot commonly used for CA)
  local slots=("9a:PIV Authentication" "9c:Digital Signature" "9d:Key Management" "9e:Card Authentication" "82:Retired Key 1 (CA)")

  for slot_info in "${slots[@]}"; do
    local slot="${slot_info%%:*}"
    local slot_name="${slot_info#*:}"

    # Try to read certificate from slot
    local cert_output
    cert_output=$(yubico-piv-tool "${reader_option[@]}" -a read-certificate -s "$slot" 2>&1)

    if echo "$cert_output" | grep -q "Failed\|error"; then
      continue
    fi

    # Parse certificate details
    local subject not_after key_algo
    subject=$(echo "$cert_output" | openssl x509 -noout -subject -nameopt multiline 2>/dev/null | grep "commonName" | sed 's/.*= //')
    [ -z "$subject" ] && subject=$(echo "$cert_output" | openssl x509 -noout -subject 2>/dev/null | sed 's/subject=//' | cut -c1-50)
    not_after=$(echo "$cert_output" | openssl x509 -noout -enddate 2>/dev/null | sed 's/notAfter=//')
    key_algo=$(echo "$cert_output" | openssl x509 -noout -text 2>/dev/null | grep "Public Key Algorithm" | head -1 | sed 's/.*: //')

    echo "Slot $slot ($slot_name):"
    echo "  Subject:   $subject"
    echo "  Expires:   $not_after"
    echo "  Algorithm: $key_algo"
    echo ""
  done

  echo "Note: Use 'sca security_key verify <entity>' to test if private keys are present."

  security_key_info_applications "${selected_device%%$'\t'*}"

  log_detailed "security_key_info: finished"
}
################################################################################
# prints what is set up on the key's other applications, after the PIV slots:
# a section for the key itself, then OpenPGP, FIDO2 and OTP. it reads them
# with ykman only, and only with what takes no PIN and changes nothing: info,
# openpgp info, fido info and otp info, each with stdin from /dev/null so
# ykman can never ask for anything. an application that is off or that can't
# be read is reported in its section, and the command still exits 0.
#
# parameters
#   serial - the serial of the key the PIV part read, or the one ykman picked
#   source - ykman when ykman picked the key: then an empty serial is a key
#            without one (a Security Key series key), and ykman is run
#            without --device
security_key_info_applications() {
  local serial="$1"
  local source="$2"
  if ! command -v ykman &> /dev/null; then
    echo ""
    echo "ykman not found: install it with sca install --yubikey-support to see "\
"the key's OpenPGP, FIDO2 and OTP applications."
    return 0
  fi
  if ! [[ "$serial" =~ ^[0-9]+$ ]] && ! [ "$source:$serial" = "ykman:" ]; then
    echo ""
    echo "the key's serial could not be read with ykman (got '${serial}'), so its "\
"OpenPGP, FIDO2 and OTP applications are not shown."
    return 0
  fi
  log_detailed "security_key_info_applications: serial=$serial"
  security_key_info_key "$serial"
  local info=$security_key_info_device
  security_key_info_openpgp "$serial" "$info"
  security_key_info_fido2 "$serial" "$info"
  security_key_info_otp "$serial" "$info"
}
################################################################################
# prints the last non-empty line of the text
#
# parameters
#   text - a tool's output
security_key_info_last_line() {
  printf '%s\n' "$1" | awk 'NF { line = $0 } END { print line }'
}
################################################################################
# prints " --device SERIAL" for a key with a serial, or nothing for a key
# without one, for the commands the sections suggest
#
# parameters
#   serial - the yubikey serial, or empty
security_key_info_device_arg() {
  [ -z "$1" ] || printf ' --device %s' "$1"
}
################################################################################
# runs 'ykman --device SERIAL ARGS...' (without --device for a key without a
# serial) with stdin from /dev/null, and leaves its output, stdout and stderr,
# in security_key_info_output. on failure it prints "could not read: <ykman's
# last non-empty line>" and returns 1.
#
# parameters
#   serial  - the yubikey serial, or empty
#   args... - the ykman command (info, openpgp info, fido info, otp info)
security_key_info_ykman() {
  local serial="$1"
  shift
  local ykman_device=()
  [ -n "$serial" ] && ykman_device=(--device "$serial")
  security_key_info_output=$(ykman "${ykman_device[@]}" "$@" </dev/null 2>&1)
  local rc=$?
  log_detailed "security_key_info_ykman: ykman ${ykman_device[*]} $* exited $rc"
  [ $rc -eq 0 ] && return 0
  local last
  last=$(security_key_info_last_line "$security_key_info_output")
  echo "could not read: ${last:-ykman$(security_key_info_device_arg "$serial") $* exited $rc}"
  return 1
}
################################################################################
# prints a heading underlined with '='
#
# parameters
#   title - the heading
security_key_info_heading() {
  echo "$1"
  printf '%s\n' "$1" | sed 's/./=/g'
}
################################################################################
# prints the USB state of each application in the output of 'ykman info', one
# "<name><TAB><state>" line per application, with the state lower-cased
# (enabled, disabled, not available) and OTP for ykman 5's "Yubico OTP". the
# columns of the table are tab-separated, padded with spaces. on a key without
# NFC, ykman prints neither the NFC column nor the USB/NFC headers, so the
# header line is just "Applications".
#
# parameters
#   info - the output of 'ykman info'
security_key_info_parse_applications() {
  printf '%s\n' "$1" | awk '
    { sub(/\r$/, "") }
    /^Applications([ \t]|$)/ { table = 1; next }
    table && !NF { exit }
    table {
      line = $0
      gsub(/\t/, "  ", line)
      n = split(line, col, /  +/)
      if (n < 2) next
      name = col[1]; state = tolower(col[2])
      sub(/[ \t]+$/, "", name)
      if (name == "Yubico OTP") name = "OTP"
      printf "%s\t%s\n", name, state
    }'
}
################################################################################
# prints the USB state of one application (enabled, disabled, not available),
# or nothing when ykman info could not be read or doesn't list it
#
# parameters
#   info - the output of 'ykman info'
#   name - the application as security_key_info_parse_applications names it
security_key_info_app_state() {
  security_key_info_parse_applications "$1" | awk -F'\t' -v name="$2" '$1 == name { print $2; exit }'
}
################################################################################
# prints the label's value in ykman output ("Label: value"), or nothing
#
# parameters
#   info  - ykman's output
#   label - the label, without the colon
security_key_info_value() {
  printf '%s\n' "$1" | awk -v label="$2:" '
    { sub(/\r$/, "") }
    index($0, label) == 1 {
      v = substr($0, length(label) + 1)
      sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v)
      print v; exit
    }'
}
################################################################################
# the section for the key: model, serial, firmware and the applications. it
# leaves the output of 'ykman info' in security_key_info_device, or empty if
# it could not be read
#
# parameters
#   serial - the yubikey serial, or empty
security_key_info_key() {
  local serial="$1"
  security_key_info_device=''
  echo ""
  security_key_info_heading "YubiKey ${serial:-(no serial)}"
  echo ""
  security_key_info_ykman "$serial" info || return 0
  local info=$security_key_info_output
  security_key_info_device=$info
  echo "Model:    $(security_key_info_value "$info" "Device type")"
  echo "Serial:   ${serial:-(none)}"
  echo "Firmware: $(security_key_info_value "$info" "Firmware version")"
  local apps
  apps=$(security_key_info_parse_applications "$info")
  if [ -z "$apps" ]; then
    echo "Applications: (could not parse the applications from ykman info)"
    return 0
  fi
  echo "Applications (USB):"
  local name state
  while IFS=$'\t' read -r name state; do
    printf '  %-14s%s\n' "$name:" "$state"
  done <<< "$apps"
}
################################################################################
# prints why an application's section has nothing more to show and returns 1
# when it is disabled or not available on the key; returns 0 otherwise, also
# when its state is unknown
#
# parameters
#   serial - the yubikey serial, or empty
#   info   - the output of 'ykman info'
#   name   - the application as security_key_info_parse_applications names it
#   app    - the application as 'ykman config usb --enable' names it
security_key_info_app_off() {
  local serial="$1" info="$2" name="$3" app="$4"
  case "$(security_key_info_app_state "$info" "$name")" in
    disabled )
      echo "$name is disabled on this key. enable it with: ykman"\
"$(security_key_info_device_arg "$serial") config usb --enable $app"
      return 1 ;;
    "not available" )
      echo "$name is not available on this key."
      return 1 ;;
  esac
  return 0
}
################################################################################
# the OpenPGP section: the PIN tries left, the keys on the card with their
# fingerprints and touch policies (ykman 5.6 and later lists them; older ykman
# lists only the touch policies), and what to run next
#
# parameters
#   serial - the yubikey serial, or empty
#   info   - the output of 'ykman info'
security_key_info_openpgp() {
  local serial="$1" info="$2"
  echo ""
  security_key_info_heading "OpenPGP"
  echo ""
  security_key_info_app_off "$serial" "$info" OpenPGP OPENPGP || return 0
  if ! security_key_info_ykman "$serial" openpgp info; then
    echo "if gpg is using the key, stop its scdaemon and retry: gpgconf --kill scdaemon"
    return 0
  fi
  local pgp=$security_key_info_output
  local user reset admin
  user=$(security_key_info_value "$pgp" "PIN tries remaining" | grep -o '^[0-9]*')
  reset=$(security_key_info_value "$pgp" "Reset code tries remaining" | grep -o '^[0-9]*')
  admin=$(security_key_info_value "$pgp" "Admin PIN tries remaining" | grep -o '^[0-9]*')
  if [ -n "$user" ] && [ -n "$reset" ] && [ -n "$admin" ]; then
    echo "PIN tries left: user $user, reset code $reset, admin $admin"
  else
    echo "PIN tries left: (could not parse them from ykman openpgp info)"
  fi

  local policies
  policies=$(security_key_openpgp_parse_touch_policies "$pgp")
  # ykman before 5.6 prints a "Touch policies" block (from firmware 4.2.6) and
  # no fingerprints; 5.6 and later prints a block per key on the card and no
  # "Touch policies" block, so a card with no key there shows neither. that
  # is told apart from an older ykman by the firmware: below 4.2.6 neither
  # ykman lists anything.
  local layout=old
  local firmware
  firmware=$(security_key_info_value "$info" "Firmware version")
  if ! printf '%s\n' "$pgp" | grep -qE '^[[:space:]]*Touch policies:?[[:space:]]*$'; then
    if printf '%s\n' "$pgp" | grep -qE '^(Signature|Decryption|Authentication) key:[[:space:]]*$' || \
        { [ -n "$firmware" ] && \
          [ "$(printf '%s\n' 4.2.6 "$firmware" | sort -V | head -n 1)" = 4.2.6 ]; }; then
      layout=new
    fi
  fi
  log_detailed "security_key_info_openpgp: layout=$layout firmware='$firmware' tries='$user/$reset/$admin'"

  local k label policy
  if [ $layout = new ]; then
    local fprs any_key=false fpr
    fprs=$(printf '%s\n' "$pgp" | awk '
      BEGIN { name["Signature"] = "sig"; name["Decryption"] = "dec"
              name["Authentication"] = "aut" }
      { sub(/\r$/, "") }
      /^(Signature|Decryption|Authentication) key:[ \t]*$/ {
        key = name[substr($0, 1, index($0, " ") - 1)]; next }
      key && /^[ \t]+Fingerprint:?[ \t]+/ {
        line = $0
        match(line, /^[ \t]+Fingerprint:?[ \t]+/)
        fpr = substr(line, RLENGTH + 1)
        sub(/[ \t]+$/, "", fpr)
        print key, fpr
        next
      }
      /^[^ \t]/ { key = "" }')
    echo "Keys on the card:"
    for k in sig:signature dec:encryption aut:authentication; do
      label=${k#*:}
      k=${k%%:*}
      fpr=$(printf '%s\n' "$fprs" | awk -v k="$k" '$1 == k { print substr($0, length(k) + 2); exit }')
      policy=$(printf '%s\n' "$policies" | awk -v k="$k" '$1 == k { $1 = ""; sub(/^ /, ""); print; exit }')
      if [ -n "$fpr" ]; then
        any_key=true
        printf '  %-16s%s, touch policy %s\n' "$label:" "$fpr" "${policy:-(unknown)}"
      else
        printf '  %-16s%s\n' "$label:" "(empty)"
      fi
    done
  else
    if [ -n "$policies" ]; then
      echo "Touch policies:"
      for k in sig:signature dec:encryption aut:authentication att:attestation; do
        label=${k#*:}
        k=${k%%:*}
        policy=$(printf '%s\n' "$policies" | awk -v k="$k" '$1 == k { $1 = ""; sub(/^ /, ""); print; exit }')
        [ -n "$policy" ] && printf '  %-16s%s\n' "$label:" "$policy"
      done
    fi
    echo "which slots hold a key is listed from ykman 5.6 on (gpg --card-status shows it)"
  fi

  if [ "$user" = 0 ]; then
    if [ "$admin" = 0 ] && [ -n "$reset" ] && [ "$reset" != 0 ]; then
      echo "the user PIN is blocked: unblock it with the reset code: "\
"sca security_key openpgp_unblock_pin$(security_key_info_device_arg "$serial") --reset-code"
    else
      echo "the user PIN is blocked: unblock it with: "\
"sca security_key openpgp_unblock_pin$(security_key_info_device_arg "$serial")"
    fi
  fi
  if [ "$admin" = 0 ]; then
    echo "the admin PIN is blocked: only an OpenPGP reset recovers it, and it "\
"deletes the OpenPGP keys: sca security_key openpgp_reset$(security_key_info_device_arg "$serial")"
  fi
  if [ $layout = new ] && [ $any_key = false ]; then
    echo "no OpenPGP keys on the card: set the PINs with sca security_key "\
"openpgp_init$(security_key_info_device_arg "$serial"), then create or move keys with sca security_key openpgp_key"
  fi
}
################################################################################
# the FIDO2 section: whether a PIN is set and its tries left. the credentials
# are not listed: that takes the PIN (sca security_key fido2_credentials list)
#
# parameters
#   serial - the yubikey serial, or empty
#   info   - the output of 'ykman info'
security_key_info_fido2() {
  local serial="$1" info="$2"
  echo ""
  security_key_info_heading "FIDO2"
  echo ""
  security_key_info_app_off "$serial" "$info" FIDO2 FIDO2 || return 0
  if ! security_key_info_ykman "$serial" fido info; then
    echo "if the key can't be reached over FIDO (HID), install the udev rules: sca install --fido2"
    return 0
  fi
  local fido=$security_key_info_output
  local security_key_fido2_pin_state='' security_key_fido2_pin_retries=''
  local security_key_fido2_min_pin_length=''
  security_key_fido2_init_parse_info "$fido"
  log_detailed "security_key_info_fido2: pin state=$security_key_fido2_pin_state retries=$security_key_fido2_pin_retries"
  case "$security_key_fido2_pin_state" in
    not_set )
      echo "PIN: not set. set one with: sca security_key fido2_init$(security_key_info_device_arg "$serial")" ;;
    set )
      echo "PIN: set, $security_key_fido2_pin_retries tries left" ;;
    blocked )
      echo "PIN: blocked. only a FIDO2 reset recovers it, and it deletes every "\
"passkey and resident SSH key on the key: sca security_key fido2_reset$(security_key_info_device_arg "$serial")" ;;
    power_cycle )
      echo "PIN: blocked until the key is unplugged: unplug it and plug it back in" ;;
    * )
      local pin_line
      pin_line=$(printf '%s\n' "$fido" | grep -E '^[[:space:]]*PIN(:| is )' | head -n 1 | \
        sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
      echo "${pin_line:-PIN: (could not parse it from ykman fido info)}" ;;
  esac
  echo "list the credentials with: sca security_key fido2_credentials list"\
"$(security_key_info_device_arg "$serial") (asks for the FIDO2 PIN)"
}
################################################################################
# the OTP section: whether slots 1 and 2 are programmed
#
# parameters
#   serial - the yubikey serial, or empty
#   info   - the output of 'ykman info'
security_key_info_otp() {
  local serial="$1" info="$2"
  echo ""
  security_key_info_heading "OTP"
  echo ""
  security_key_info_app_off "$serial" "$info" OTP OTP || return 0
  security_key_info_ykman "$serial" otp info || return 0
  local otp=$security_key_info_output
  local slot state slot2=''
  for slot in 1 2; do
    state=$(security_key_otp_parse_slot "$otp" "$slot")
    case "$state" in
      programmed|empty ) ;;
      * ) state="(could not parse it from ykman otp info)" ;;
    esac
    echo "Slot $slot: $state"
    [ "$slot" = 2 ] && slot2=$state
  done
  if [ "$slot2" = empty ]; then
    echo "set up challenge-response in slot 2 with: sca security_key otp_chalresp "\
"setup$(security_key_info_device_arg "$serial")"
  fi
}
security_key_info_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
