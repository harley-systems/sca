security_key_init() {
  local roll_keys=false
  local device=''
  local OPTS
  OPTS=$(getopt -o hr --long help,roll-keys,device: -n "sca security_key init" -- "$@") || error "failed parsing options. use sca security_key init -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_init_help
        return
      ;;
      -r | --roll-keys )
        roll_keys=true
        shift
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
  local entity="$1"
  log_detailed "security_key_init: started (roll_keys=$roll_keys, entity=$entity)"
  local allowed_values=(ca subca user service host)
  [[ ! " ${allowed_values[@]} " =~ " ${entity} " ]] && \
    error "security_key_init: invalid value supplied for entity. use sca "\
"security_key init -h for help." 1
  local entity_management_key_file=$(eval echo \$${entity}_yubikey_key_file)
  local entity_pin_file=$(eval echo \$${entity}_yubikey_pin_file)
  local entity_puk_file=$(eval echo \$${entity}_yubikey_puk_file)
  # checked before the key is waited for and before anything is written: only
  # yubikey can have its access keys set, and writing new values to the files
  # without setting them on the token would leave the files wrong.
  local entity_security_key_type=$(eval echo \$${entity}_security_key_type)
  case "$entity_security_key_type" in
    yubikey ) ;;
    pkcs11 )
      error "security_key_init: setting the pin, puk and management key is not "\
"supported for security_key_type 'pkcs11' yet. set them with your token's own "\
"tools and write them to '$entity_pin_file', '$entity_puk_file' and "\
"'$entity_management_key_file'. nothing was changed." 1 ;;
    * )
      error "security_key_init: unsupported security_key_type "\
"'$entity_security_key_type' for '$entity'. nothing was changed." 1 ;;
  esac
  # read before the wait: --device does not count as a configured id
  local configured_id=$(eval echo \$${entity}_security_key_id)
  # every key of an entity shares its one pin, puk and management key file, so
  # new values rolled on a backup key (--device naming another key than the
  # configured one) would leave the files out of step with the configured key
  if [ $roll_keys = true ] && [ -n "$device" ] && [ -n "$configured_id" ] && \
    [ "$device" != "$configured_id" ]; then
    error "security_key_init: --roll-keys is refused for '$device', which is not "\
"$entity's configured key $configured_id. the pin, puk and management key files "\
"are shared by every key of '$entity', so rolling them on a backup key would "\
"leave $configured_id out of step with them. roll the configured key first: "\
"'sca security_key init --roll-keys $entity', then set the same values on the "\
"backup key: the puk and management key by hand with 'yubico-piv-tool -a "\
"change-puk' and 'yubico-piv-tool -a set-mgm-key', then the pin with 'sca "\
"security_key unblock_pin --device $device $entity', which sets the pin in "\
"'$entity_pin_file' (see docs/yubikey.md, Multiple YubiKeys). nothing was "\
"changed." 1
  fi
  local default_management_key='010203040506070801020304050607080102030405060708'
  local default_pin='123456'
  local default_puk='12345678'
  # check if the management key file already exists on the disk. this only
  # looks at the files, so it is done before the key is touched.
  local old_management_key
  local old_pin
  local old_puk
  if [ -f "$entity_management_key_file" ] || [ -f "$entity_pin_file" ] || [ -f "$entity_puk_file" ] ; then
    if [ $roll_keys = false ]; then
      security_key_init_files_exist "$entity" "$entity_management_key_file" \
        "$entity_pin_file" "$entity_puk_file"
    else
      if [ -f "$entity_management_key_file" ] && [ -f "$entity_pin_file" ] && [ -f "$entity_puk_file" ]; then
        security_key_init_check_old "$entity" "$entity_management_key_file" \
          "$entity_pin_file" "$entity_puk_file"
        old_management_key=$(cat "$entity_management_key_file")
        old_pin=$(cat "$entity_pin_file")
        old_puk=$(cat "$entity_puk_file")
      else
        error "security_key_init: roll keys requested while some of the files are "\
"missing. Check the management key, pin and puk configuration." 1
      fi
    fi
  else
    if [ $roll_keys = true ]; then
      error "security_key_init: requested to roll keys but at least one of the "\
