################################################################################
# unblock the user PIN of the OpenPGP applet of a yubikey, and set a new one:
# with the admin PIN (gpg --change-pin, passwd menu 2) or, with --reset-code,
# with the reset code (gpg --card-edit, unblock)
#
# no PIN ever goes on a command line or into the log: they are read with read
# -s or from files, and reach gpg on its stdin, written by the printf builtin.
# every check, and every question, comes before a PIN is sent to the card.
security_key_openpgp_unblock_pin() {
  local command=security_key_openpgp_unblock_pin
  local device=''
  local use_reset_code=false
  local reset_code_file=''
  local admin_pin_file=''
  local user_pin_file=''
  local yes=false
  local OPTS
  OPTS=`getopt -o hy --long help,yes,device:,reset-code,reset-code-file:,admin-pin-file:,user-pin-file: -n "sca security_key openpgp_unblock_pin" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key openpgp_unblock_pin -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_openpgp_unblock_pin_help
        return
      ;;
      -y | --yes )
        yes=true
        shift
      ;;
      --device )
        device=$2
        shift;shift
      ;;
      --reset-code )
        use_reset_code=true
        shift
      ;;
      --reset-code-file )
        reset_code_file=$2
        use_reset_code=true
        shift;shift
      ;;
      --admin-pin-file )
        admin_pin_file=$2
        shift;shift
      ;;
      --user-pin-file )
        user_pin_file=$2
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
"openpgp_unblock_pin -h for help." 1
  if [ $use_reset_code = true ] && [ -n "$admin_pin_file" ]; then
    error "$command: --admin-pin-file can't be used with --reset-code or "\
"--reset-code-file: the user PIN is unblocked with either the admin PIN or the "\
"reset code. nothing was changed." 1
  fi
  security_key_openpgp_need_tools $command gpg gpgconf ykman
  log_detailed "$command: started (device='$device', reset_code=$use_reset_code, "\
"yes=$yes, reset_code_file='$reset_code_file', admin_pin_file='$admin_pin_file', "\
"user_pin_file='$user_pin_file')"
  local serial
  serial=$(security_key_openpgp_select_device $command "$device") || exit $?
  log_detailed "$command: acting on the yubikey with serial '$serial'"

  # every PIN is collected and checked before the card is touched. a shorter
  # admin PIN or reset code can't be right, and would cost a try
  local auth_label auth_pin='' user_pin=''
  if [ $use_reset_code = true ]; then
    auth_label="reset code"
    security_key_openpgp_get_pin $command auth_pin "$auth_label" --reset-code-file "$reset_code_file" false
  else
    auth_label="admin PIN"
    security_key_openpgp_get_pin $command auth_pin "$auth_label" --admin-pin-file "$admin_pin_file" false
  fi
  security_key_openpgp_check_pin $command "$auth_label" "$auth_pin" 8
  security_key_openpgp_get_pin $command user_pin "new user PIN" --user-pin-file "$user_pin_file" true
  security_key_openpgp_check_pin $command "new user PIN" "$user_pin" 6
  [ "$user_pin" = 123456 ] && \
    error "$command: the new user PIN is the factory default. choose another one. "\
"nothing was changed." 1

  # the retry counters, from a fresh scdaemon on the selected card
  security_key_openpgp_unblock_pin_card "$serial"
  local counters user_tries reset_tries admin_tries auth_tries
  counters=$(security_key_openpgp_counters)
  log_detailed "$command: PIN retry counters before (user, reset code, admin): '$counters'"
  read -r user_tries reset_tries admin_tries <<< "$counters"
  [[ "$user_tries $reset_tries $admin_tries" =~ ^[0-9]+\ [0-9]+\ [0-9]+$ ]] || \
    error "$command: could not read the PIN retry counters of the card "\
"('gpg --card-status'). nothing was changed." 1
  auth_tries=$admin_tries
  [ $use_reset_code = true ] && auth_tries=$reset_tries

  # the refusals and questions, before any PIN is sent
  local reset_command="sca security_key openpgp_reset --device $serial"
  if [ "$auth_tries" -eq 0 ]; then
    if [ $use_reset_code = true ]; then
      error "$command: no reset code is set, or it is blocked (0 tries left). "\
"use the admin PIN instead (without --reset-code). if the admin PIN is blocked "\
"too, reset the OpenPGP applet with '$reset_command', which deletes the keys "\
"on it. nothing was changed." 1
    fi
    local hint=''
    [ "$reset_tries" -gt 0 ] && hint="use the reset code instead (--reset-code), or "
    error "$command: the admin PIN is blocked (0 tries left), so it can't "\
"unblock the user PIN. ${hint}reset the OpenPGP applet with '$reset_command', "\
"which deletes the keys on it. nothing was changed." 1
  fi
  if [ $use_reset_code = false ] && [ "$admin_tries" -eq 1 ]; then
    security_key_openpgp_unblock_pin_confirm $yes "the admin PIN has 1 try left: "\
"a wrong admin PIN blocks it, and only a reset of the OpenPGP applet, which "\
"deletes the keys on it, recovers from that."
  fi
  if [ "$user_tries" -gt 0 ]; then
    security_key_openpgp_unblock_pin_confirm $yes "the user PIN is not blocked "\
"($user_tries tries left). unblocking it sets a new user PIN."
  fi

  # the unblock: under --pinentry-mode loopback every PIN prompt reads a line
  # from --command-fd, the admin PIN or reset code first, then the new PIN and
  # its repetition. scdaemon was restarted just before: one that remembers a
  # verified admin PIN would not ask for it, which would shift the PINs.
  # the outcome is judged from the status lines
  security_key_openpgp_unblock_pin_card "$serial"
  local output rc
  if [ $use_reset_code = true ]; then
    log_detailed "$command: gpg --card-edit, unblock"
    output=$(printf '%s\n' unblock "$auth_pin" "$user_pin" "$user_pin" quit | \
      gpg --no-tty --pinentry-mode loopback --command-fd 0 --status-fd 1 --card-edit 2>&1)
  else
    log_detailed "$command: gpg --change-pin, menu 2"
    output=$(printf '%s\n' 2 "$auth_pin" "$user_pin" "$user_pin" q | \
      gpg --no-tty --pinentry-mode loopback --command-fd 0 --status-fd 1 --change-pin 2>&1)
  fi
  rc=$?
  security_key_openpgp_gpg_pin_result $command $rc "$output"
  case $? in
    0 ) ;;
    2 )
      gpgconf --kill scdaemon >/dev/null 2>&1
      counters=$(security_key_openpgp_select_card $command "$serial" 2>/dev/null && \
        security_key_openpgp_counters)
      read -r user_tries reset_tries admin_tries <<< "$counters"
      auth_tries=$admin_tries
      [ $use_reset_code = true ] && auth_tries=$reset_tries
      error "$command: the card rejected the $auth_label. nothing was changed "\
"(${auth_tries:-unknown} $auth_label tries left)." 1
      ;;
    * )
      error "$command: gpg could not unblock the user PIN"\
"${security_key_openpgp_gpg_message:+ (${security_key_openpgp_gpg_message})}. "\
"check the card with 'gpg --card-status'." 1
      ;;
  esac

  # the card is changed: reading the counters back is not worth failing for,
  # so it runs in a subshell, which a failing read can only end
  gpgconf --kill scdaemon >/dev/null 2>&1
  counters=$(security_key_openpgp_select_card $command "$serial" 2>/dev/null && \
    security_key_openpgp_counters)
  log_detailed "$command: PIN retry counters after (user, reset code, admin): '$counters'"
  echo "the user PIN of the YubiKey $serial is unblocked."
  if [ -n "$counters" ]; then
    echo "PIN retry counters (user PIN, reset code, admin PIN): $counters"
    # the YubiKey puts the user PIN counter back to 3 on an unblock, whatever
    # set-retries set. the counters are usually set alike, and the one of the
    # PIN just verified is back at its maximum: say so when the user PIN's is
    # lower
    local user_after reset_after admin_after wanted
    read -r user_after reset_after admin_after <<< "$counters"
    wanted=$admin_after
    [ $use_reset_code = true ] && wanted=$reset_after
    if [[ "$user_after" =~ ^[0-9]+$ ]] && [[ "$wanted" =~ ^[0-9]+$ ]] && \
        [ "$user_after" -lt "$wanted" ]; then
      echo "note: the user PIN retry counter is $user_after, not $wanted: the"\
" YubiKey lowered it when the user PIN was unblocked. set the counters again"\
" with 'ykman openpgp access set-retries', which asks for the admin PIN"\
" (docs/gpg-yubikey.md, Retries)." >&2
    fi
  else
    echo "check the PIN retry counters with 'gpg --card-status'."
  fi
  log_detailed "$command: finished (serial=$serial)"
}
################################################################################
# makes gpg's current OpenPGP card the one with the given serial, after a fresh
# start of scdaemon, and reads it into security_key_openpgp_card_status. exits
# if that can't be done: gpg acts on its current card, and with two keys
# attached it could otherwise unblock the other one.
#
# parameters
#   serial - the yubikey serial, as ykman lists it
security_key_openpgp_unblock_pin_card() {
  gpgconf --kill scdaemon >/dev/null 2>&1
  security_key_openpgp_select_card security_key_openpgp_unblock_pin "$1" || \
    error "security_key_openpgp_unblock_pin: gpg acts on the OpenPGP card with "\
"serial '$security_key_openpgp_current_serial', not on the YubiKey $1, and "\
"could not be switched to it. unplug the other security keys and retry. "\
"nothing was changed." 1
}
################################################################################
# returns if the user goes on: with --yes, or a y at the terminal. exits 0 on
# any other answer, and 1 when there is no terminal to ask. nothing is changed
# on the card before this.
#
# parameters
#   yes     - true if --yes was given
#   message - why it asks
security_key_openpgp_unblock_pin_confirm() {
  local yes="$1" message="$2"
  local command=security_key_openpgp_unblock_pin
  if [ "$yes" = true ]; then
    log_detailed "$command: $message going on (--yes)"
    return 0
  fi
  [ -t 0 ] || \
    error "$command: $message nothing was changed; rerun with --yes to go on." 1
  local answer=''
  echo "$message" >&2
  read -r -p "unblock it anyway? [y/N] " answer
  case "$answer" in
    y | Y | yes | YES | Yes ) return 0 ;;
  esac
  echo "nothing was changed."
  exit 0
}
security_key_openpgp_unblock_pin_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
