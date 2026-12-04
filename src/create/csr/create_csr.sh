################################################################################
# creating entity certificate signing request $<entity>_csr_file
#
# parameters
#   entity
#     the entity for which to create certificate signature reuest document
#     allowed values are 'ca' 'subca' 'user' 'host' and 'service'
#
create_csr() {
  local force=false
  local OPTS
  OPTS=$(getopt -o hf --long help,force -n 'create csr' -- "$@") || error "failed parsing options. use sca create csr -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        create_csr_help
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
  local entity="$1"
  local use_openssl_config_file="${sca_conf_folder}${entity}.ini"
  log_detailed "create_csr: start (entity='${entity}', use_openssl_config_file='${use_openssl_config_file}', force='${force}')"
  local entity_key_file=$(eval echo \$${entity}_key_file)
  local entity_use_security_key=$(eval echo \$${entity}_use_security_key)
  local entity_csr_file=$(eval echo \$${entity}_csr_file)
  if [ -f "$entity_csr_file" ]; then
    if [ $force = false ]; then
      error "a certificate signature request already exist in the file system. "\
"if you wish to backup existing one and generate a new one, use the "\
"--force option." 1
    else
      mv "$entity_csr_file" "$entity_csr_file.$RANDOM.bak"
    fi
  fi
  local openssl_command=""
  local entity_pin=""
  # check if the key file exists in the file system
  # a configured security key wins over a key file. the file used to win
  # whenever it existed, which silently reduced use_security_key=true to a
  # no-op and signed with a copy of a key that is meant to be unexportable.
  if [ "$entity_use_security_key" = true ] && [ -f "$entity_key_file" ]; then
    (>&2 echo "warning: '$entity' is configured to use a security key, but a "\
"private key file for it also exists at $entity_key_file - the security key will be "\
"used. that file is a copy of a key meant to never leave the token, so "\
"consider removing it.")
  fi
  if [ -f "$entity_key_file" ] && [ "$entity_use_security_key" != true ]; then
    log_detailed "create_csr: entity key file '${entity_key_file}' was found. using it to create the csr."
    openssl_command="openssl req \
      -config $use_openssl_config_file \
      -sha256 \
      -new \
      -key $entity_key_file \
      -nodes \
      -out $entity_csr_file "
  else
    # the key file is not present in the file system
    log_detailed "create_csr: entity key file '${entity_key_file}' was not found in the file system."

    # if entity key is configured to reside in the yubikey, use it to sign the
    # certificate signature request
    # TODO: validate that the key within the yubikey is related to the entity at hand
    if [ $entity_use_security_key = true ]; then
      log_detailed "create_csr: signing with the security key configured for '$entity'"
      log_detailed "create_csr: entity key file is stored in a security key."
      local pkcs11_module_setting
      pkcs11_module_setting=$(signing_pkcs11_module_setting "$entity")
      resolve_pkcs11_library "${pkcs11_module_setting}"
      # if not already connected, prompt and wait for the relevant security key
      # to be inserted
      # local on its own line: on the same line it would mask wait_for's exit
      # status, and a timeout would run on with an empty reader number.
      local security_key_opensc_reader_slot_number
      security_key_opensc_reader_slot_number=$(security_key_wait_for "$entity") || exit $?
      local sign_by_entity_pkcs11_id=$(eval echo \${${entity}_pkcs11_id})
      # check if entity key is protected by pin
      entity_pin=$(get_yubikey_pin_parameter $entity)
      # pin-source hands openssl a file to read the PIN from; pin-value would
      # put the PIN itself on the command line, where ps can read it.
      local entity_pin_file=$(get_yubikey_pin_file_parameter $entity)
      local pin_uri_fragment=""
      [ -n "$entity_pin_file" ] && pin_uri_fragment=";pin-source=file:${entity_pin_file}"
      local pkcs11_keyfile="pkcs11:id=%${sign_by_entity_pkcs11_id};type=private${pin_uri_fragment}"
      # Set PKCS11_MODULE_PATH so the engine loads a PKCS#11 module that
      # shows the key before its slot holds a certificate, rather than
      # libp11's default.
      export PKCS11_MODULE_PATH="${!pkcs11_module_setting}"
      warn_yubikey_touch_expected $entity
      openssl_command="openssl req \
        -config $use_openssl_config_file \
        -sha256 \
        -new \
        -nodes \
        -engine pkcs11 \
        -keyform engine \
        -key \"${pkcs11_keyfile}\" \
        -out $entity_csr_file"
    else
      # the entity key file doesn't exist and it has not been configured to
      # reside within yubikey
      error "create_csr: unable to find the '${entity}' key file "\
"'${entity_key_file}' and key is not configured to be stored in security "\
"key device. check the configuration." 1
    fi
  fi
  log_verbose "${openssl_command}"
  run_openssl_command "${openssl_command}" "$entity_pin" || \
    openssl_command_error "create_csr: error while running the openssl command."

  log_detailed "create_csr: finish (entity='${entity}', use_openssl_config_file='${use_openssl_config_file}', force='${force}')"
}

create_csr_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
