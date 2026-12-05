security_key_change_pin() {
  local device=''
  local new_pin_file=''
  local new_pin_file_given=false
  local no_pin_file=false
  local OPTS
  OPTS=$(getopt -o h --long help,device:,new-pin-file:,no-pin-file -n "sca security_key change_pin" -- "$@") || error "failed parsing options. use sca security_key change_pin -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_change_pin_help
        return
      ;;
      --device )
        device=$2
        shift;shift
      ;;
      --new-pin-file )
        new_pin_file=$2
        new_pin_file_given=true
        shift;shift
      ;;
      --no-pin-file )
        no_pin_file=true
        shift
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
  [ $# -gt 1 ] && error "security_key_change_pin: unexpected argument '$2'. "\
"use sca security_key change_pin -h for help." 1
  local entity="${1:-user}"
  log_detailed "security_key_change_pin: started (entity=$entity, device:'$device', new_pin_file:'$new_pin_file', no_pin_file=$no_pin_file)"
  local allowed_values=(ca subca user service host)
  [[ ! " ${allowed_values[@]} " =~ " ${entity} " ]] && \
    error "security_key_change_pin: invalid value '$entity' for the entity. "\
"supported values are 'ca', 'subca', 'user', 'host' and 'service'. use sca "\
"security_key change_pin -h for help." 1
  local entity_security_key_type=$(eval echo \$${entity}_security_key_type)
  [ "$entity_security_key_type" != yubikey ] && \
    error "security_key_change_pin: changing the pin is supported for "\
"security_key_type 'yubikey' only, '$entity' has '$entity_security_key_type'. "\
"nothing was changed." 1
  # every key of an entity shares its one pin file, so a backup key (--device
  # naming another key than the configured one) never changes it: the
  # configured key is changed first, and each backup then gets the same pin
  # with unblock_pin, which sets it with the puk the keys share.
  local configured_id=$(eval echo \$${entity}_security_key_id)
  if [ -n "$device" ] && [ -n "$configured_id" ] && [ "$device" != "$configured_id" ]; then
    error "security_key_change_pin: '$device' is not $entity's configured key "\
"$configured_id. every key of '$entity' shares one pin file, so change the "\
"configured key first: 'sca security_key change_pin $entity', then set the "\
"same pin on each backup with 'sca security_key unblock_pin --device $device "\
"$entity'. nothing was changed." 1
  fi
  # the ca and sub-ca sign with the pin from their pin file, with no terminal
  # to ask on
  if [ $no_pin_file = true ] && { [ "$entity" = ca ] || [ "$entity" = subca ]; }; then
    error "security_key_change_pin: --no-pin-file is refused for '$entity': "\
"signing with the $entity key reads the pin from its pin file. nothing was "\
"changed." 1
  fi
  [ $new_pin_file_given = true ] && [ -z "$new_pin_file" ] && \
    error "security_key_change_pin: --new-pin-file needs a file name. nothing "\
"was changed." 1
  security_key_require_stdin_input security_key_change_pin
  local entity_pin_file=$(eval echo \$${entity}_yubikey_pin_file)
  local entity_private_folder=$(eval echo \$${entity}_private_folder)
  # every wrong pin spends one of its retries, and a blocked pin needs the
  # puk. so the new pin is read and checked first, where a typo costs nothing,
  # and the key is tried once only.
  local new_pin
  security_key_openpgp_get_pin security_key_change_pin new_pin "new PIV PIN" \
    --new-pin-file "$new_pin_file" true
  security_key_change_pin_check "$new_pin"
  # the current pin, when sca has it; else it is asked for once the key is
  # known to have tries left
  local pin='' pin_from_file=false
  if [ -s "$entity_pin_file" ]; then
    IFS= read -r -d '' pin < "$entity_pin_file"
    pin=${pin%$'\n'}
    pin_from_file=true
    [ "$pin" = "$new_pin" ] && \
      error "security_key_change_pin: the new pin is the pin in "\
"'$entity_pin_file' already, so there is nothing to change. nothing was "\
"changed." 1
  fi
  # the key is waited for once, and then named on the yubico-piv-tool calls:
  # left to itself, yubico-piv-tool uses the first reader it finds, which with
  # more than one key attached need not be the one just waited for.
  local device_option=()
  [ -n "$device" ] && device_option=(--device "$device")
  local reader_slot_number
  reader_slot_number=$(security_key_wait_for "${device_option[@]}" "$entity") || exit $?
  # the serial of the key, to find the other entities on it, and for messages
  local serial="${device:-$configured_id}"
  [ -z "$serial" ] && serial=$(security_key_id --security-key-type yubikey | \
    awk -v nr="$reader_slot_number" '$2 == nr { print $1; exit }')
  local reader_name
  reader_name=$(security_key_reader_name "$reader_slot_number") || exit $?
  # quoted for eval: the reader name has spaces in it
  local reader_option=''
  [ -n "$reader_name" ] && reader_option='--reader "${reader_name}"'
  local piv_info_command="ykman piv info"
  [[ "$serial" =~ ^[0-9]+$ ]] && piv_info_command="ykman --device $serial piv info"
  # the tries left, read without a pin. with one left, a wrong pin would block
  # it, so nothing is tried.
  local status_output
  status_output=$(eval yubico-piv-tool ${reader_option} -a status 2>&1)
  local status_result=$?
  local tries_left=$(printf '%s\n' "$status_output" | \
    sed -n 's/^PIN tries left:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n 1)
  log_detailed "security_key_change_pin: yubico-piv-tool -a status exited $status_result, pin tries left:'$tries_left'"
  if [ $status_result != 0 ] || [ -z "$tries_left" ]; then
    error "security_key_change_pin: could not read how many pin tries the "\
"security key has left, so the pin was not tried. check them with "\
"'$piv_info_command'. nothing was changed." 1
  fi
  if [ "$tries_left" -eq 0 ]; then
    error "security_key_change_pin: the pin is blocked: no pin tries are left. "\
"unblock it first with 'sca security_key unblock_pin $entity'. nothing was "\
"changed." 1
  fi
  if [ "$tries_left" -eq 1 ]; then
    local unblock_hint="sca security_key unblock_pin $entity"
    [ $pin_from_file = true ] && unblock_hint="sca security_key unblock_pin --keep-pin $entity"
    error "security_key_change_pin: only one pin try is left, and a wrong pin "\
"would block the pin, so nothing was tried. reset the tries with "\
"'$unblock_hint', then change the pin. nothing was changed." 1
  fi
  if [ $pin_from_file = false ]; then
    [ -t 0 ] || \
      error "security_key_change_pin: the pin file '$entity_pin_file' is "\
"missing or empty, and stdin is not a terminal to ask for the current pin on. "\
"nothing was changed." 1
    security_key_openpgp_get_pin security_key_change_pin pin "current PIV PIN" \
      "" "" false
    [ "$pin" = "$new_pin" ] && \
      error "security_key_change_pin: the new pin is the current pin, so there "\
"is nothing to change. nothing was changed." 1
  fi
  # as in unblock_pin: the new pin goes to a 0600 temporary file next to the
  # pin file before the key is touched, and replaces the pin file only once the
  # key has taken it. printf, not echo: libp11 below 0.4.17 reads a trailing
  # newline in a pin-source file as part of the pin.
  local pin_tmp=''
  if [ $no_pin_file = false ]; then
    [ -z "$entity_private_folder" ] && \
      error "security_key_change_pin: no private folder is configured for "\
"'$entity'. nothing was changed." 1
    mkdir -p "$entity_private_folder" && chmod 700 "$entity_private_folder" || \
      error "security_key_change_pin: could not create the private folder "\
"'$entity_private_folder'. nothing was changed." 1
    pin_tmp=$(umask 077; mktemp "${entity_pin_file}.new.XXXXXX") && \
      printf '%s' "${new_pin}" > "${pin_tmp}"
    if [ $? != 0 ]; then
      rm -f "$pin_tmp"
      error "security_key_change_pin: could not write the new pin next to "\
"'$entity_pin_file'. nothing was changed." 1
    fi
  fi
  # the pins go on stdin, never on the command line (see
  # security_key_require_stdin_input): change-pin reads the current pin, then
  # the new one. the names of its prompts, which it prints, are left out of the
  # output.
  local change_output
  change_output=$(printf '%s\n%s\n' "${pin}" "${new_pin}" | \
    eval yubico-piv-tool ${reader_option} --stdin-input -a change-pin 2>&1)
  local change_result=$?
  change_output=$(printf '%s\n' "$change_output" | grep -v -x -e 'pin' -e 'new pin')
  log_detailed "security_key_change_pin: yubico-piv-tool exited $change_result: $change_output"
  if [ $change_result != 0 ]; then
    rm -f "$pin_tmp"
    # yubico-piv-tool says "now N tries left" for a wrong pin, and that the pin
    # "is blocked" once none are left
    local pin_state
    tries_left=$(printf '%s' "$change_output" | \
      sed -n 's/.*now \([0-9][0-9]*\) tries left.*/\1/p' | head -n 1)
    if [ -n "$tries_left" ]; then
      pin_state="the current pin was refused; $tries_left pin tries remain."
      if [ $pin_from_file = true ]; then
        pin_state="$pin_state the pin in '$entity_pin_file' is out of step "\
"with the key."
      fi
    elif printf '%s' "$change_output" | grep -qi 'blocked'; then
      pin_state="the pin is blocked; no pin tries remain."
    else
      pin_state="the number of pin tries left is not known; check it with "\
"'$piv_info_command'. yubico-piv-tool said: $change_output"
    fi
    local next_step="if the current pin is lost, set a new one with 'sca "\
"security_key unblock_pin $entity'."
    error "security_key_change_pin: the security key did not change the pin. "\
"$pin_state the pin file was left as it was and no further attempt was made. "\
"$next_step" 1
  fi
  local written=()
  if [ -n "$pin_tmp" ]; then
    if ! mv "$pin_tmp" "$entity_pin_file"; then
      error "security_key_change_pin: the pin was changed on the security key, "\
"but the pin file could not be replaced. the new pin is in '$pin_tmp'." 1
    fi
    written+=("$entity_pin_file")
  elif [ -e "$entity_pin_file" ]; then
    rm -f "$entity_pin_file" || \
      error "security_key_change_pin: the pin was changed on the security key, "\
"but the pin file '$entity_pin_file' could not be removed. it holds the old "\
"pin: remove it by hand." 1
  fi
  # the pin belongs to the key, not to the entity: another entity on the same
  # key whose pin file held the old pin would now spend its tries on it
  local entity_names=(ca subca user service host)
  local other_entity other_pin_file other_pin other_tmp
  local left_alone=()
  if [[ "$serial" =~ ^[0-9]+$ ]]; then
    for other_entity in "${entity_names[@]}"; do
      [ "$other_entity" = "$entity" ] && continue
      [ "$(eval echo \$${other_entity}_use_security_key)" = true ] || continue
      [ "$(eval echo \$${other_entity}_security_key_type)" = yubikey ] || continue
      [ "$(eval echo \$${other_entity}_security_key_id)" = "$serial" ] || continue
      other_pin_file=$(eval echo \$${other_entity}_yubikey_pin_file)
      [ "$other_pin_file" = "$entity_pin_file" ] && continue
      other_pin=''
      if [ -s "$other_pin_file" ]; then
        IFS= read -r -d '' other_pin < "$other_pin_file"
        other_pin=${other_pin%$'\n'}
      fi
      if [ -z "$other_pin" ] || [ "$other_pin" != "$pin" ]; then
        left_alone+=("$other_entity ('$other_pin_file')")
        continue
      fi
      other_tmp=$(umask 077; mktemp "${other_pin_file}.new.XXXXXX") && \
        printf '%s' "${new_pin}" > "${other_tmp}" && \
        mv "$other_tmp" "$other_pin_file"
      if [ $? != 0 ]; then
        rm -f "$other_tmp"
        left_alone+=("$other_entity ('$other_pin_file', which could not be written)")
        continue
      fi
      written+=("$other_pin_file")
    done
  fi
  echo "the pin of the security key${serial:+ $serial} is changed."
  if [ ${#written[@]} -ne 0 ]; then
    echo "the new pin is in:"
    printf '  %s\n' "${written[@]}"
  fi
  if [ $no_pin_file = true ]; then
    >&2 echo "warning: '$entity' has no pin file now. sca security_key verify, "\
"approve, create crt and security_key piv_ssh setup --agent will ask for the "\
"pin for '$entity', and fail where there is no terminal to ask on."
  fi
  if [ ${#left_alone[@]} -ne 0 ]; then
    >&2 echo "warning: these entities are configured for the same key, but "\
"their pin files did not hold the old pin, so they were left as they are: "\
"${left_alone[*]}. if they sign with this key, write the new pin to them."
  fi
  log_detailed "security_key_change_pin: finished (entity=$entity, files written: ${#written[@]})"
}
################################################################################
# exits unless a new PIV pin is one line of 6 to 8 printable ascii characters
# with no whitespace. the key takes 6 to 8 bytes; whitespace is refused since
# the pin goes through read, askpass and environment variables.
#
# parameters
#   value - the new pin
security_key_change_pin_check() {
  local value="$1"
  [[ "$value" == *$'\n'* ]] && \
    error "security_key_change_pin: the new pin must be a single line. "\
"nothing was changed." 1
  # the key counts bytes
  local LC_ALL=C
  if [ ${#value} -lt 6 ] || [ ${#value} -gt 8 ]; then
    error "security_key_change_pin: the new pin must be 6 to 8 characters "\
"long. nothing was changed." 1
  fi
  [[ "$value" =~ ^[[:graph:]]+$ ]] || \
    error "security_key_change_pin: the new pin may hold only printable ascii "\
"characters, with no spaces. nothing was changed." 1
}
security_key_change_pin_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
