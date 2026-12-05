################################################################################
# awaits for the security key of the given entity
#
# below commands test if there is a card in a reader. possibly not necessary
#
# local card_not_present=$(piv-tool --name | grep "Card not present")
# if [ -z "${card_not_present}" ]; then
#   log_detailed "security_key_init: piv card is detected"
# else
#   log_detailed "security_key_init: piv card is not inserted"
# fi
security_key_wait_for() {
  local device=''
  local timeout=''
  local OPTS
  OPTS=$(getopt -o h --long help,device:,timeout: -n "sca security_key wait_for" -- "$@") || error "failed parsing options. use sca security_key wait_for -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_wait_for_help
        return
      ;;
      --device )
        device=$2
        shift;shift
      ;;
      --timeout )
        timeout=$2
        [[ $timeout =~ ^[0-9]+$ ]] || error "security_key_wait_for: invalid "\
"value '$timeout' for --timeout: it must be a whole number of seconds (0 waits "\
"forever)." 1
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
  local entity="$1"
  shift
  log_detailed "security_key_wait_for: started (entity='$entity', device:'$device')"
  local allowed_values=(ca subca user service host)
  [[ ! " ${allowed_values[@]} " =~ " ${entity} " ]] && \
    error "security_key_wait_for: invalid value supplied for entity. use sca "\
"security_key wait_for -h for help." 1
  local entity_security_key_id=$(eval echo \$${entity}_security_key_id)
  # --device names the key for this run, in place of the configured one: that is
  # how a backup key of the same entity is reached. either one is matched
  # exactly, not as a prefix, so one serial can not stand in for a longer one.
  [ -n "$device" ] && entity_security_key_id="$device"
  local entity_security_key_type=$(eval echo \$${entity}_security_key_type)
  # a configured id that is not a serial can never match a key, so it is refused
  # here rather than waited on. a yubikey serial is all digits (as in ykman
  # info); other cards are read with opensc-tool, as hex bytes like 4C-35-1D.
  if [ -z "$device" ] && [ -n "$entity_security_key_id" ]; then
    local id_pattern='^[0-9]+$|^[0-9A-Fa-f]{2}(-[0-9A-Fa-f]{2})*$'
    local id_form="digits only, as in 'ykman info', or hex bytes such as "\
"'4C-35-1D-D2-5B-DE' for other cards"
    if [ "$entity_security_key_type" = "yubikey" ]; then
      id_pattern='^[0-9]+$'
      id_form="a YubiKey serial: digits only, as in 'ykman info'"
    fi
    [[ $entity_security_key_id =~ $id_pattern ]] || error "security_key_wait_for: "\
"'${entity}_security_key_id' is '$entity_security_key_id', which is not a "\
"security key serial ($id_form). fix it with 'sca config set $entity "\
"security_key_id SERIAL', or choose the key for this run with --device SERIAL." 1
  fi
  # how long to wait: --timeout, else security_key_wait_timeout, else no limit
  # for a person at a terminal and 10 seconds for a script, ci or anything else
  # that has no one to insert a key. 0 waits forever.
  if [ -z "$timeout" ]; then
    if [ -n "${security_key_wait_timeout:-}" ]; then
      timeout=$security_key_wait_timeout
      [[ $timeout =~ ^[0-9]+$ ]] || error "security_key_wait_for: invalid "\
"value '$timeout' for security_key_wait_timeout: it must be a whole number of "\
"seconds (0 waits forever)." 1
    elif [ -t 0 ]; then
      timeout=0
    else
      timeout=10
    fi
  fi
  log_detailed "security_key_wait_for: timeout is '$timeout' seconds"
  local start=$SECONDS
  # serials seen in the latest poll, named in the error when the wait gives up
  local last_seen_ids=''
  local last_seen_unreadable=false
  # wait for the relevant yubikey_id (entity_yubikey_id)
  local previous_security_key_ids=()
  local first_time=true
  while true; do
    # the flag is omitted entirely when no type is configured. passing it with an
    # empty, unquoted value made the word vanish, so getopt saw
    # --security-key-type with nothing after it and rejected the call -- and
    # security_key_id already treats an unset type as "any reader".
    local type_option=()
    [ -n "$entity_security_key_type" ] && \
      type_option=(--security-key-type "$entity_security_key_type")
    local current_security_key_ids=$(security_key_id "${type_option[@]}")
    last_seen_ids=''
    last_seen_unreadable=false
    if [ "$current_security_key_ids" != "- -" ]; then
      # we've retrieved some security key ids and their related reader numbers
      # now check if there's the one we're looking for
      local non_matched_keys=()
      local matched_keys=()
      local unreadable_keys=()
      # with no key configured or asked for, every key would match, and the first
      # one listed would be used. that is a guess, so it is refused as soon as
      # there is more than one to guess from.
      if [ -z "$entity_security_key_id" ] && \
        [ "$(printf '%s\n' "$current_security_key_ids" | awk 'NF' | wc -l)" -gt 1 ]; then
        error "security_key_wait_for: more than one security key is attached "\
