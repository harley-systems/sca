################################################################################
# change the user PIN of the OpenPGP applet of a yubikey with the current user
# PIN (gpg --change-pin, passwd menu 1), or, with --admin, the admin PIN with
# the current admin PIN (menu 3), or, with --reset-code, set or change the
# reset code with the admin PIN (menu 4). the retry counters are not touched.
#
# no PIN ever goes on a command line or into the log: they are read with read
# -s or from files, and reach gpg on its stdin, written by the printf builtin.
# every check comes before a PIN is sent to the card.
security_key_openpgp_change_pin() {
  local command=security_key_openpgp_change_pin
  local device=''
  local mode=user
  local current_pin_file=''
  local new_pin_file=''
  local OPTS
  OPTS=`getopt -o h --long help,device:,admin,reset-code,current-pin-file:,new-pin-file: -n "sca security_key openpgp_change_pin" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key openpgp_change_pin -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_openpgp_change_pin_help
        return
      ;;
      --device )
        device=$2
        shift;shift
      ;;
      --admin )
        [ $mode = reset_code ] && error "$command: --admin and --reset-code "\
"can't be used together: one run changes one PIN. nothing was changed." 1
        mode=admin
        shift
      ;;
      --reset-code )
        [ $mode = admin ] && error "$command: --admin and --reset-code "\
"can't be used together: one run changes one PIN. nothing was changed." 1
        mode=reset_code
        shift
      ;;
      --current-pin-file )
        current_pin_file=$2
        shift;shift
      ;;
      --new-pin-file )
        new_pin_file=$2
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
"openpgp_change_pin -h for help." 1

  # what each mode changes: the gpg passwd menu, the PIN it is changed with,
  # and the new value, with their minimum lengths
  local menu current_label new_label current_min new_min what
  case $mode in
    user )
      menu=1; what="user PIN"
      current_label="current user PIN"; current_min=6
      new_label="new user PIN"; new_min=6
      ;;
    admin )
      menu=3; what="admin PIN"
      current_label="current admin PIN"; current_min=8
      new_label="new admin PIN"; new_min=8
      ;;
    reset_code )
      menu=4; what="reset code"
      current_label="admin PIN"; current_min=8
      new_label="new reset code"; new_min=8
      ;;
  esac
  security_key_openpgp_need_tools $command gpg gpgconf ykman
  log_detailed "$command: started (device='$device', mode=$mode, "\
"current_pin_file='$current_pin_file', new_pin_file='$new_pin_file')"
  local serial
  serial=$(security_key_openpgp_select_device $command "$device") || exit $?
  log_detailed "$command: acting on the yubikey with serial '$serial'"

  # every PIN is collected and checked before the card is touched. a shorter
  # current PIN can't be right, and would cost a try
  local current_pin='' new_pin=''
  security_key_openpgp_get_pin $command current_pin "$current_label" --current-pin-file "$current_pin_file" false
  security_key_openpgp_check_pin $command "$current_label" "$current_pin" $current_min
  security_key_openpgp_get_pin $command new_pin "$new_label" --new-pin-file "$new_pin_file" true
  security_key_openpgp_check_pin $command "$new_label" "$new_pin" $new_min
  if { [ $mode = user ] && [ "$new_pin" = 123456 ]; } || \
      { [ $mode = admin ] && [ "$new_pin" = 12345678 ]; }; then
    error "$command: the $new_label is the factory default. choose another one. "\
"nothing was changed." 1
  fi
  if [ "$new_pin" = "$current_pin" ]; then
    if [ $mode = reset_code ]; then
      error "$command: the new reset code is the admin PIN. choose another one. "\
"nothing was changed." 1
    fi
    error "$command: the $new_label is the $current_label. choose another one. "\
"nothing was changed." 1
  fi

  # the retry counters, from a fresh scdaemon on the selected card
  security_key_openpgp_change_pin_card "$serial"
  local counters user_tries reset_tries admin_tries
  counters=$(security_key_openpgp_counters)
  log_detailed "$command: PIN retry counters before (user, reset code, admin): '$counters'"
  read -r user_tries reset_tries admin_tries <<< "$counters"
  [[ "$user_tries $reset_tries $admin_tries" =~ ^[0-9]+\ [0-9]+\ [0-9]+$ ]] || \
    error "$command: could not read the PIN retry counters of the card "\
"('gpg --card-status'). nothing was changed." 1

  # the refusals, before any PIN is sent: no try is spent that could block
  # the PIN
  local unblock_command="sca security_key openpgp_unblock_pin --device $serial"
  local reset_command="sca security_key openpgp_reset --device $serial"
  if [ $mode = user ]; then
    if [ "$user_tries" -eq 0 ]; then
      error "$command: the user PIN is blocked (0 tries left). unblock it, and "\
"set a new one, with '$unblock_command', which asks for the admin PIN. nothing "\
"was changed." 1
    fi
    if [ "$user_tries" -eq 1 ]; then
      error "$command: the user PIN has 1 try left: a wrong PIN blocks it, so no "\
"PIN was tried. set a new user PIN with '$unblock_command', which asks for the "\
"admin PIN. nothing was changed." 1
    fi
  else
    if [ "$admin_tries" -eq 0 ]; then
      error "$command: the admin PIN is blocked (0 tries left). only a reset of "\
"the OpenPGP applet recovers from that: '$reset_command', which deletes the "\
"keys on it. nothing was changed." 1
    fi
    if [ "$admin_tries" -eq 1 ]; then
      error "$command: the admin PIN has 1 try left: a wrong admin PIN blocks "\
"the OpenPGP applet for good, so no admin PIN was tried. nothing was changed. "\
"if you know the admin PIN, change it by hand ('gpg --card-edit', then 'admin' "\
"and 'passwd'), which resets the counter; otherwise reset the applet with "\
"'$reset_command', which deletes the keys on it." 1
    fi
  fi

  # the change: under --pinentry-mode loopback every PIN prompt reads a line
  # from --command-fd, the current PIN first, then the new value and its
  # repetition. should a gpg version ask for the new value only once, the
  # repetition is read at the menu, which ignores it, and q still ends it.
  # scdaemon was restarted just before: one that remembers a verified PIN
  # would not ask for it, which would shift the PINs. the outcome is judged
  # from the status lines
  security_key_openpgp_change_pin_card "$serial"
  log_detailed "$command: gpg --change-pin, menu $menu"
  local output rc
  output=$(printf '%s\n' "$menu" "$current_pin" "$new_pin" "$new_pin" q | \
    gpg --no-tty --pinentry-mode loopback --command-fd 0 --status-fd 1 --change-pin 2>&1)
  rc=$?
  security_key_openpgp_gpg_pin_result $command $rc "$output"
  case $? in
    0 ) ;;
    2 )
      gpgconf --kill scdaemon >/dev/null 2>&1
      counters=$(security_key_openpgp_select_card $command "$serial" 2>/dev/null && \
        security_key_openpgp_counters)
      read -r user_tries reset_tries admin_tries <<< "$counters"
      local tries=$admin_tries tries_label="admin PIN"
      if [ $mode = user ]; then
        tries=$user_tries
        tries_label="user PIN"
      fi
      error "$command: the card rejected the $current_label. nothing was "\
"changed (${tries:-unknown} $tries_label tries left)." 1
      ;;
    * )
      error "$command: gpg could not change the $what"\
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
  if [ $mode = reset_code ]; then
    echo "the reset code of the YubiKey $serial is set."
  else
    echo "the $what of the YubiKey $serial is changed."
  fi
  if [ -n "$counters" ]; then
    echo "PIN retry counters (user PIN, reset code, admin PIN): $counters"
  else
    echo "check the PIN retry counters with 'gpg --card-status'."
  fi
  if [ $mode != user ]; then
    echo "write the $what down and keep it with your offline backup: sca does"\
" not store it."
  fi
  log_detailed "$command: finished (serial=$serial)"
}
################################################################################
# makes gpg's current OpenPGP card the one with the given serial, after a fresh
# start of scdaemon, and reads it into security_key_openpgp_card_status. exits
# if that can't be done: gpg acts on its current card, and with two keys
# attached it could otherwise change the PIN of the other one.
#
# parameters
#   serial - the yubikey serial, as ykman lists it
security_key_openpgp_change_pin_card() {
  gpgconf --kill scdaemon >/dev/null 2>&1
  security_key_openpgp_select_card security_key_openpgp_change_pin "$1" || \
    error "security_key_openpgp_change_pin: gpg acts on the OpenPGP card with "\
"serial '$security_key_openpgp_current_serial', not on the YubiKey $1, and "\
"could not be switched to it. unplug the other security keys and retry. "\
"nothing was changed." 1
}
security_key_openpgp_change_pin_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
