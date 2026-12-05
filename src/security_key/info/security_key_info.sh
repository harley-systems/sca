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

  security_key_info_heading "YubiKey PIV Slot Information"
  local serial="${selected_device%%$'\t'*}"
  security_key_info_piv "$serial" "$status_output" "${reader_option[@]}"

  security_key_info_applications "$serial"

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
# the PIV section, after its heading: the PIN and PUK tries left, which of the
# PIN, PUK and management key are still the factory defaults, what to run
# when one is blocked, then every slot that holds a key or a certificate, with
# its key and policies and the sca entities configured for it. it reads the
# key with ykman piv info and piv keys info (stdin from /dev/null, always with
# --device SERIAL) and yubico-piv-tool -a status and -a read-certificate (with
# the key's --reader): nothing that takes a PIN or changes the key. without
# ykman, or when ykman can't read PIV, it shows what yubico-piv-tool reads:
# the PIN tries and the slots with a certificate.
#
# parameters
#   serial    - the yubikey serial of the key PC/SC picked
#   status    - the output of 'yubico-piv-tool -a status'
#   reader... - the --reader option for yubico-piv-tool
security_key_info_piv() {
  local serial="$1" status="$2"
  shift 2
  local piv_info='' read_failed=''
  if ! command -v ykman &> /dev/null; then
    :
  elif ! [[ "$serial" =~ ^[0-9]+$ ]]; then
    read_failed="the key's serial could not be read with ykman (got '${serial}')"
  elif ! piv_info=$(security_key_info_ykman "$serial" piv info && \
      printf '%s' "$security_key_info_output"); then
    read_failed=${piv_info#could not read: }
    piv_info=''
  fi

  # keys: ykman lists the slots with a key, and piv keys info tells its
  # policies (firmware 5.3 and later); old: ykman reads the key, but the
  # firmware doesn't report keys; none: ykman didn't read it
  local mode=none firmware=''
  if [ -n "$piv_info" ]; then
    mode=keys
    firmware=$(security_key_info_value "$piv_info" "PIV version")
    if [ -n "$firmware" ] && \
        [ "$(printf '%s\n' 5.3.0 "$firmware" | sort -V | head -n 1)" != 5.3.0 ]; then
      mode=old
    fi
  fi
  local cert_slots slots
  cert_slots=$(security_key_info_piv_slot_list "$status" '')
  slots=$(security_key_info_piv_slot_list "$status" "$piv_info")
  log_detailed "security_key_info_piv: mode=$mode firmware='$firmware' slots='$(printf '%s' "$slots" | tr '\n' ' ')'"

  # the entities configured for each slot shown; the hints name the entity
  # when there is only one
  local slot labels=() entity='<entity>' named
  for slot in $slots; do
    labels+=("$(security_key_info_piv_entities "$serial" "$slot")")
  done
  named=$(printf '%s\n' "${labels[@]}" | sed 's/, /\n/g' | awk 'NF' | sort -u)
  [ -n "$named" ] && [ "$(printf '%s\n' "$named" | wc -l)" -eq 1 ] && entity=$named

  echo ""
  [ -n "$read_failed" ] && echo "PIV details: could not read: $read_failed"
  security_key_info_piv_summary "$serial" "$piv_info" "$status" "$entity"
  if [ $mode = none ] && [ -z "$read_failed" ]; then
    echo "PUK tries, default warnings, key-only slots and policies need ykman: "\
"install it with sca install --yubikey-support"
  fi

  if [ -z "$slots" ]; then
    echo ""
    echo "No keys or certificates in the PIV slots."
    return 0
  fi
  local i=0 label
  for slot in $slots; do
    label=${labels[i]}
    i=$((i + 1))
    echo ""
    echo "Slot $slot ($(security_key_info_piv_slot_name "$slot"))${label:+ - $label}:"
    if printf '%s\n' "$cert_slots" | grep -qxF -- "$slot"; then
      security_key_info_piv_certificate "$slot" "$@"
    else
      echo "  Certificate: none"
    fi
    case $mode in
      keys )
        security_key_info_piv_slot_policy "$serial" "$slot" ;;
      old )
        echo "  Key:       (not reported by this firmware)"
        echo "  Policies:  (not reported by this firmware)" ;;
    esac
  done
}
################################################################################
# the PIN and PUK tries left, the values still at their factory defaults, and
# what to run when the PIN or the PUK is blocked
#
# parameters
#   serial   - the yubikey serial
#   piv_info - the output of 'ykman piv info', or empty when ykman didn't
#              read it: then the PIN tries come from yubico-piv-tool
#   status   - the output of 'yubico-piv-tool -a status'
#   entity   - the entity the suggested commands name, or '<entity>'
security_key_info_piv_summary() {
  local serial="$1" piv_info="$2" status="$3" entity="$4"
  local device
  device=$(security_key_info_device_arg "$serial")
  local pin puk='' puk_left=''
  if [ -n "$piv_info" ]; then
    # "3/3" from firmware 5.3 on, a bare number before, with no PUK line:
    # then ykman says only whether the PUK is blocked
    pin=$(security_key_info_value "$piv_info" "PIN tries remaining")
    puk=$(security_key_info_value "$piv_info" "PUK tries remaining")
  else
    pin=$(security_key_info_value "$status" "PIN tries left")
  fi
  local pin_left=${pin%%[!0-9]*}
  echo "PIN tries left: $(security_key_info_piv_tries "$pin")"
  if [ -n "$puk" ]; then
    puk_left=${puk%%[!0-9]*}
    echo "PUK tries left: $(security_key_info_piv_tries "$puk")"
  elif [ -n "$piv_info" ]; then
    if printf '%s\n' "$piv_info" | grep -qixF 'PUK is blocked'; then
      puk_left=0
      echo "PUK tries left: blocked"
    else
      echo "PUK tries left: (not reported by this firmware)"
    fi
  fi
  log_detailed "security_key_info_piv_summary: pin='$pin' puk='$puk' puk_left='$puk_left'"

  local defaults
  defaults=$(security_key_piv_defaults "$piv_info")
  if [ -n "$defaults" ]; then
    local names=() name list
    while IFS= read -r name; do
      case "$name" in
        pin|puk ) names+=("${name^^}") ;;
        * ) names+=("$name") ;;
      esac
    done <<< "$defaults"
    case ${#names[@]} in
      1 ) echo "the ${names[0]} is still the factory default: set it with "\
