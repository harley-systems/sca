################################################################################
# generate certificate revocation list (CRL) for a certificate authority
#
# parameters
#   entity
#       the entity for which to generate the CRL
#       allowed values are 'ca' and 'subca'
#
create_crl() {
  local OPTS
  OPTS=$(getopt -o h --long help -n 'create crl' -- "$@") || error "failed parsing options. use sca create crl -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        create_crl_help
        return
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

  log_detailed "create_crl: start (entity='${entity}')"

  if [ "$entity" != "ca" ] && [ "$entity" != "subca" ]; then
    error "create_crl: invalid entity '${entity}'. allowed values are 'ca' and 'subca'." 1
  fi

  export OPENSSL_CONF="${sca_conf_folder}${entity}.ini"
  local entity_key_file=$(eval echo \$${entity}_key_file)
  local entity_use_security_key=$(eval echo \$${entity}_use_security_key)
  local entity_crl_file=$(eval echo \$${entity}_crl_file)
  local entity_crl_serial_file=$(eval echo \$${entity}_crl_serial_file)
  local openssl_command=""
  local entity_pin=""

  # initialize CRL serial if needed
  if [ ! -f "$entity_crl_serial_file" ] || [ ! -s "$entity_crl_serial_file" ]; then
    mkdir -p "$(dirname "$entity_crl_serial_file")"
    echo "01" > "$entity_crl_serial_file"
    log_detailed "create_crl: initialized CRL serial file $entity_crl_serial_file"
  fi

  # check if the entity_key_file exists in the filesystem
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
    log_detailed "create_crl: signing with the key file $entity_key_file"
    # use filesystem key to generate CRL
    openssl_command="openssl ca \
      -name $entity \
      -gencrl \
      -out $entity_crl_file \
      -keyfile $entity_key_file"
  else
    # check if the entity is configured to use a hardware security key
    if [ $entity_use_security_key = true ]; then
      log_detailed "create_crl: signing with the security key configured for '$entity'"
      local pkcs11_module_setting
      pkcs11_module_setting=$(signing_pkcs11_module_setting "$entity")
      resolve_pkcs11_library "${pkcs11_module_setting}"
      local entity_security_key_type=$(eval echo \$${entity}_security_key_type)
      local entity_pkcs11_id=$(eval echo \${${entity}_pkcs11_id})
      # local on its own line: on the same line it would mask wait_for's exit
      # status, and a timeout would run on with an empty reader number.
      local security_key_opensc_reader_slot_number
      security_key_opensc_reader_slot_number=$(security_key_wait_for "$entity") || exit $?
      readarray slot_map < <( p11tool --list-tokens | grep -oP "(?<=URL: ).*" )
      log_detailed "create_crl: slot_map retrieved. there are ${#slot_map[@]} items."
      log_detailed "create_crl: opensc reader slot number '${security_key_opensc_reader_slot_number}' mapped to pkcs11 id is '${slot_map[${security_key_opensc_reader_slot_number}]::-1}'."
      local mapped_slot_id="${slot_map[${security_key_opensc_reader_slot_number}]::-1}"
      local entity_pin=$(get_yubikey_pin_parameter $entity)
      # pin-source hands openssl a file to read the PIN from; pin-value would
      # put the PIN itself on the command line, where ps can read it.
      local entity_pin_file=$(get_yubikey_pin_file_parameter $entity)
      local pin_uri_fragment=""
      [ -n "$entity_pin_file" ] && pin_uri_fragment=";pin-source=file:${entity_pin_file}"
      local pkcs11_keyfile="pkcs11:id=%${entity_pkcs11_id};type=private${pin_uri_fragment}"
      export PKCS11_MODULE_PATH="${!pkcs11_module_setting}"
      warn_yubikey_touch_expected $entity
      openssl_command="openssl ca \
        -name $entity \
        -gencrl \
        -out $entity_crl_file \
        -engine pkcs11 \
        -keyform engine \
        -keyfile \"${pkcs11_keyfile}\""
    else
      error "create_crl: Unable to find key file $entity_key_file for"\
" $entity entity" 1
    fi
  fi

  log_verbose "$openssl_command"
  run_openssl_command "$openssl_command" "$entity_pin" || \
    openssl_command_error "create_crl: error while running the openssl command."

  echo "CRL generated: $entity_crl_file"

  log_detailed "create_crl: finish (entity='${entity}')"
}

create_crl_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
