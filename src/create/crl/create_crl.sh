################################################################################
# generate certificate revocation list (CRL) for a certificate authority
#
# parameters
#   entity
#       the entity for which to generate the CRL
#       allowed values are 'ca' and 'subca'
#
# options
#   --device SERIAL
#     the security key the entity's key is on, in place of the one configured
#     in its security_key_id
#
create_crl() {
  local device=''
  local OPTS
  OPTS=$(getopt -o h --long help,device: -n 'create crl' -- "$@") || error "failed parsing options. use sca create crl -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        create_crl_help
        return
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

  log_detailed "create_crl: start (entity='${entity}', device='${device}')"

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

  # before anything is written, any key waited for or a pin asked
  check_signing_clock "create crl" "$entity"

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
      # the key --device names, else the one configured for the entity. this
      # stops before any pin is used when the key can't be chosen.
      local signing_key
      signing_key=$(security_key_signing_key "$entity" "$device") || exit $?
      local entity_pin=$(get_yubikey_pin_parameter $entity)
      # pin-source hands openssl a file to read the PIN from; pin-value would
      # put the PIN itself on the command line, where ps can read it.
      local entity_pin_file=$(get_yubikey_pin_file_parameter $entity)
      local pin_uri_fragment=""
      [ -n "$entity_pin_file" ] && pin_uri_fragment=";pin-source=file:${entity_pin_file}"
      local pkcs11_keyfile="${signing_key#*$'\t'}${pin_uri_fragment}"
      export PKCS11_MODULE_PATH="${signing_key%%$'\t'*}"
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
