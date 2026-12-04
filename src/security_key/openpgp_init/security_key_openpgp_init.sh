################################################################################
# move the OpenPGP applet of a yubikey off its factory default PINs: set the
# retry counters, then the user PIN, the reset code (if asked for) and, last,
# the admin PIN
#
# no PIN ever goes on a command line or into the log: they are read with read
# -s or from files, and reach gpg on its stdin, written by the printf builtin.
# the one exception is the factory default admin PIN 12345678, which ykman
# set-retries only takes as an argument. the PINs are not stored anywhere.
#
# the admin PIN is changed last, so a run cut short leaves the old admin PIN in
# place, and rerunning the same command finishes the job.
security_key_openpgp_init() {
  local command=security_key_openpgp_init
  local device=''
  local retries=''
  local retries_given=false
  local roll=false
  local want_reset_code=false
  local user_pin_file=''
  local admin_pin_file=''
  local reset_code_file=''
  local current_admin_pin_file=''
  local OPTS
  OPTS=`getopt -o h --long help,device:,retries:,roll,reset-code,user-pin-file:,admin-pin-file:,reset-code-file:,current-admin-pin-file: -n "sca security_key openpgp_init" -- "$@"`
  if [ $? != 0 ] ; then error "failed parsing options. use sca security_key openpgp_init -h for help." 1; fi
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_openpgp_init_help
        return
      ;;
      --device )
        device=$2
        shift;shift
      ;;
      --retries )
        retries=$2
        retries_given=true
        shift;shift
      ;;
      --roll )
        roll=true
        shift
      ;;
      --reset-code )
        want_reset_code=true
        shift
      ;;
      --user-pin-file )
        user_pin_file=$2
        shift;shift
      ;;
      --admin-pin-file )
        admin_pin_file=$2
        shift;shift
      ;;
      --reset-code-file )
        reset_code_file=$2
        want_reset_code=true
        shift;shift
      ;;
      --current-admin-pin-file )
        current_admin_pin_file=$2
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
"openpgp_init -h for help." 1
  if [ $retries_given = true ]; then
    { [[ "$retries" =~ ^[0-9]{1,2}$ ]] && [ "$((10#$retries))" -ge 1 ]; } || \
      error "$command: invalid value '$retries' for --retries. use a number "\
