################################################################################
# revoke a certificate and regenerate the CRL
#
# parameters
#   entity
#     the entity whose certificate to revoke
#     allowed values are 'subca' 'host' 'service' 'user'
#   sign_by_entity
#     the entity that signed the certificate being revoked.
#     optional. specified under option -s or --sign-by .
#     if not set, default resolves to subca unless entity is 'subca'. in that
#     case the default value for sign_by_entity parameter is 'ca'.
#
revoke() {

  # read the options
  local sign_by_entity
  local OPTS
  OPTS=$(getopt -o hs: --long help,sign-by: -n 'revoke' -- "$@") || error "failed parsing options. use sca revoke -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        revoke_help
        return
        ;;
      -s | --sign-by)
        sign_by_entity=$2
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

  # read the parameters
  local entity=$1

  if [ -z "$entity" ]; then
    error "revoke: entity argument is required. use sca revoke -h for help." 1
  fi

  if [ -z "$sign_by_entity" ]; then
    [[ $entity == subca ]] && sign_by_entity=ca || sign_by_entity=subca
  fi
  log_detailed "revoke: start (entity=${entity}, sign_by_entity=${sign_by_entity})"

  export OPENSSL_CONF="${sca_conf_folder}${sign_by_entity}.ini"
  local sign_by_entity_key_file=$(eval echo \$${sign_by_entity}_key_file)
  local sign_by_entity_use_security_key=$(eval echo \$${sign_by_entity}_use_security_key)
  local entity_crt_file=$(eval echo \${${entity}_crt_file})
  local openssl_command=""
  local entity_pin=""

  # verify certificate file exists
  if [ ! -f "$entity_crt_file" ]; then
    error "revoke: certificate file ($entity_crt_file) for entity "\
"'$entity' not found." 1
  fi

  # check if the sign_by_entity_key_file exists in the filesystem
  # a configured security key wins over a key file. the file used to win
  # whenever it existed, which silently reduced use_security_key=true to a
  # no-op and signed with a copy of a key that is meant to be unexportable.
  if [ "$sign_by_entity_use_security_key" = true ] && [ -f "$sign_by_entity_key_file" ]; then
    (>&2 echo "warning: '$sign_by_entity' is configured to use a security key, but a "\
"private key file for it also exists at $sign_by_entity_key_file - the security key will be "\
"used. that file is a copy of a key meant to never leave the token, so "\
"consider removing it.")
  fi
  if [ -f "$sign_by_entity_key_file" ] && [ "$sign_by_entity_use_security_key" != true ]; then
    log_detailed "revoke: signing with the key file $sign_by_entity_key_file"
    openssl_command="openssl ca \
      -name $sign_by_entity \
      -revoke $entity_crt_file \
      -keyfile $sign_by_entity_key_file"
  else
    # check if the signing entity is configured to use a hardware security key
    if [ $sign_by_entity_use_security_key = true ]; then
      log_detailed "revoke: signing with the security key configured for '$sign_by_entity'"
      local pkcs11_module_setting
      pkcs11_module_setting=$(signing_pkcs11_module_setting "$sign_by_entity")
      require_pkcs11_library "${pkcs11_module_setting}"
      local sign_by_entity_security_key_type=$(eval echo \$${sign_by_entity}_security_key_type)
      local sign_by_entity_pkcs11_id=$(eval echo \${${sign_by_entity}_pkcs11_id})
      # local on its own line: on the same line it would mask wait_for's exit
      # status, and a timeout would run on with an empty reader number.
      local security_key_opensc_reader_slot_number
      security_key_opensc_reader_slot_number=$(security_key_wait_for "$sign_by_entity") || exit $?
      readarray slot_map < <( p11tool --list-tokens | grep -oP "(?<=URL: ).*" )
      log_detailed "revoke: slot_map retrieved. there are ${#slot_map[@]} items."
      log_detailed "revoke: opensc reader slot number '${security_key_opensc_reader_slot_number}' mapped to pkcs11 id is '${slot_map[${security_key_opensc_reader_slot_number}]::-1}'."
      local mapped_slot_id="${slot_map[${security_key_opensc_reader_slot_number}]::-1}"
      local entity_pin=$(get_yubikey_pin_parameter $sign_by_entity)
      # pin-source hands openssl a file to read the PIN from; pin-value would
      # put the PIN itself on the command line, where ps can read it.
      local entity_pin_file=$(get_yubikey_pin_file_parameter $sign_by_entity)
      local pin_uri_fragment=""
      [ -n "$entity_pin_file" ] && pin_uri_fragment=";pin-source=file:${entity_pin_file}"
      local pkcs11_keyfile="pkcs11:id=%${sign_by_entity_pkcs11_id};type=private${pin_uri_fragment}"
      export PKCS11_MODULE_PATH="${!pkcs11_module_setting}"
      warn_yubikey_touch_expected $sign_by_entity
      openssl_command="openssl ca \
        -name $sign_by_entity \
        -revoke $entity_crt_file \
        -engine pkcs11 \
        -keyform engine \
        -keyfile \"${pkcs11_keyfile}\""
    else
      error "revoke: Unable to find key file $sign_by_entity_key_file for"\
" $sign_by_entity entity" 1
    fi
  fi

  log_verbose "$openssl_command"
  run_openssl_command "$openssl_command" "$entity_pin" || \
    openssl_command_error "revoke: error while running the openssl revoke command."

  echo "Certificate revoked: $entity_crt_file"

  # regenerate the CRL
  echo "Regenerating CRL for $sign_by_entity..."
  create_crl $sign_by_entity

  log_detailed "revoke: finish (entity=${entity}, sign_by_entity=${sign_by_entity})"
}
revoke_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
