################################################################################
# create public key file
#
# parameters
#   entity
#     the entity for which to create the public key file
#     allowed values are 'ca' 'user' 'host' and 'service'
#
create_pub() {
  local force=false
  local OPTS
  OPTS=$(getopt -o hf --long help,force -n 'create pub' -- "$@") || error "failed parsing options. use sca create pub -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        create_pub_help
        return
      ;;
      -f | --force )
        force=true;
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

  local entity=$1
  common_require_entity "create pub" "$entity"
  log_detailed "create_pub: start (entity='${entity}', force='${force}')"
  local entity_pub_file=$(eval echo \$${entity}_pub_file)
  local entity_crt_file=$(eval echo \$${entity}_crt_file)
  # openssl writes the public key here; it replaces entity_pub_file only once
  # it has been extracted, so a failed run leaves the old one alone
  local new_pub_file="${entity_pub_file}.new"
  local backup_old=false
  # an empty public key is what an older sca left when openssl could not read
  # the certificate: it holds nothing worth keeping, so it is treated as missing
  if [ -f "$entity_pub_file" ] && ! [ -s "$entity_pub_file" ]; then
    rm -f "$entity_pub_file"
  fi
  if [ -f "$entity_pub_file" ]; then
    if [ $force = false ]; then
      error "create_pub: the pub file already exists. use --force to backup and overwrite." 1
    else
      # backed up after the key has been extracted, not now
      backup_old=true
    fi
  fi
  local openssl_command="openssl x509 \
    -pubkey \
    -noout \
    -in $(printf '%q' "$entity_crt_file") \
    -out $(printf '%q' "$new_pub_file")"

  if ! [ -f "$entity_crt_file" ]; then
    local entity_use_security_key=$(eval echo \$${entity}_use_security_key)
    if [ $entity_use_security_key = false ]; then
      error "create_pub: can not find the certificate for the entity '$entity' "\
" on disk and it is not being stored on a security key." 1
    fi
    security_key_get_crt $entity
  fi

  # clears a leftover of a killed run
  rm -f "$new_pub_file"
  log_verbose "$openssl_command"
  # openssl can exit 0 without writing a key: never swap in an empty one
  if ! run_openssl_command "$openssl_command" || [ ! -s "$new_pub_file" ]; then
    rm -f "$new_pub_file"
    openssl_command_error "create pub: could not extract the public key from ${entity_crt_file}."
  fi
  if { [ $backup_old = true ] && ! mv "$entity_pub_file" "$entity_pub_file.$RANDOM.bak"; } || \
      ! mv -f "$new_pub_file" "$entity_pub_file"; then
    rm -f "$new_pub_file"
    error "create_pub: could not replace $entity_pub_file with the new public key" 1
  fi

  log_detailed "create_pub: finish (entity='${entity}', force='${force}')"
}

create_pub_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