"from 1 to 99." 1
    retries=$((10#$retries))
  fi
  if [ $roll = true ] && [ $retries_given = true ]; then
    error "$command: --retries can't be used with --roll: ykman takes the admin "\
"PIN only on its command line, where other users could read it. set the "\
"counters by hand with 'ykman openpgp access set-retries N N N', which asks "\
"for the admin PIN, then change the PINs with --roll." 1
  fi
  if [ $roll = false ] && [ -n "$current_admin_pin_file" ]; then
    error "$command: --current-admin-pin-file is only used with --roll. without "\
"--roll, the card must still have the factory default admin PIN." 1
  fi
  security_key_openpgp_need_tools $command gpg gpgconf ykman
  log_detailed "$command: started (device='$device', retries='$retries', roll=$roll, "\
"reset_code=$want_reset_code, user_pin_file='$user_pin_file', "\
"admin_pin_file='$admin_pin_file', reset_code_file='$reset_code_file', "\
"current_admin_pin_file='$current_admin_pin_file')"
  local serial
  serial=$(security_key_openpgp_select_device $command "$device") || exit $?
  log_detailed "$command: acting on the yubikey with serial '$serial'"

  # every PIN is collected and checked before the card is touched
  local default_user_pin=123456
  local default_admin_pin=12345678
  local current_admin_pin=$default_admin_pin
  local user_pin='' admin_pin='' reset_code=''
  if [ $roll = true ]; then
    security_key_openpgp_get_pin $command current_admin_pin "current admin PIN" \
      --current-admin-pin-file "$current_admin_pin_file" false
    # a shorter one can't be right, and would cost an admin PIN try
    security_key_openpgp_check_pin $command "current admin PIN" "$current_admin_pin" 8
  fi
  security_key_openpgp_get_pin $command user_pin "new user PIN" --user-pin-file "$user_pin_file" true
  security_key_openpgp_check_pin $command "new user PIN" "$user_pin" 6
  if [ $want_reset_code = true ]; then
    security_key_openpgp_get_pin $command reset_code "new reset code" --reset-code-file "$reset_code_file" true
    security_key_openpgp_check_pin $command "new reset code" "$reset_code" 8
  fi
  security_key_openpgp_get_pin $command admin_pin "new admin PIN" --admin-pin-file "$admin_pin_file" true
  security_key_openpgp_check_pin $command "new admin PIN" "$admin_pin" 8
  [ "$user_pin" = "$default_user_pin" ] && \
    error "$command: the new user PIN is the factory default. choose another one. "\
"nothing was changed." 1
  [ "$admin_pin" = "$current_admin_pin" ] && \
    error "$command: the new admin PIN is the same as the current one. choose "\
"another one. nothing was changed." 1
  [ "$user_pin" = "$admin_pin" ] && \
    error "$command: the new user PIN and admin PIN are the same. choose two "\
"different ones. nothing was changed." 1

  # the steps that succeeded, for the error messages
  security_key_openpgp_init_done=()
  security_key_openpgp_init_card "$serial"
  local counters admin_tries user_tries_before
  counters=$(security_key_openpgp_counters)
  admin_tries=${counters##* }
  user_tries_before=${counters%% *}
  log_detailed "$command: PIN retry counters before (user, reset code, admin): '$counters'"
  [[ "$admin_tries" =~ ^[0-9]+$ ]] || \
    error "$command: could not read the PIN retry counters of the card "\
"('gpg --card-status'). nothing was changed." 1
  if [ "$admin_tries" -le 1 ]; then
    error "$command: the admin PIN retry counter is $admin_tries: one more "\
"wrong try would block the OpenPGP applet for good, so no admin PIN was tried. "\
"nothing was changed. if you know the admin PIN, change the PINs by hand "\
"('gpg --card-edit', then 'admin' and 'passwd'), which resets the counter; "\
"otherwise reset the applet with 'sca security_key openpgp_reset --device "\
"$serial', which deletes the keys on it." 1
  fi

  # 1. the retry counters, on the default path only. they come first: on
  # firmware before 4.0, set-retries puts all three PINs back to their defaults.
  # it is also the probe for "still the default admin PIN".
  if [ $roll = false ]; then
    local count=${retries:-5}
    log_detailed "$command: ykman --device $serial openpgp access set-retries "\
"$count $count $count --admin-pin <factory default> --force"
    # ykman can't reach the card while scdaemon holds it
    gpgconf --kill scdaemon >/dev/null 2>&1
    local ykman_output
    if ! ykman_output=$(ykman --device "$serial" openpgp access set-retries \
        "$count" "$count" "$count" --admin-pin "$default_admin_pin" --force 2>&1); then
      log_detailed "$command: set-retries failed: '$ykman_output'"
      security_key_openpgp_init_card "$serial"
      local tries_after
      tries_after=$(security_key_openpgp_counters)
      tries_after=${tries_after##* }
      if [[ "$tries_after" =~ ^[0-9]+$ ]] && [ "$tries_after" -lt "$admin_tries" ]; then
        error "$command: the card's admin PIN is not the factory default "\
"$default_admin_pin, so its PINs were changed before. nothing was changed. "\
"this check spent one admin PIN try ($tries_after left; the right admin PIN "\
"resets the counter). if you know the admin PIN, rerun with --roll to change "\
"the PINs again; if it is blocked or unknown, reset the applet with 'sca "\
"security_key openpgp_reset --device $serial', which deletes the keys on it." 1
      fi
      error "$command: ykman could not set the PIN retry counters: "\
"${ykman_output:-no output}. nothing was changed." 1
    fi
    echo "PIN retry counters set to $count."
    security_key_openpgp_init_done+=("PIN retry counters set to $count")
  fi

  # 2. the user PIN. without --roll it is changed from the factory default
  # 123456 (passwd menu 1): set with the admin PIN (menu 2, unblock PIN), the
  # YubiKey puts its retry counter back to 3, whatever set-retries set. --roll,
  # and a rerun after a run cut short past this step, set it with the admin PIN,
  # as the current user PIN is not known; a wrong 123456 costs a user PIN try,
  # which the unblock gives back.
  local user_rc=1
  if [ $roll = false ]; then
    security_key_openpgp_init_change "$serial" 1 "$default_user_pin" "$user_pin"
    user_rc=$?
    [ $user_rc = 0 ] || log_detailed "$command: the user PIN could not be changed "\
"from the factory default (${security_key_openpgp_gpg_message:-rc $user_rc}); "\
"setting it with the admin PIN"
  fi
  [ $user_rc = 0 ] || security_key_openpgp_init_change "$serial" 2 "$current_admin_pin" "$user_pin"
  case $? in
    0 ) ;;
    2 )
      if [ ${#security_key_openpgp_init_done[@]} -eq 0 ]; then
        security_key_openpgp_init_card "$serial"
        counters=$(security_key_openpgp_counters)
        error "$command: the card rejected the current admin PIN. nothing was "\
"changed (${counters##* } admin PIN tries left)." 1
      fi
      security_key_openpgp_init_fail "the card rejected the admin PIN while "\
"setting the user PIN."
      ;;
    * )
      security_key_openpgp_init_fail "gpg could not set the user PIN"\
"${security_key_openpgp_gpg_message:+ (${security_key_openpgp_gpg_message})}."
      ;;
  esac
  echo "user PIN changed."
  security_key_openpgp_init_done+=("user PIN changed")

  # 3. the reset code (passwd menu 4), only if asked for
  if [ $want_reset_code = true ]; then
    security_key_openpgp_init_change "$serial" 4 "$current_admin_pin" "$reset_code" || \
      security_key_openpgp_init_fail "gpg could not set the reset code"\
"${security_key_openpgp_gpg_message:+ (${security_key_openpgp_gpg_message})}."
    echo "reset code set."
    security_key_openpgp_init_done+=("reset code set")
  fi

  # 4. the admin PIN (passwd menu 3), last
  security_key_openpgp_init_change "$serial" 3 "$current_admin_pin" "$admin_pin" || \
    security_key_openpgp_init_fail "gpg could not change the admin PIN"\
"${security_key_openpgp_gpg_message:+ (${security_key_openpgp_gpg_message})}."
  echo "admin PIN changed."

  # the card is changed: reading the counters back is not worth failing for,
  # so it runs in a subshell, which a failing read can only end
  gpgconf --kill scdaemon >/dev/null 2>&1
  counters=$(security_key_openpgp_select_card $command "$serial" 2>/dev/null && \
    security_key_openpgp_counters)
  log_detailed "$command: PIN retry counters after (user, reset code, admin): '$counters'"
  echo
  echo "the OpenPGP PINs of the YubiKey $serial are changed."
  if [ -n "$counters" ]; then
    echo "PIN retry counters (user PIN, reset code, admin PIN): $counters"
    # the user PIN counter after an unblock (menu 2) is the YubiKey's, not the
    # one set-retries set: say so rather than leave it unnoticed
    local user_tries=${counters%% *} user_tries_wanted=$user_tries_before
    [ $roll = false ] && user_tries_wanted=${retries:-5}
    if [[ "$user_tries" =~ ^[0-9]+$ ]] && [[ "$user_tries_wanted" =~ ^[0-9]+$ ]] && \
        [ "$user_tries" -lt "$user_tries_wanted" ]; then
      echo "note: the user PIN retry counter is $user_tries, not $user_tries_wanted: the"\
" YubiKey lowered it when the user PIN was set with the admin PIN. set the"\
" counters again with 'ykman openpgp access set-retries', which asks for the"\
" admin PIN (docs/gpg-yubikey.md, Retries)." >&2
    fi
  else
    echo "check the PIN retry counters with 'gpg --card-status'."
  fi
  if [ -n "$reset_code" ]; then
    echo "write the admin PIN and the reset code down and keep them with your"\
" offline backup: sca does not store them."
  else
    echo "write the admin PIN down and keep it with your offline backup: sca"\
" does not store it."
  fi
  log_detailed "$command: finished (serial=$serial)"
}
################################################################################
# exits with the message and the steps that already succeeded, so the user
# knows the state the card is in
#
# parameters
#   message - what failed
security_key_openpgp_init_fail() {
  local message="$1"
  local state='nothing was changed.'
  if [ ${#security_key_openpgp_init_done[@]} -gt 0 ]; then
    local step steps=''
    for step in "${security_key_openpgp_init_done[@]}"; do
      steps="${steps:+$steps; }$step"
    done
    state="already done: $steps. the admin PIN is still the old one: rerun "\
"the same command to finish."
  fi
  error "security_key_openpgp_init: $message $state" 1
}
################################################################################
# makes gpg's current OpenPGP card the one with the given serial, after a fresh
# start of scdaemon, and reads it into security_key_openpgp_card_status. exits
# if that can't be done: gpg acts on its current card, and with two keys
# attached it could otherwise change the PINs of the other one.
#
# scdaemon is restarted before every step: it remembers a verified admin PIN,
# and would then not ask for it, which would shift the PINs fed to gpg.
#
# parameters
#   serial - the yubikey serial, as ykman lists it
security_key_openpgp_init_card() {
  gpgconf --kill scdaemon >/dev/null 2>&1
  security_key_openpgp_select_card security_key_openpgp_init "$1" || \
    security_key_openpgp_init_fail "gpg acts on the OpenPGP card with serial "\
"'$security_key_openpgp_current_serial', not on the YubiKey $1, and could "\
"not be switched to it. unplug the other security keys and retry."
}
################################################################################
# runs one step of the gpg passwd menu on the card with the given serial.
# returns 0 when gpg reports success, 2 when the card rejected the current PIN,
# and 1 otherwise, with gpg's messages in security_key_openpgp_gpg_message.
#
# the PINs reach gpg on its stdin, which the printf builtin writes, so they are
# on no command line. under --pinentry-mode loopback every PIN prompt reads a
# line from --command-fd: the current PIN first (the user PIN for menu 1, else
# the admin PIN), then the new value and its repetition. should a gpg version
# ask for the new value only once, the repetition is read at the menu, which
# ignores any answer longer than one character, and q still ends it. the
# outcome is judged by security_key_openpgp_gpg_pin_result.
#
# parameters
#   serial      - the yubikey serial
#   menu        - 1 (user PIN, with the user PIN), 2 (user PIN, with the admin
#                 PIN), 3 (admin PIN), 4 (reset code)
#   current_pin - the current user PIN for menu 1, else the current admin PIN
#   new_pin     - the new value
security_key_openpgp_init_change() {
  local serial="$1" menu="$2"
  security_key_openpgp_init_card "$serial"
  log_detailed "security_key_openpgp_init_change: gpg --change-pin, menu $menu"
  local output rc
  output=$(printf '%s\n' "$menu" "$3" "$4" "$4" q | \
    gpg --no-tty --pinentry-mode loopback --command-fd 0 --status-fd 1 --change-pin 2>&1)
  rc=$?
  security_key_openpgp_gpg_pin_result security_key_openpgp_init_change $rc "$output"
}
security_key_openpgp_init_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
