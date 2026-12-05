################################################################################
# set the FIDO2 PIN of a yubikey, or change it with --change
#
# no PIN ever goes on a command line or into the log: they are read with read
# -s or from files, and reach ykman fido access change-pin on its stdin, one
# per line, written by the printf builtin. with no terminal on stdin, ykman
# reads a line for each of its prompts and doesn't ask for a confirmation, so
# sca asks for a new PIN twice itself. sca does not store the FIDO2 PIN.
#
# a wrong current PIN costs one of 8 tries, and a blocked FIDO2 PIN only comes
# back with sca security_key fido2_reset, which deletes every passkey: every
# PIN is checked, and the retry counter read, before ykman is given one.
security_key_fido2_init() {
  local command=security_key_fido2_init
  local device=''
  local change=false
  local new_pin_file=''
  local current_pin_file=''
  local OPTS
  OPTS=`getopt -o h --long help,device:,change,new-pin-file:,current-pin-file: -n "sca security_key fido2_init" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key fido2_init -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_fido2_init_help
        return
      ;;
      --device )
        device=$2
        shift;shift
      ;;
      --change )
        change=true
        shift
      ;;
      --new-pin-file )
        new_pin_file=$2
        shift;shift
      ;;
      --current-pin-file )
        current_pin_file=$2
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
  [ $# -gt 0 ] && error "$command: unexpected argument '$1'. use sca security_key "\
"fido2_init -h for help." 1
  if [ $change = false ] && [ -n "$current_pin_file" ]; then
    error "$command: --current-pin-file is only used with --change. without "\
"--change, a FIDO2 PIN is only set where none is set yet." 1
  fi
  command -v ykman >/dev/null 2>&1 || \
    error "$command: ykman not found. on Ubuntu/Debian sca install --fido2 "\
"installs it." 1
  log_detailed "$command: started (device='$device', change=$change, "\
"new_pin_file='$new_pin_file', current_pin_file='$current_pin_file')"
  local serial
  serial=$(security_key_ykman_select_device $command "$device") || exit $?
  # a Security Key series key often has no serial: then it is the only key,
  # and ykman finds it without --device
  local ykman_device=() key_name='the YubiKey'
  if [ -n "$serial" ]; then
    ykman_device=(--device "$serial")
    key_name="the YubiKey $serial"
  fi
  log_detailed "$command: acting on the yubikey with serial '$serial'"

  security_key_fido2_init_read_info $command "${ykman_device[@]}"
  local state=$security_key_fido2_pin_state
  local retries=$security_key_fido2_pin_retries
  local min_length=$security_key_fido2_min_pin_length
  log_detailed "$command: pin state '$state', retries '$retries', minimum length '$min_length'"

  if [ $change = false ]; then
    if [ "$state" != not_set ]; then
      echo "a FIDO2 PIN is already set on $key_name${retries:+ ($retries tries left)}."
      echo "nothing was changed. to change it, run sca security_key fido2_init --change."
      log_detailed "$command: finished, a PIN was already set (serial=$serial)"
      return 0
    fi
  else
    [ "$state" = not_set ] && \
      error "$command: no FIDO2 PIN is set on $key_name; run without --change "\
"to set one. nothing was changed." 1
    security_key_fido2_init_check_tries $command "$state" "$retries" "$key_name"
  fi

  # every PIN is collected and checked before ykman is given one
  local current_pin='' new_pin=''
  if [ $change = true ]; then
    security_key_openpgp_get_pin $command current_pin "current FIDO2 PIN" \
      --current-pin-file "$current_pin_file" false
    # an impossible one would cost a try
    security_key_fido2_init_check_pin $command "current FIDO2 PIN" "$current_pin" 4
  fi
  security_key_openpgp_get_pin $command new_pin "new FIDO2 PIN" --new-pin-file "$new_pin_file" true
  security_key_fido2_init_check_pin $command "new FIDO2 PIN" "$new_pin" "$min_length"
  [ $change = true ] && [ "$new_pin" = "$current_pin" ] && \
    error "$command: the new FIDO2 PIN is the same as the current one. choose "\
"another one. nothing was changed." 1

  # ykman asks for the current PIN first, when one is set, then the new one
  log_detailed "$command: ykman ${ykman_device[*]} fido access change-pin, "\
"PINs on stdin (change=$change)"
  local ykman_output rc
  if [ $change = true ]; then
    ykman_output=$(printf '%s\n' "$current_pin" "$new_pin" | \
      ykman "${ykman_device[@]}" fido access change-pin 2>&1)
  else
    ykman_output=$(printf '%s\n' "$new_pin" | \
      ykman "${ykman_device[@]}" fido access change-pin 2>&1)
  fi
  rc=$?
  if [ $rc != 0 ]; then
    security_key_fido2_init_fail $command "$ykman_output" "$key_name" "${ykman_device[@]}"
  fi
  log_detailed "$command: change-pin succeeded"

  echo
  if [ $change = true ]; then
    echo "the FIDO2 PIN of $key_name is changed."
  else
    echo "the FIDO2 PIN of $key_name is set."
  fi
  echo "sca does not store the FIDO2 PIN: remember it. 8 wrong tries in a row block"
  echo "FIDO2, and only 'sca security_key fido2_reset' unblocks it, which deletes"
  echo "every passkey and resident SSH key on the key."
  log_detailed "$command: finished (serial=$serial)"
}
################################################################################
# runs 'ykman fido info' and parses it into
#   security_key_fido2_pin_state       - not_set, set, blocked (no tries left),
#                                        power_cycle (3 wrong in a row: the key
#                                        must be unplugged) or unknown
#   security_key_fido2_pin_retries     - the tries left, or empty
#   security_key_fido2_min_pin_length  - the minimum PIN length, 4 if not printed
#   security_key_fido2_info            - the output of 'ykman fido info'
# or exits when ykman fails.
#
# parameters
#   command         - the command name the messages start with
#   ykman option... - --device SERIAL, or nothing
security_key_fido2_init_read_info() {
  local command="$1"
  shift
  local info
  info=$(ykman "$@" fido info 2>&1) || \
    error "$command: 'ykman fido info' failed: "\
"$(printf '%s\n' "$info" | awk 'NF' | tail -n 1). sca needs access to the "\
"YubiKey's FIDO (USB HID) interface: check its udev rules and libfido2; on "\
"Ubuntu/Debian sca install --fido2 installs them. nothing was changed." 1
  # shellcheck disable=SC2034 # read by security_key fido2_credentials
  security_key_fido2_info=$info
  security_key_fido2_init_parse_info "$info"
}
################################################################################
# parses the output of 'ykman fido info' into the variables
# security_key_fido2_init_read_info names. ykman 4 prints "PIN is not set.",
# "PIN is set, with 8 attempt(s) remaining.", "PIN is set, but has been
# blocked." and "PIN is temporarily blocked. Remove and re-insert the YubiKey
# to unblock."; ykman 5 prints "PIN: Not set", "PIN: 8 attempt(s) remaining",
# "PIN: Blocked" and "Minimum PIN length: 4".
#
# parameters
#   info - the output of 'ykman fido info'
security_key_fido2_init_parse_info() {
  local info="$1"
  local pin_lines
  pin_lines=$(printf '%s\n' "$info" | grep -E '^[[:space:]]*PIN(:| is )')
  security_key_fido2_pin_retries=$(printf '%s\n' "$pin_lines" | \
    sed -n 's/.*[^0-9]\([0-9][0-9]*\) attempt.*/\1/p' | head -n 1)
  if printf '%s\n' "$pin_lines" | grep -qi 'not set'; then
    security_key_fido2_pin_state=not_set
  elif printf '%s\n' "$pin_lines" | grep -qiE 'temporarily|re-insert|power cycle'; then
    security_key_fido2_pin_state=power_cycle
  elif [ "$security_key_fido2_pin_retries" = 0 ] || \
      { [ -z "$security_key_fido2_pin_retries" ] && \
        printf '%s\n' "$pin_lines" | grep -qi 'blocked'; }; then
    security_key_fido2_pin_state=blocked
    security_key_fido2_pin_retries=0
  elif [ -n "$security_key_fido2_pin_retries" ]; then
    security_key_fido2_pin_state=set
  else
    security_key_fido2_pin_state=unknown
  fi
  security_key_fido2_min_pin_length=$(printf '%s\n' "$info" | \
    sed -n 's/^[[:space:]]*Minimum PIN length:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n 1)
  if [ -z "$security_key_fido2_min_pin_length" ] || \
      [ "$security_key_fido2_min_pin_length" -lt 4 ]; then
    security_key_fido2_min_pin_length=4
  fi
}
################################################################################
# exits, before the current PIN is asked for, unless trying it is safe: the PIN
# must not be blocked, and more than one try must be left
#
# parameters
#   command  - the command name the messages start with
#   state    - security_key_fido2_pin_state
#   retries  - security_key_fido2_pin_retries
#   key_name - "the YubiKey SERIAL", for the messages
security_key_fido2_init_check_tries() {
  local command="$1" state="$2" retries="$3" key_name="$4"
  case "$state" in
    blocked )
      security_key_fido2_init_blocked "$command" "$key_name" ;;
    power_cycle )
      security_key_fido2_init_power_cycle "$command" "$key_name" ;;
    set ) ;;
    * )
      error "$command: could not read the FIDO2 PIN retry counter "\
"of $key_name from 'ykman fido info', so no PIN was tried. nothing was "\
"changed." 1 ;;
  esac
  if [ "$retries" -le 1 ]; then
    error "$command: the FIDO2 PIN of $key_name has 1 try left: "\
"one more wrong try would block FIDO2, so no PIN was tried. nothing was "\
"changed. if you know the PIN, change it with 'ykman fido access change-pin', "\
"which resets the counter; otherwise only 'sca security_key fido2_reset' "\
"clears it, and that deletes every passkey and resident SSH key on the key." 1
  fi
}
################################################################################
# exits: the FIDO2 PIN is blocked
#
# parameters
#   command  - the command name the message starts with
#   key_name - "the YubiKey SERIAL", for the message
security_key_fido2_init_blocked() {
  error "$1: the FIDO2 PIN of $2 is blocked (no tries "\
"left). only 'sca security_key fido2_reset' clears it, which deletes every "\
"passkey and resident SSH key on the key, and must be confirmed with a touch "\
"within seconds of plugging the key in. nothing was changed." 1
}
################################################################################
# exits: the FIDO2 PIN is blocked until the key is unplugged
#
# parameters
#   command  - the command name the message starts with
#   key_name - "the YubiKey SERIAL", for the message
security_key_fido2_init_power_cycle() {
  error "$1: the FIDO2 PIN of $2 is blocked "\
"until the key is unplugged, after 3 wrong tries in a row. unplug it, plug it "\
"back in and retry. nothing was changed." 1
}
################################################################################
# exits unless a FIDO2 PIN is one line of at least min characters, counted in
# the user's locale, and at most 63 bytes, which is what the key takes
#
# parameters
#   command - the command name the messages start with
#   label   - what the PIN is, for the message
#   value   - the PIN
#   min     - its minimum length, in characters
security_key_fido2_init_check_pin() {
  local command="$1" label="$2" value="$3" min="$4"
  [[ "$value" == *$'\n'* ]] && \
    error "$command: the $label must be a single line. nothing "\
"was changed." 1
  [ ${#value} -lt "$min" ] && \
    error "$command: the $label must be at least $min characters "\
"long. nothing was changed." 1
  # the key counts bytes
  local LC_ALL=C
  [ ${#value} -gt 63 ] && \
    error "$command: the $label must be at most 63 bytes long "\
"(63 ASCII characters, fewer with other ones). nothing was changed." 1
  return 0
}
################################################################################
# exits with a clear message for a failed 'ykman fido access change-pin'
#
# parameters
#   command         - the command name the messages start with
#   output          - ykman's stdout and stderr: its prompts and messages, which
#                     never hold the PINs
#   key_name        - "the YubiKey SERIAL", for the messages
#   ykman option... - --device SERIAL, or nothing
security_key_fido2_init_fail() {
  local command="$1" output="$2" key_name="$3"
  shift 3
  # the prompts have no newline: drop them, keep ykman's message
  local message
  message=$(printf '%s\n' "$output" | sed -e 's/^\(Enter [^:]*: \)*//' -e 's/^Error: //' | \
    awk 'NF' | tail -n 1)
  log_detailed "$command: change-pin failed: '$message'"
  if printf '%s\n' "$output" | grep -qiE 'wrong pin|PIN_INVALID'; then
    security_key_fido2_init_read_info "$command" "$@"
    error "$command: the YubiKey rejected the current FIDO2 PIN "\
"(${security_key_fido2_pin_retries:-unknown} tries left). nothing was changed." 1
  fi
  if printf '%s\n' "$output" | grep -qiE 'currently blocked|re-insert|PIN_AUTH_BLOCKED'; then
    security_key_fido2_init_power_cycle "$command" "$key_name"
  fi
  if printf '%s\n' "$output" | grep -qiE 'PIN is blocked|PIN_BLOCKED'; then
    security_key_fido2_init_blocked "$command" "$key_name"
  fi
  if printf '%s\n' "$output" | grep -qiE 'policy|complexity'; then
    error "$command: the YubiKey refused the new PIN: choose a "\
"longer or less simple one. nothing was changed." 1
  fi
  error "$command: ykman could not set the FIDO2 PIN: "\
"${message:-no output}. nothing was changed." 1
}
security_key_fido2_init_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