"sca security_key init$device $entity" ;;
      2 ) echo "the ${names[0]} and ${names[1]} are still the factory defaults: "\
"set them with sca security_key init$device $entity" ;;
      * ) list=$(printf '%s, ' "${names[@]:0:${#names[@]}-1}")
        echo "the ${list%, } and ${names[-1]} are still the factory defaults: "\
"set them with sca security_key init$device $entity" ;;
    esac
  fi

  if [ "$pin_left" = 0 ] && [ "$puk_left" = 0 ]; then
    echo "the PIN and the PUK are blocked: only a PIV reset recovers the key, "\
"and it erases every PIV key and certificate on it: sca security_key reset$device $entity"
  elif [ "$pin_left" = 0 ]; then
    echo "the PIN is blocked: unblock it with the PUK: sca security_key unblock_pin$device $entity"
  elif [ "$puk_left" = 0 ]; then
    echo "the PUK is blocked: if the PIN gets blocked too, only a PIV reset "\
"recovers the key, and it erases every PIV key and certificate on it: "\
"sca security_key reset$device $entity"
  fi
}
################################################################################
# prints the tries left as ykman or yubico-piv-tool give them: "3 of 3" for
# "3/3", "blocked" for none left, the value as it is otherwise ("3", or
# ykman's "15 or more")
#
# parameters
#   tries - the value of the tries line
security_key_info_piv_tries() {
  local tries="$1"
  case "$tries" in
    '' ) echo "(could not parse them)" ;;
    0 | 0/* ) echo "blocked" ;;
    */* ) echo "${tries%%/*} of ${tries#*/}" ;;
    * ) echo "$tries" ;;
  esac
}
################################################################################
# prints the PIV slots to show, one per line, lower case, in the order 9a, 9c,
# 9d, 9e, 82 to 95: those yubico-piv-tool -a status lists a certificate in
# ("Slot 9c:"), and those ykman piv info lists ("Slot 9C (SIGNATURE):"), which
# from firmware 5.3 on includes the slots with a key and no certificate. the
# attestation slot f9 is never shown.
#
# parameters
#   status   - the output of 'yubico-piv-tool -a status'
#   piv_info - the output of 'ykman piv info', or empty
security_key_info_piv_slot_list() {
  local found
  found=$({
    printf '%s\n' "$1" | sed -n 's/^Slot \([0-9A-Fa-f][0-9A-Fa-f]\):.*/\1/p'
    printf '%s\n' "$2" | sed -n 's/^Slot \([0-9A-Fa-f][0-9A-Fa-f]\) .*/\1/p'
  } | tr '[:upper:]' '[:lower:]')
  local slot i
  for slot in 9a 9c 9d 9e $(for ((i = 0x82; i <= 0x95; i++)); do printf '%x ' "$i"; done); do
    printf '%s\n' "$found" | grep -qxF -- "$slot" && echo "$slot"
  done
  return 0
}
################################################################################
# prints the name of a PIV slot: "Digital Signature" for 9c, "Retired Key N"
# for the retired slots 82 (1) to 95 (20)
#
# parameters
#   slot - the slot, lower case
security_key_info_piv_slot_name() {
  case "$1" in
    9a ) echo "PIV Authentication" ;;
    9c ) echo "Digital Signature" ;;
    9d ) echo "Key Management" ;;
    9e ) echo "Card Authentication" ;;
    * ) echo "Retired Key $((0x$1 - 0x81))" ;;
  esac
}
################################################################################
# prints the sca entities whose key is configured for this slot of this key,
# joined with ", " ("ca, user"), or nothing: those that use a yubikey, with
# no security_key_id or this serial, and a pkcs11_id that maps to the slot
#
# parameters
#   serial - the yubikey serial
#   slot   - the slot, lower case
security_key_info_piv_entities() {
  local serial="$1" slot="$2"
  local entity use type id pkcs11_id entity_slot found=''
  for entity in ca subca user host service; do
    use="${entity}_use_security_key"
    type="${entity}_security_key_type"
    id="${entity}_security_key_id"
    pkcs11_id="${entity}_pkcs11_id"
    [ "${!use:-}" = true ] || continue
    [ "${!type:-yubikey}" = yubikey ] || continue
    [ -z "${!id:-}" ] || [ "${!id}" = "$serial" ] || continue
    entity_slot=$(map_pkcs11_id_to_yubikey_slot_id "${!pkcs11_id:-}" 2>/dev/null) || continue
    [ "$entity_slot" = "$slot" ] || continue
    found+="${found:+, }$entity"
  done
  printf '%s' "$found"
}
################################################################################
# prints the subject, expiry and algorithm of the certificate in a slot, read
# with yubico-piv-tool -a read-certificate, or why it could not be read
#
# parameters
#   slot      - the slot, lower case
#   reader... - the --reader option for yubico-piv-tool
security_key_info_piv_certificate() {
  local slot="$1"
  shift
  local cert_output
  if ! cert_output=$(yubico-piv-tool "$@" -a read-certificate -s "$slot" 2>&1) || \
      echo "$cert_output" | grep -q "Failed\|error"; then
    echo "  Certificate: (could not read: $(security_key_info_last_line "$cert_output"))"
    return 0
  fi
  local subject not_after key_algo
  subject=$(echo "$cert_output" | openssl x509 -noout -subject -nameopt multiline 2>/dev/null | grep "commonName" | sed 's/.*= //')
  [ -z "$subject" ] && subject=$(echo "$cert_output" | openssl x509 -noout -subject 2>/dev/null | sed 's/subject=//' | cut -c1-50)
  not_after=$(echo "$cert_output" | openssl x509 -noout -enddate 2>/dev/null | sed 's/notAfter=//')
  key_algo=$(echo "$cert_output" | openssl x509 -noout -text 2>/dev/null | grep "Public Key Algorithm" | head -1 | sed 's/.*: //')
  echo "  Subject:   $subject"
  echo "  Expires:   $not_after"
  echo "  Algorithm: $key_algo"
}
################################################################################
# prints whether a slot holds a key, with its algorithm, and its PIN and
# touch policies, from ykman piv keys info (firmware 5.3 and later). "No key
# stored" is a slot without a key; any other failure is shown and skipped.
#
# parameters
#   serial - the yubikey serial
#   slot   - the slot, lower case
security_key_info_piv_slot_policy() {
  local serial="$1" slot="$2"
  local out
  if ! out=$(security_key_info_ykman "$serial" piv keys info "$slot" && \
      printf '%s' "$security_key_info_output"); then
    case "$out" in
      *"No key stored"* ) echo "  Key:       none" ;;
      * ) echo "  Key:       ($out)" ;;
    esac
    return 0
  fi
  local algorithm pin touch
  algorithm=$(security_key_info_value "$out" "Algorithm")
  pin=$(security_key_info_value "$out" "PIN required for use" | tr '[:upper:]' '[:lower:]')
  touch=$(security_key_info_value "$out" "Touch required for use" | tr '[:upper:]' '[:lower:]')
  echo "  Key:       present${algorithm:+, $algorithm}"
  echo "  Policies:  PIN ${pin:-(not reported)}, touch ${touch:-(not reported)}"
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
  security_key_fido2_login_summary "$serial"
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
