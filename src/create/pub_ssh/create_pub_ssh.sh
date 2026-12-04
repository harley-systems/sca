################################################################################
# create public key in form suitable for ssh
#
# parameters
#   entity
#     the entity for which to create the public key file in ssh format
#     allowed values are 'ca' 'user' 'host' and 'service'
#
create_pub_ssh() {
  local force=false
  local OPTS
  OPTS=$(getopt -o hf --long help,force -n 'create pub_ssh' -- "$@") || error "failed parsing options. use sca create pub_ssh -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        create_pub_ssh_help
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
  log_detailed "create_pub_ssh: start (entity='${entity}', force='${force}')"

  local entity_pub_file=$(eval echo \${${entity}_pub_file})
  local entity_pub_ssh_file=$(eval echo \${${entity}_pub_ssh_file})
  if [ -f $entity_pub_ssh_file ]; then
    if [ $force = false ]; then
      error "create_pub_ssh: the '$entity_pub_ssh_file' already exists. use "\
"--force to backup existing, and generate new one." 1
    else
      mv "$entity_pub_ssh_file" "$entity_pub_ssh_file.$RANDOM.bak"
    fi
  fi
  if ! [ -f $entity_pub_file ]; then
    local entity_use_security_key=$(eval echo \$${entity}_use_security_key)
    if [ $entity_use_security_key = false ]; then
      error "create_pub_ssh: the entity public key not found in file-system and "\
        "the entity is not stored on secure key. please, check the configuration." 1
    else
      create_pub "$entity"
    fi
  fi
  # openssh has no key type for post-quantum signature keys, so there is no
  # ssh form to write
  if openssl pkey -pubin -in "$entity_pub_file" -noout -text 2>/dev/null | grep -q "ML-DSA"; then
    >&2 echo "note: no ssh public key for '$entity': OpenSSH has no key type for ML-DSA keys."
    log_detailed "create_pub_ssh: finish (entity='${entity}', force='${force}', no ssh form)"
    return 0
  fi
  local ssh_keygen_command="ssh-keygen \
    -i \
    -mPKCS8 \
    -f $entity_pub_file \
    > $entity_pub_ssh_file"

  log_verbose "$ssh_keygen_command"
  if ! eval "$ssh_keygen_command" && command -v ssh-keygen > /dev/null; then
    # an older ssh-keygen may not import every key type (ed25519 for one).
    # don't leave an empty ssh public key behind
    rm -f "$entity_pub_ssh_file"
    >&2 echo "warning: no ssh public key for '$entity': this system's ssh-keygen "\
"can't convert the key in '$entity_pub_file' to ssh form."
  fi

  log_detailed "create_pub_ssh: finish (entity='${entity}', force='${force}')"
}
create_pub_ssh_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