"configured entity keys doesn't exist." 1
    else
      old_management_key="$default_management_key"
      old_pin="$default_pin"
      old_puk="$default_puk"
    fi
  fi
  # checked before anything is written or the key is touched
  security_key_require_stdin_input security_key_init
  # the key is waited for once, and then named on every yubico-piv-tool call:
  # left to itself, yubico-piv-tool uses the first reader it finds, which with
  # more than one key attached need not be the one just waited for.
  local device_option=()
  [ -n "$device" ] && device_option=(--device "$device")
  local reader_slot_number
  reader_slot_number=$(security_key_wait_for "${device_option[@]}" "$entity") || exit $?
  # the serial of the key waited for, recorded at the end if none is configured
  local serial="$device"
  [ -z "$serial" ] && serial=$(security_key_id --security-key-type yubikey | \
    awk -v nr="$reader_slot_number" '$2 == nr { print $1; exit }')
  local reader_name
  reader_name=$(security_key_reader_name "$reader_slot_number") || exit $?
  local entity_private_folder=$(eval echo \$${entity}_private_folder)
  # init may run before create key, so the private folder may not exist yet.
  # it holds the pin, puk and management key, so it is kept to its owner.
  [ -z "$entity_private_folder" ] && \
    error "security_key_init: no private folder is configured for '$entity'." 1
  mkdir -p "$entity_private_folder" && chmod 700 "$entity_private_folder" || \
    error "security_key_init: could not create the private folder "\