"(serials: $(printf '%s\n' "$current_security_key_ids" | awk 'NF { printf "%s%s", sep, $1; sep=", " }')) "\
"and none is configured for '$entity'. choose one with --device SERIAL, or set "\
"it with 'sca config set $entity security_key_id SERIAL'." 1
      fi
      last_seen_ids=$(printf '%s\n' "$current_security_key_ids" | \
        awk 'NF && $1 != "-" { printf "%s%s", sep, $1; sep=", " }')
      printf '%s\n' "$current_security_key_ids" | awk '$1 == "-"' | grep -q . && \
        last_seen_unreadable=true
      while read -r current_security_key_id; do
        # if it is not the one we are looking for and it was not present in previous
        # itteration of the outer infinite loop, then we need to present the user
        # that they had just inserted a wrong security key.
        log_detailed "security_key_wait_for: now checking '$current_security_key_id' matches the configured one '$entity_security_key_id'"
        # a serial of '-' means the reader holds a card whose serial could not be
        # read. that is not a key with the wrong serial and must not be reported
        # as one.
        if [ "${current_security_key_id%% *}" = "-" ]; then
          unreadable_keys+=("$current_security_key_id")
          continue
        fi
        # with no key configured or asked for, the only key attached is used
        local id_matches=false
        if [ -z "$entity_security_key_id" ] || \
          [ "${current_security_key_id%% *}" = "$entity_security_key_id" ]; then
          id_matches=true
        fi
        if [ $id_matches = true ]; then
          # we've got the correct security key inserted, se exit infinte loop
          matched_keys+=($current_security_key_id)
          break
        else
          # the current_security_key_id is no match
          # was it present in previous outer loop iteration
          if [[ ! " ${previous_security_key_ids[@]} " =~ " ${current_security_key_id} " ]]; then
            non_matched_keys+=("$current_security_key_id")
          fi
        fi
      done <<< "$current_security_key_ids"
      if [ ${#matched_keys[@]} -ne 0 ]; then
        # output reader number on the last output line to indicate in which
        # smart card reader is the awaited security key
        echo "${matched_keys[1]}"
        break
      else
        if [ ${#non_matched_keys[@]} -ne 0 ]; then
          local new_serials=$(printf '%s\n' "${non_matched_keys[@]}" | \
            awk 'NF { printf "%s%s", sep, $1; sep=", " }')
          local awaited_from="configured for '$entity'"
          [ -n "$device" ] && awaited_from="asked for with --device"
          (>&2 echo "detected insertion of a security key with serial "\
"$new_serials, not the one $awaited_from ($entity_security_key_id). if it is "\
"the intended key, use it from now on with 'sca config set $entity "\
"security_key_id SERIAL', or for one run with --device SERIAL.")
          previous_security_key_ids+=("${non_matched_keys[@]}")
        fi
        if [ ${#unreadable_keys[@]} -ne 0 ] && [ $first_time = true ]; then
          (>&2 echo "a card is present whose serial could not be read, so it "\
"cannot be compared with the one configured for the '$entity'. check that the "\
"security key type configured for '$entity' is correct and that the tooling "\
"for it is installed.")
        fi
      fi
    else
      if [ $first_time = true ]; then
        (>&2 echo "please insert the security key for $entity")
      fi
    fi
    first_time=false
    if [ "$timeout" -gt 0 ] && [ $((SECONDS - start)) -ge "$timeout" ]; then
      local awaited_serial="${entity_security_key_id:-none configured}"
      local config_hint=''
      [ -z "$device" ] && [ -n "$entity_security_key_id" ] && \
        [ -n "$last_seen_ids" ] && config_hint="use an attached key from now on "\
"with 'sca config set $entity security_key_id SERIAL', "
      local attached="${last_seen_ids:-none}"
      [ $last_seen_unreadable = true ] && \
        attached="$attached (and a card whose serial could not be read)"
      error "security_key_wait_for: no security key for '$entity' (serial "\
"$awaited_serial) was attached within $timeout s; attached: $attached. attach "\
"it, ${config_hint}choose another with --device SERIAL, wait longer with --timeout SECONDS or "\
"security_key_wait_timeout (0 waits forever), or set "\
"${entity}_use_security_key=false if $entity should not use a security key." 1
    fi
    sleep 1
  done
  log_detailed "security_key_wait_for: finished (entity=$entity)"
}
security_key_wait_for_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
