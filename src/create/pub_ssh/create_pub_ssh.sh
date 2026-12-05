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
  common_require_entity "create pub_ssh" "$entity"
  log_detailed "create_pub_ssh: start (entity='${entity}', force='${force}')"

  local entity_pub_file=$(eval echo \${${entity}_pub_file})
  local entity_pub_ssh_file=$(eval echo \${${entity}_pub_ssh_file})
  # an empty ssh public key is what an older sca left when ssh-keygen was
  # missing: it holds nothing worth keeping, so it is treated as missing
  if [ -f "$entity_pub_ssh_file" ] && ! [ -s "$entity_pub_ssh_file" ]; then
    rm -f "$entity_pub_ssh_file"
  fi
  if [ -f "$entity_pub_ssh_file" ]; then
    if [ $force = false ]; then
      error "create_pub_ssh: the '$entity_pub_ssh_file' already exists. use "\
"--force to backup existing, and generate new one." 1
    else
      mv "$entity_pub_ssh_file" "$entity_pub_ssh_file.$RANDOM.bak"
    fi
  fi
  # an empty public key is what an older sca left when openssl could not read
  # the certificate: treated as missing, so it is made again or reported
  if [ -f "$entity_pub_file" ] && ! [ -s "$entity_pub_file" ]; then
    rm -f "$entity_pub_file"
  fi
  if ! [ -f "$entity_pub_file" ]; then
    local entity_use_security_key=$(eval echo \$${entity}_use_security_key)
    if [ $entity_use_security_key = false ]; then
      error "create_pub_ssh: the entity public key not found in file-system and \
the entity is not stored on secure key. please, check the configuration." 1
    else
      create_pub "$entity"
    fi
  fi
  local no_ssh_form_reason
  no_ssh_form_reason=$(create_pub_ssh_no_ssh_form_reason "$entity_pub_file")
  if [ -n "$no_ssh_form_reason" ]; then
    if [[ "$no_ssh_form_reason" == ssh-keygen* ]]; then
      >&2 echo "warning: no ssh public key for '$entity': ssh-keygen is not installed "\
"(package openssh-client; 'sca install' installs it)."
    else
      >&2 echo "note: no ssh public key for '$entity': OpenSSH has no key type for ML-DSA keys."
    fi
    log_detailed "create_pub_ssh: finish (entity='${entity}', force='${force}', no ssh form: ${no_ssh_form_reason})"
    return 0
  fi
  # ssh-keygen writes to a temporary file that is moved into place only when
  # it worked, so a failed conversion never leaves an empty ssh public key
  local tmp_pub_ssh_file
  tmp_pub_ssh_file=$(mktemp "${entity_pub_ssh_file}.XXXXXX") || \
    error "create_pub_ssh: could not create a temporary file next to '$entity_pub_ssh_file'." 1
  log_verbose "ssh-keygen -i -mPKCS8 -f $entity_pub_file > $entity_pub_ssh_file"
  if ssh-keygen -i -mPKCS8 -f "$entity_pub_file" > "$tmp_pub_ssh_file" \
      && [ -s "$tmp_pub_ssh_file" ]; then
    # mktemp makes the file private; give it the mode a redirect would have
    chmod "$(printf '%o' $(( 0666 & ~0$(umask) )))" "$tmp_pub_ssh_file"
    mv "$tmp_pub_ssh_file" "$entity_pub_ssh_file"
  else
    # an older ssh-keygen may not import every key type (ed25519 for one)
    rm -f "$tmp_pub_ssh_file"
    >&2 echo "warning: no ssh public key for '$entity': this system's ssh-keygen "\
"can't convert the key in '$entity_pub_file' to ssh form."
  fi

  log_detailed "create_pub_ssh: finish (entity='${entity}', force='${force}')"
}
################################################################################
# print why no ssh public key can be made from a public key file, or nothing
# when a conversion with ssh-keygen can be tried
#
# parameters
#   pub_file
#     the public key in pkcs8 form in a pem file
#
create_pub_ssh_no_ssh_form_reason() {
  local pub_file=$1
  # openssh has no key type for post-quantum signature keys, so there is no
  # ssh form to write
  if openssl pkey -pubin -in "$pub_file" -noout -text 2>/dev/null | grep -q "ML-DSA"; then
    echo "the key algorithm (ML-DSA) has no OpenSSH form"
  elif ! command -v ssh-keygen > /dev/null; then
    echo "ssh-keygen was not found (package openssh-client; 'sca install' installs it)"
  fi
}
create_pub_ssh_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
