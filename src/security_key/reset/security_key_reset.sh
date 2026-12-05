################################################################################
# asks to reset the PIV application of the key with the given serial, and
# exits unless it is confirmed. at a terminal the serial must be typed, with or
# without --yes. without a terminal, --yes is the confirmation.
#
# parameters
#   serial - the serial of the key to be reset
#   yes    - true when --yes was given
security_key_reset_confirm() {
  local serial="$1"
  local yes="$2"
  if [ -t 0 ]; then
    local answer=''
    read -r -p "type the serial ($serial) to reset its PIV application: " answer
    [ "$answer" = "$serial" ] || \
      error "security_key_reset: the serial was not typed. nothing was changed." 1
  elif [ "$yes" = true ]; then
    log_detailed "security_key_reset: stdin is not a terminal and --yes was given"
  else
    error "security_key_reset: stdin is not a terminal to confirm the reset on. "\
"nothing was changed; rerun with --yes to reset without a terminal." 1
  fi
}
security_key_reset() {
  local yes=false
  local device=''
  local OPTS
  OPTS=$(getopt -o hy --long help,yes,device: -n "sca security_key reset" -- "$@") || error "failed parsing options. use sca security_key reset -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        security_key_reset_help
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
  log_detailed "security_key_reset: started (yes=$yes, entity=$entity, device:'$device')"
  local allowed_values=(ca subca user service host)
  [[ ! " ${allowed_values[@]} " =~ " ${entity} " ]] && \
    error "security_key_reset: invalid value supplied for entity. use sca "\
"security_key reset -h for help. nothing was changed." 1
  local entity_security_key_type=$(eval echo \$${entity}_security_key_type)
  [ "$entity_security_key_type" != yubikey ] && \
    error "security_key_reset: resetting the PIV application is supported for "\
"security_key_type 'yubikey' only, '$entity' has '$entity_security_key_type'. "\
"nothing was changed." 1
  command -v ykman >/dev/null 2>&1 || \
    error "security_key_reset: ykman not found. install it (e.g. sudo apt "\
"install yubikey-manager). nothing was changed." 1
  # every key of an entity shares its pin, puk and management key files, so a
  # reset of a backup key (--device naming another key than the configured one)
  # leaves them as they are: the configured key still has those values.
  local configured_id=$(eval echo \$${entity}_security_key_id)
  local backup=false
  [ -n "$device" ] && [ -n "$configured_id" ] && [ "$device" != "$configured_id" ] && \
    backup=true
  # the key is chosen as init chooses it, and then named by its hardware serial
  # on every ykman call: a reset of whichever key ykman finds first could
  # destroy another key's PIV keys.
  local device_option=()
  [ -n "$device" ] && device_option=(--device "$device")
  local reader_slot_number
  reader_slot_number=$(security_key_wait_for "${device_option[@]}" "$entity") || exit $?
  local serial
  serial=$(security_key_id --security-key-type yubikey | \
    awk -v nr="$reader_slot_number" '$2 == nr { print $1; exit }')
  [[ "$serial" =~ ^[0-9]+$ ]] || \
    error "security_key_reset: the key in reader '$reader_slot_number' has no "\
"YubiKey hardware serial ('$serial') to name it by. nothing was changed." 1
  log_detailed "security_key_reset: reader '$reader_slot_number' holds the key '$serial'"
  # what will be lost. piv info shows the slots, the certificates and the retry
  # counters, never a pin, puk or management key.
  local piv_info
  piv_info=$(ykman --device "$serial" piv info 2>&1) || \
    piv_info="could not read the PIV contents: $piv_info"
  local entity_names=(ca subca user service host)
  local other_entities=()
  local other_entity
  for other_entity in "${entity_names[@]}"; do
    [ "$other_entity" = "$entity" ] && continue
    [ "$(eval echo \$${other_entity}_use_security_key)" = true ] || continue
    [ "$(eval echo \$${other_entity}_security_key_type)" = yubikey ] || continue
    [ "$(eval echo \$${other_entity}_security_key_id)" = "$serial" ] || continue
    other_entities+=("$other_entity")
  done
  {
    echo "this resets the PIV application of the security key $serial, and"
    echo "destroys every PIV key and certificate on it:"
    printf '%s\n' "$piv_info" | sed 's/^/  /'
    if [ ${#other_entities[@]} -ne 0 ]; then
      echo "the key is configured for ${other_entities[*]} as well: their PIV keys"
      echo "on it go too, and their pin, puk and management key files are left as"
      echo "they are."
    fi
    echo "the OpenPGP, FIDO2 and OTP applications are not touched."
    if [ $backup = true ]; then
      echo "$serial is a backup key of '$entity' (its configured key is"
      echo "$configured_id): the pin, puk and management key files of '$entity' are"
      echo "kept, as they are."
    fi
  } >&2
  security_key_reset_confirm "$serial" "$yes"
  local reset_output
  reset_output=$(ykman --device "$serial" piv reset --force 2>&1)
  local reset_result=$?
  log_detailed "security_key_reset: ykman piv reset exited $reset_result: $reset_output"
  [ $reset_result != 0 ] && \
    error "security_key_reset: ykman could not reset the PIV application of "\
"the key $serial: $reset_output. the pin, puk and management key files were "\
"left as they were." 1
  if [ $backup = true ]; then
    local entity_key_file=$(eval echo \$${entity}_key_file)
    local entity_crt_file=$(eval echo \$${entity}_crt_file)
    echo "the PIV application of the security key $serial is reset to its factory pin, puk and management key."
    echo "the pin, puk and management key files of '$entity' were kept: they still hold the values of $configured_id."
    # the backup holds the same private key as the configured key, so only
    # that key is put back on it: a new key would not match the configured one
    echo "next:"
    echo "  sca security_key init --backup --device $serial $entity"
    if [ -f "$entity_key_file" ]; then
      echo "  sca security_key upload --device $serial $entity key"
      if [ -f "$entity_crt_file" ]; then
        echo "  sca security_key upload --device $serial $entity crt"
      fi
    else
      echo "  restore $entity_key_file from your offline backup"
      echo "  sca security_key upload --device $serial $entity key"
      if [ -f "$entity_crt_file" ]; then
        echo "  sca security_key upload --device $serial $entity crt"
      fi
      echo "  then delete $entity_key_file again"
    fi
    echo "  sca security_key verify --device $serial $entity"
    log_detailed "security_key_reset: finished (entity=$entity, serial=$serial, backup of $configured_id, files kept)"
    return
  fi
  # the files now hold values the key no longer has. they are moved aside, never
  # deleted or overwritten, so that init can start from the factory defaults.
  local timestamp=$(date -u +%Y%m%dT%H%M%SZ)
  local name file backup n
  local moved=()
  for name in key pin puk; do
    file=$(eval echo \$${entity}_yubikey_${name}_file)
    [ -n "$file" ] && [ -e "$file" ] || continue
    backup="${file}.reset-${timestamp}.bak"
    n=1
    while [ -e "$backup" ]; do
      backup="${file}.reset-${timestamp}.${n}.bak"
      n=$((n + 1))
    done
    if ! mv "$file" "$backup" || ! chmod 600 "$backup"; then
      error "security_key_reset: the PIV application of the key $serial WAS "\
"reset, but '$file' could not be moved aside to '$backup'. move it aside by hand "\
"before you run 'sca security_key init $entity'." 1
    fi
    moved+=("$backup")
  done
  echo "the PIV application of the security key $serial is reset to its factory pin, puk and management key."
  if [ ${#moved[@]} -ne 0 ]; then
    echo "the old pin, puk and management key files of '$entity' were kept as:"
    printf '  %s\n' "${moved[@]}"
  fi
  # create key keeps the private key in the entity's key file: when it is still
  # there, putting it back on the key keeps the old certificate valid
  local entity_key_file=$(eval echo \$${entity}_key_file)
  local entity_crt_file=$(eval echo \$${entity}_crt_file)
  echo "next:"
  echo "  sca security_key init $entity"
  if [ -f "$entity_key_file" ]; then
    echo "  sca security_key upload $entity key"
    if [ -f "$entity_crt_file" ]; then
      echo "  sca security_key upload $entity crt"
    fi
    echo "this puts the same key, kept in $entity_key_file, back on the key: its"
    echo "certificate stays valid, so no new csr or revoke is needed. to start with a"
    echo "new key instead: sca create key --force $entity, sca create csr --force $entity,"
    echo "and have the new csr approved (sca approve --force)."
  else
    # create key tells to back the key file up offline and delete it, so it is
    # normally gone by now: putting the backup back comes first
    echo "if you have an offline backup of the key, put the same key back: its"
    echo "certificate stays valid, so no new csr or revoke is needed."
    echo "  restore $entity_key_file from your backup"
    echo "  sca security_key upload $entity key"
    if [ -f "$entity_crt_file" ]; then
      echo "  sca security_key upload $entity crt"
    fi
    echo "  then delete $entity_key_file again"
    echo "without a backup, or to start with a new key:"
    echo "  sca create key --force $entity"
    echo "  sca create csr --force $entity, and have it approved (sca approve --force)"
  fi
  if [ "$entity" = subca ]; then
    # revoke acts on the certificate file the root CA holds, which approving
    # the new csr replaces
    echo "if you make a new sub-CA key, revoke the old sub-CA certificate on the root CA with sca revoke subca before you approve the new csr."
  fi
  log_detailed "security_key_reset: finished (entity=$entity, serial=$serial)"
}
security_key_reset_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
