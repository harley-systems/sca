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
#   device
#     the serial of the security key the sign_by_entity's key is on, in place
#     of the one configured for it. it signs the regenerated crl too.
#     optional. specified under option --device .
#
revoke() {

  # read the options
  local sign_by_entity
  local device=''
  local OPTS
  OPTS=$(getopt -o hs: --long help,sign-by:,device: -n 'revoke' -- "$@") || error "failed parsing options. use sca revoke -h for help." 1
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

  # read the parameters
  local entity=$1

  if [ -z "$entity" ]; then
    error "revoke: entity argument is required. use sca revoke -h for help." 1
  fi

  if [ -z "$sign_by_entity" ]; then
    [[ $entity == subca ]] && sign_by_entity=ca || sign_by_entity=subca
  fi
  log_detailed "revoke: start (entity=${entity}, sign_by_entity=${sign_by_entity}, device=${device})"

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
  # before any key is waited for or a pin asked
  check_signing_clock "revoke" "$sign_by_entity"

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
      # the key --device names, else the one configured for the signer. this
      # stops before any pin is used when the key can't be chosen.
      local signing_key
      signing_key=$(security_key_signing_key "$sign_by_entity" "$device") || exit $?
      local entity_pin=$(get_yubikey_pin_parameter $sign_by_entity)
      # pin-source hands openssl a file to read the PIN from; pin-value would
      # put the PIN itself on the command line, where ps can read it.
      local entity_pin_file=$(get_yubikey_pin_file_parameter $sign_by_entity)
      local pin_uri_fragment=""
      [ -n "$entity_pin_file" ] && pin_uri_fragment=";pin-source=file:${entity_pin_file}"
      local pkcs11_keyfile="${signing_key#*$'\t'}${pin_uri_fragment}"
      export PKCS11_MODULE_PATH="${signing_key%%$'\t'*}"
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
  # on the same key as the revocation, rather than choosing one again
  local device_option=()
  [ -n "$device" ] && device_option=(--device "$device")
  create_crl "${device_option[@]}" $sign_by_entity

  log_detailed "revoke: finish (entity=${entity}, sign_by_entity=${sign_by_entity})"
}
revoke_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