"'$entity_private_folder'. nothing was changed on the security key." 1
  local management_key pin puk
  management_key=$(security_key_random_hex 48)
  pin=$(security_key_random_digits 6)
  puk=$(security_key_random_digits 8)
  # an empty value (od missing, /dev/urandom unreadable) would be set on the key
  # as-is
  [ ${#management_key} -eq 48 ] && [ ${#pin} -eq 6 ] && [ ${#puk} -eq 8 ] || \
    error "security_key_init: could not generate the new access keys (is od "\
"installed and /dev/urandom readable?). nothing was changed on the security key." 1
  # the new values go to temporary files next to the final ones before the key
  # is touched, so that if the run is cut short there is still a record of them
  # on disk. they are moved into place only once it is known what the key holds.
  #
  # printf, not echo: the PIN file is handed to libp11 as pin-source=file:, and
  # libp11 only started ignoring a trailing newline in 0.4.17. Below that it
  # reads the newline as part of the PIN, the token rejects it, and the attempt
  # spends one of three retries. The other two are read with $(cat), which
  # strips it either way -- written the same here so the files stay consistent.
  local management_key_tmp pin_tmp puk_tmp
  management_key_tmp=$(umask 077; mktemp "${entity_management_key_file}.new.XXXXXX") && \
    pin_tmp=$(umask 077; mktemp "${entity_pin_file}.new.XXXXXX") && \
    puk_tmp=$(umask 077; mktemp "${entity_puk_file}.new.XXXXXX") && \
    printf '%s' "${management_key}" > "${management_key_tmp}" && \
    printf '%s' "${pin}" > "${pin_tmp}" && \
    printf '%s' "${puk}" > "${puk_tmp}"
  if [ $? != 0 ]; then
    rm -f "$management_key_tmp" "$pin_tmp" "$puk_tmp"
    error "security_key_init: could not write the new access keys to "\
"'$entity_private_folder'. nothing was changed on the security key." 1
  fi
  # set the management key, pin and puk
  local changed=()
  local failed=''
  case "$entity_security_key_type" in
    yubikey )
      # quoted for eval: the reader name has spaces in it
      local reader_option=''
      [ -n "$reader_name" ] && reader_option='--reader "${reader_name}"'
      # the values go on stdin, never on the command line (see
      # security_key_require_stdin_input), in the order yubico-piv-tool reads
      # them: set-mgm-key asks for the current management key (bare -k), then
      # the new one; change-pin and change-puk for the current value, then the
      # new one, and they need no management key. printf is a builtin, so the
      # values are on no command line on their way there either.
      printf '%s\n%s\n' "${old_management_key}" "${management_key}" | \
        eval yubico-piv-tool ${reader_option} --stdin-input -k -a set-mgm-key ${redirect_err_out}
      if [ $? != 0 ]; then
        failed='management key'
      else
        changed+=('management key')
        printf '%s\n%s\n' "${old_pin}" "${pin}" | \
          eval yubico-piv-tool ${reader_option} --stdin-input -a change-pin ${redirect_err_out}
        if [ $? != 0 ]; then
          failed='pin'
        else
          changed+=('pin')
          printf '%s\n%s\n' "${old_puk}" "${puk}" | \
            eval yubico-piv-tool ${reader_option} --stdin-input -a change-puk ${redirect_err_out}
          if [ $? != 0 ]; then
            failed='puk'
          else
            changed+=('puk')
          fi
        fi
      fi
    ;;
  esac
  if [ ${#changed[@]} -eq 0 ]; then
    # nothing reached the key, so nothing on disk changes either
    rm -f "$management_key_tmp" "$pin_tmp" "$puk_tmp"
    error "security_key_init: Error while setting the management key. Was your "\
"yubikey already initialized? If so, you need to configure your yubikey "\
"management key, pin and puk. For further information type "\
"'sca security_key init --help'. Nothing was changed on the security key and "\
"the files were left as they were." 1
  fi
  # a step that failed after an earlier one succeeded leaves the key holding a
  # mix of new and old values. the files must say what the key holds, so the
  # credentials that were not changed keep their old values.
  [[ " ${changed[*]} " =~ " pin " ]] || printf '%s' "${old_pin}" > "${pin_tmp}"
  [[ " ${changed[*]} " =~ " puk " ]] || printf '%s' "${old_puk}" > "${puk_tmp}"
  if [ $roll_keys = true ]; then
    mv "$entity_management_key_file" "$entity_management_key_file.$RANDOM.bak"
    mv "$entity_pin_file" "$entity_pin_file.$RANDOM.bak"
    mv "$entity_puk_file" "$entity_puk_file.$RANDOM.bak"
  fi
  if ! { mv "$management_key_tmp" "$entity_management_key_file" && \
    mv "$pin_tmp" "$entity_pin_file" && mv "$puk_tmp" "$entity_puk_file"; }; then
    error "security_key_init: the security key was changed (${changed[*]}) but "\
"the files could not be moved into place. the values now on the key are in "\
"the temporary .new. files in '$entity_private_folder'." 1
  fi
  if [ -n "$failed" ]; then
    local changed_list=$(printf '%s, ' "${changed[@]}")
    error "security_key_init: Error while setting the $failed. The security key "\
"was partly changed. Changed on the key: ${changed_list%, }. The rest kept "\
"their old values. The files record what is on the key now. For further "\
"information type 'sca security_key init --help'." 1
  fi
  # with no id configured, the key just initialised becomes the entity's key.
  # only a yubikey serial (digits) is recorded: without ykman security_key_id
  # gives the opensc hex serial, which wait_for would refuse for a yubikey.
  if [ -z "$configured_id" ]; then
    if [[ $serial =~ ^[0-9]+$ ]]; then
      config_set "$entity" security_key_id "$serial"
      (>&2 echo "note: recorded this key's serial for $entity: "\
"${entity}_security_key_id=$serial (change it with 'sca config set $entity "\
"security_key_id SERIAL')")
    else
      (>&2 echo "note: could not read this key's YubiKey serial (is ykman "\
"installed?), so none was recorded for $entity. set it with 'sca config set "\
"$entity security_key_id SERIAL'.")
    fi
  fi
  log_detailed "security_key_init: finished (roll_keys=$roll_keys, entity=$entity)"
}
# security_key_init_files_exist ENTITY KEY_FILE PIN_FILE PUK_FILE - stops
# init, which found some of the files, with the next step to take. it names
# the files, never what is in them.
security_key_init_files_exist() {
  local entity="$1"
  shift
  local files=() file non_empty=false
  for file in "$@"; do
    [ -f "$file" ] || continue
    files+=("$file")
    [ -s "$file" ] && non_empty=true
  done
  local nl=$'\n'
  local msg list='' rm_list=''
  for file in "${files[@]}"; do
    list+="  '$file'$nl"
    rm_list+=" '$file'"
  done
  if [ $non_empty = false ]; then
    msg="security_key_init: these pin, puk or management key files for '$entity' "\
"exist but are empty, left by an older sca:$nl$list"\
"they hold nothing and can be deleted:$nl"\
"  rm$rm_list$nl"\
"  sca security_key init $entity$nl"\
"nothing was changed."
  else
    msg="security_key_init: '$entity' already has these pin, puk or management "\
"key files:$nl$list"
    [ ${#files[@]} -eq $# ] && msg+="if the security key still has these values, "\
"roll them:$nl  sca security_key init --roll-keys $entity$nl"
    msg+="if the key was reset or replaced, the files no longer match it. reset "\
"its PIV application (this erases every PIV key and certificate on it) and the "\
"files are moved aside:$nl  sca security_key reset $entity$nl"\
"or move the files aside by hand (keep them as a backup), then:$nl"\
"  sca security_key init $entity$nl"\
"nothing was changed."
  fi
  error "$msg" 1
}
# security_key_init_check_old ENTITY KEY_FILE PIN_FILE PUK_FILE - stops --roll-keys
# before the key is touched unless the current values can be sent to it: each
# file holds something, and the management key is 48 hex characters. every
# file that fails is named, never what is in it.
security_key_init_check_old() {
  local entity="$1" key_file="$2" pin_file="$3" puk_file="$4"
  local nl=$'\n'
  local list='' file
  for file in "$key_file" "$pin_file" "$puk_file"; do
    [ -s "$file" ] || list+="  '$file': empty$nl"
  done
  if [ -s "$key_file" ]; then
    local key
    key=$(cat "$key_file")
    [[ $key =~ ^[0-9A-Fa-f]{48}$ ]] || \
      list+="  '$key_file': not 48 hex characters$nl"
  fi
  [ -z "$list" ] && return 0
  error "security_key_init: --roll-keys needs the values now on the security "\
"key, and these files can not hold them:$nl$list"\
"put the values the key has in them, or, if they are not known, reset the "\
"key's PIV application (this erases every PIV key and certificate on it): "\
"sca security_key reset $entity. nothing was changed." 1
}
security_key_init_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
