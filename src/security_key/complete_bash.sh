_sca_security_key_complete() {
  local security_key_verb_index=$1
  local subcommand_index=$((security_key_verb_index+1))
  while [[ ${COMP_WORDS[$subcommand_index]} == -* ]]; do
    if [ $COMP_CWORD == $subcommand_index ]; then
      suggestions=($(compgen -W "-h --help" -- "$current_word"))
      return
    fi
    subcommand_index=$((subcommand_index+1))
  done
  if [ -z "${COMP_WORDS[$subcommand_index]}" ]; then
    suggestions=($(compgen -W "change_pin fido2_credentials fido2_git fido2_init fido2_login fido2_reset fido2_ssh get_crt id info init oath openpgp_change_pin openpgp_git openpgp_init openpgp_key openpgp_reset openpgp_ssh openpgp_unblock_pin otp_chalresp piv_ssh reset unblock_pin upload verify wait_for" -- "$current_word"))
  else
    case "${COMP_WORDS[$subcommand_index]}" in
      change_pin )
        _sca_security_key_change_pin_complete $subcommand_index
      ;;
      fido2_credentials )
        _sca_security_key_fido2_credentials_complete $subcommand_index
      ;;
      fido2_git )
        _sca_security_key_fido2_git_complete $subcommand_index
      ;;
      fido2_init )
        _sca_security_key_fido2_init_complete $subcommand_index
      ;;
      fido2_login )
        _sca_security_key_fido2_login_complete $subcommand_index
      ;;
      fido2_reset )
        _sca_security_key_fido2_reset_complete $subcommand_index
      ;;
      fido2_ssh )
        _sca_security_key_fido2_ssh_complete $subcommand_index
      ;;
      get_crt )
        _sca_security_key_get_crt_complete $subcommand_index
      ;;
      id )
        _sca_security_key_id_complete $subcommand_index
      ;;
      info )
        _sca_security_key_info_complete $subcommand_index
      ;;
      init )
        _sca_security_key_init_complete $subcommand_index
      ;;
      oath )
        _sca_security_key_oath_complete $subcommand_index
      ;;
      openpgp_change_pin )
        _sca_security_key_openpgp_change_pin_complete $subcommand_index
      ;;
      openpgp_git )
        _sca_security_key_openpgp_git_complete $subcommand_index
      ;;
      openpgp_init )
        _sca_security_key_openpgp_init_complete $subcommand_index
      ;;
      openpgp_key )
        _sca_security_key_openpgp_key_complete $subcommand_index
      ;;
      openpgp_reset )
        _sca_security_key_openpgp_reset_complete $subcommand_index
      ;;
      openpgp_ssh )
        _sca_security_key_openpgp_ssh_complete $subcommand_index
      ;;
      openpgp_unblock_pin )
        _sca_security_key_openpgp_unblock_pin_complete $subcommand_index
      ;;
      otp_chalresp )
        _sca_security_key_otp_chalresp_complete $subcommand_index
      ;;
      piv_ssh )
        _sca_security_key_piv_ssh_complete $subcommand_index
      ;;
      reset )
        _sca_security_key_reset_complete $subcommand_index
      ;;
      unblock_pin )
        _sca_security_key_unblock_pin_complete $subcommand_index
      ;;
      upload )
        _sca_security_key_upload_complete $subcommand_index
      ;;
      verify )
        _sca_security_key_verify_complete $subcommand_index
      ;;
      wait_for )
        _sca_security_key_wait_for_complete $subcommand_index
      ;;
      *)
        suggestions=($(compgen -W "change_pin fido2_credentials fido2_git fido2_init fido2_login fido2_reset fido2_ssh get_crt id info init oath openpgp_change_pin openpgp_git openpgp_init openpgp_key openpgp_reset openpgp_ssh openpgp_unblock_pin otp_chalresp piv_ssh reset unblock_pin upload verify wait_for" -- "$current_word"))
      ;;
    esac
  fi
}
_sca_security_key_change_pin_complete() {
  local change_pin_index=$1
  local entity_index=$((change_pin_index+1))
  while [[ ${COMP_WORDS[$entity_index]} == -* ]]; do
    if [ $COMP_CWORD == $entity_index ]; then
      suggestions=($(compgen -W "-h --help --device --new-pin-file --no-pin-file" -- "$current_word"))
      return
    fi
    case "${COMP_WORDS[$entity_index]}" in
      --device )
        if [ $((entity_index+1)) == $COMP_CWORD ]; then
          _sca_security_key_device_complete
          return
        fi
        entity_index=$((entity_index+1))
      ;;
      --new-pin-file )
        if [ $((entity_index+1)) == $COMP_CWORD ]; then
          suggestions=($(compgen -f -- "$current_word"))
          return
        fi
        entity_index=$((entity_index+1))
      ;;
    esac
    entity_index=$((entity_index+1))
  done
  if [ $COMP_CWORD == $entity_index ]; then
    suggestions=($(compgen -W "ca subca host service user" -- "$current_word"))
  fi
}
_sca_security_key_fido2_credentials_complete() {
  local fido2_credentials_index=$1
  local mode_index=$((fido2_credentials_index+1))
  if [ $COMP_CWORD == $mode_index ]; then
    suggestions=($(compgen -W "-h --help list delete" -- "$current_word"))
    return
  fi
  local mode=${COMP_WORDS[$mode_index]}
  local previous_word=${COMP_WORDS[$((COMP_CWORD-1))]}
  case "$previous_word" in
    --device )
      _sca_security_key_device_complete
    ;;
    --pin-file )
      suggestions=($(compgen -f -- "$current_word"))
    ;;
    * )
      case "$mode" in
        list )
          suggestions=($(compgen -W "-h --help --device --pin-file" -- "$current_word"))
        ;;
        delete )
          suggestions=($(compgen -W "-h --help --device --pin-file -f --force" -- "$current_word"))
        ;;
      esac
    ;;
  esac
}
_sca_security_key_fido2_git_complete() {
  local fido2_git_index=$1
  local mode_index=$((fido2_git_index+1))
  if [ $COMP_CWORD == $mode_index ]; then
    suggestions=($(compgen -W "-h --help setup public_key" -- "$current_word"))
    return
  fi
  local mode=${COMP_WORDS[$mode_index]}
  local previous_word=${COMP_WORDS[$((COMP_CWORD-1))]}
  case "$mode" in
    setup )
      case "$previous_word" in
        --key )
          suggestions=($(compgen -f -- "$current_word"))
        ;;
        --email )
          :
        ;;
        * )
          suggestions=($(compgen -W "-h --help --key --email --local --no-tags -n --dry-run" -- "$current_word"))
        ;;
      esac
    ;;
    public_key )
      case "$previous_word" in
        --key|-o|--output )
          suggestions=($(compgen -f -- "$current_word"))
        ;;
        * )
          suggestions=($(compgen -W "-h --help --key -o --output" -- "$current_word"))
        ;;
      esac
    ;;
  esac
}
_sca_security_key_fido2_init_complete() {
  local previous_word=${COMP_WORDS[$((COMP_CWORD-1))]}
  case "$previous_word" in
    --device )
      _sca_security_key_device_complete
    ;;
    --new-pin-file|--current-pin-file )
      suggestions=($(compgen -f -- "$current_word"))
    ;;
    * )
      suggestions=($(compgen -W "-h --help --device --change --new-pin-file --current-pin-file" -- "$current_word"))
    ;;
  esac
}
_sca_security_key_fido2_login_complete() {
  local fido2_login_index=$1
  local mode_index=$((fido2_login_index+1))
  if [ $COMP_CWORD == $mode_index ]; then
    suggestions=($(compgen -W "-h --help register status enable disable" -- "$current_word"))
    return
  fi
  local mode=${COMP_WORDS[$mode_index]}
  case "$mode" in
    register )
      suggestions=($(compgen -W "-h --help --backup --pin" -- "$current_word"))
    ;;
    status )
      suggestions=($(compgen -W "-h --help" -- "$current_word"))
    ;;
    enable|disable )
      suggestions=($(compgen -W "-h --help -f --force sudo" -- "$current_word"))
    ;;
  esac
}
_sca_security_key_fido2_reset_complete() {
  local previous_word=${COMP_WORDS[$((COMP_CWORD-1))]}
  case "$previous_word" in
    --device )
      _sca_security_key_device_complete
    ;;
    * )
      suggestions=($(compgen -W "-h --help -y --yes --device" -- "$current_word"))
    ;;
  esac
}
_sca_security_key_fido2_ssh_complete() {
  local fido2_ssh_index=$1
  local mode_index=$((fido2_ssh_index+1))
  if [ $COMP_CWORD == $mode_index ]; then
    suggestions=($(compgen -W "-h --help create restore" -- "$current_word"))
    return
  fi
  local mode=${COMP_WORDS[$mode_index]}
  local previous_word=${COMP_WORDS[$((COMP_CWORD-1))]}
  case "$mode" in
    create )
      case "$previous_word" in
        --output )
          suggestions=($(compgen -f -- "$current_word"))
        ;;
        --application|--comment )
          :
        ;;
        * )
          suggestions=($(compgen -W "-h --help --non-resident --no-verify --application --comment --output" -- "$current_word"))
        ;;
      esac
    ;;
    restore )
      case "$previous_word" in
        --output-dir )
          suggestions=($(compgen -d -- "$current_word"))
        ;;
        * )
          suggestions=($(compgen -W "-h --help --output-dir" -- "$current_word"))
        ;;
      esac
    ;;
  esac
}
_sca_security_key_get_crt_complete() {
  local get_crt_index=$1
  local entity_index=$((get_crt_index+1))
  while [[ ${COMP_WORDS[$entity_index]} == -* ]]; do
    if [ $COMP_CWORD == $entity_index ]; then
      suggestions=($(compgen -W "-h --help --device" -- "$current_word"))
      return
    fi
    if [ "${COMP_WORDS[$entity_index]}" == --device ]; then
      if [ $((entity_index+1)) == $COMP_CWORD ]; then
        _sca_security_key_device_complete
        return
      fi
      entity_index=$((entity_index+1))
    fi
    entity_index=$((entity_index+1))
  done
  if [ -z "${COMP_WORDS[$entity_index]}" ]; then
    suggestions=($(compgen -W "ca subca host service user" -- "$current_word"))
  else
    case  "${COMP_WORDS[$entity_index]}" in
      ca|subca|host|service|user)
        :
        ;;
      *)
        suggestions=($(compgen -W "ca subca host service user" -- "$current_word"))
        ;;
    esac
  fi
}
_sca_security_key_id_complete() {
  local id_index=$1
  local entity_index=$((id_index+1))
  local type=''
  while [[ ${COMP_WORDS[$entity_index]} == -* ]]; do
    if [ $COMP_CWORD == $entity_index ]; then
      suggestions=($(compgen -W "-h -t --help --security-key-type --device" -- "$current_word"))
      return
    fi
    if [ "${COMP_WORDS[$entity_index]}" == --device ]; then
      if [ $((entity_index+1)) == $COMP_CWORD ]; then
        _sca_security_key_device_complete
        return
      fi
      entity_index=$((entity_index+1))
    fi
    if [ ${COMP_WORDS[$entity_index]} == --security-key-type ] || [ ${COMP_WORDS[$entity_index]} == -t ]; then
      if [  $((entity_index+1)) == $COMP_CWORD ]; then
        suggestions=($(compgen -W "yubikey pkcs11" -- "$current_word"))
        return
      else
        if [ $((entity_index+1)) -lt ${#COMP_WORDS[@]} ]; then
          type=${COMP_WORDS[$((entity_index+1))]}
          entity_index=$((entity_index+1))
        fi
      fi
    fi
    entity_index=$((entity_index+1))
  done
  if [ -z "${COMP_WORDS[$entity_index]}" ]; then
    suggestions=($(compgen -W "ca subca host service user" -- "$current_word"))
  else
    case  "${COMP_WORDS[$entity_index]}" in
      ca|subca|host|service|user)
        :
        ;;
      *)
        suggestions=($(compgen -W "ca subca host service user" -- "$current_word"))
        ;;
    esac
  fi
}
_sca_security_key_info_complete() {
  local info_index=$1
  local option_index=$((info_index+1))
  while [ $option_index -lt $COMP_CWORD ]; do
    if [ "${COMP_WORDS[$option_index]}" == --device ]; then
      if [ $((option_index+1)) == $COMP_CWORD ]; then
        _sca_security_key_device_complete
        return
      fi
      option_index=$((option_index+1))
    fi
    option_index=$((option_index+1))
  done
  if [ $COMP_CWORD == $option_index ]; then
    suggestions=($(compgen -W "-h --help --device" -- "$current_word"))
  fi
}
_sca_security_key_init_complete() {
  local init_index=$1
  local entity_index=$((init_index+1))
  while [[ ${COMP_WORDS[$entity_index]} == -* ]]; do
    if [ $COMP_CWORD == $entity_index ]; then
      suggestions=($(compgen -W "-h -r -b --help --roll-keys --backup --device" -- "$current_word"))
      return
    fi
    if [ "${COMP_WORDS[$entity_index]}" == --device ]; then
      if [ $((entity_index+1)) == $COMP_CWORD ]; then
        _sca_security_key_device_complete
        return
      fi
      entity_index=$((entity_index+1))
    fi
    entity_index=$((entity_index+1))
  done
  if [ -z "${COMP_WORDS[$entity_index]}" ]; then
    suggestions=($(compgen -W "ca subca host service user" -- "$current_word"))
  else
    case  "${COMP_WORDS[$entity_index]}" in
      ca|subca|host|service|user)
        :
        ;;
      *)
        suggestions=($(compgen -W "ca subca host service user" -- "$current_word"))
        ;;
    esac
  fi
}
_sca_security_key_openpgp_git_complete() {
  local openpgp_git_index=$1
  local mode_index=$((openpgp_git_index+1))
  if [ $COMP_CWORD == $mode_index ]; then
    suggestions=($(compgen -W "-h --help setup public_key" -- "$current_word"))
    return
  fi
  local mode=${COMP_WORDS[$mode_index]}
  local previous_word=${COMP_WORDS[$((COMP_CWORD-1))]}
  case "$mode" in
    setup )
      suggestions=($(compgen -W "-h --help --local --no-tags -n --dry-run" -- "$current_word"))
    ;;
    public_key )
      case "$previous_word" in
        -o|--output )
          suggestions=($(compgen -f -- "$current_word"))
        ;;
        * )
          suggestions=($(compgen -W "-h --help -o --output" -- "$current_word"))
        ;;
      esac
    ;;
  esac
}
_sca_security_key_openpgp_init_complete() {
  local previous_word=${COMP_WORDS[$((COMP_CWORD-1))]}
  case "$previous_word" in
    --device )
      _sca_security_key_device_complete
    ;;
    --retries )
      suggestions=()
    ;;
    --user-pin-file|--admin-pin-file|--reset-code-file|--current-admin-pin-file )
      suggestions=($(compgen -f -- "$current_word"))
    ;;
    * )
      suggestions=($(compgen -W "-h --help --device --retries --roll --reset-code --user-pin-file --admin-pin-file --reset-code-file --current-admin-pin-file" -- "$current_word"))
    ;;
  esac
}
_sca_security_key_openpgp_reset_complete() {
  local previous_word=${COMP_WORDS[$((COMP_CWORD-1))]}
  case "$previous_word" in
    --device )
      _sca_security_key_device_complete
    ;;
    * )
      suggestions=($(compgen -W "-h --help -y --yes --device" -- "$current_word"))
    ;;
  esac
}
_sca_security_key_openpgp_change_pin_complete() {
  local previous_word=${COMP_WORDS[$((COMP_CWORD-1))]}
  case "$previous_word" in
    --device )
      _sca_security_key_device_complete
    ;;
    --current-pin-file|--new-pin-file )
      suggestions=($(compgen -f -- "$current_word"))
    ;;
    * )
      suggestions=($(compgen -W "-h --help --device --admin --reset-code --current-pin-file --new-pin-file" -- "$current_word"))
    ;;
  esac
}
_sca_security_key_openpgp_unblock_pin_complete() {
  local previous_word=${COMP_WORDS[$((COMP_CWORD-1))]}
  case "$previous_word" in
    --device )
      _sca_security_key_device_complete
    ;;
    --reset-code-file|--admin-pin-file|--user-pin-file )
      suggestions=($(compgen -f -- "$current_word"))
    ;;
    * )
      suggestions=($(compgen -W "-h --help -y --yes --device --reset-code --reset-code-file --admin-pin-file --user-pin-file" -- "$current_word"))
    ;;
  esac
}
_sca_security_key_openpgp_key_complete() {
  local openpgp_key_index=$1
  local mode_index=$((openpgp_key_index+1))
  if [ $COMP_CWORD == $mode_index ]; then
    suggestions=($(compgen -W "-h --help create to_card use_card touch extend rotate revoke" -- "$current_word"))
    return
  fi
  local mode=${COMP_WORDS[$mode_index]}
  local previous_word=${COMP_WORDS[$((COMP_CWORD-1))]}
  case "$previous_word" in
    --passphrase-file|--admin-pin-file )
      suggestions=($(compgen -f -- "$current_word"))
      return
    ;;
    --backup-dir )
      suggestions=($(compgen -d -- "$current_word"))
      return
    ;;
  esac
  case "$mode" in
    create )
      case "$previous_word" in
        --algo )
          suggestions=($(compgen -W "ed25519 rsa4096" -- "$current_word"))
        ;;
        --name|--email|--expire )
          suggestions=()
        ;;
        * )
          suggestions=($(compgen -W "-h --help --name --email --algo --expire --backup-dir --passphrase-file" -- "$current_word"))
        ;;
      esac
    ;;
    to_card )
      case "$previous_word" in
        --device|--fingerprint )
          suggestions=()
        ;;
        * )
          suggestions=($(compgen -W "-h --help --device --fingerprint --backup-dir --force --no-backup-check --from-backup --passphrase-file --admin-pin-file" -- "$current_word"))
        ;;
      esac
    ;;
    use_card )
      case "$previous_word" in
        --device )
          suggestions=()
        ;;
        --import )
          suggestions=($(compgen -f -- "$current_word"))
        ;;
        * )
          suggestions=($(compgen -W "-h --help --device --import --fetch" -- "$current_word"))
        ;;
      esac
    ;;
    touch )
      case "$previous_word" in
        --device )
          suggestions=()
        ;;
        sig|dec|aut|att|all )
          suggestions=($(compgen -W "on off cached" -- "$current_word"))
        ;;
        * )
          suggestions=($(compgen -W "-h --help --device --admin-pin-file --show sig dec aut att all" -- "$current_word"))
        ;;
      esac
    ;;
    extend )
      case "$previous_word" in
        --fingerprint|--expire )
          suggestions=()
        ;;
        * )
          suggestions=($(compgen -W "-h --help --fingerprint --expire --backup-dir --passphrase-file --show" -- "$current_word"))
        ;;
      esac
    ;;
    rotate )
      case "$previous_word" in
        --reason )
          suggestions=($(compgen -W "compromised superseded" -- "$current_word"))
        ;;
        --algo )
          suggestions=($(compgen -W "ed25519 rsa4096" -- "$current_word"))
        ;;
        --fingerprint|--expire )
          suggestions=()
        ;;
        * )
          suggestions=($(compgen -W "-h --help --fingerprint --reason --algo --expire --backup-dir --passphrase-file --yes" -- "$current_word"))
        ;;
      esac
    ;;
    revoke )
      case "$previous_word" in
        --fingerprint )
          suggestions=()
        ;;
        --revocation-file|--output )
          suggestions=($(compgen -f -- "$current_word"))
        ;;
        * )
          suggestions=($(compgen -W "-h --help --fingerprint --backup-dir --revocation-file --output --yes" -- "$current_word"))
        ;;
      esac
    ;;
  esac
}
_sca_security_key_openpgp_ssh_complete() {
  local openpgp_ssh_index=$1
  local mode_index=$((openpgp_ssh_index+1))
  if [ $COMP_CWORD == $mode_index ]; then
    suggestions=($(compgen -W "-h --help setup public_key" -- "$current_word"))
    return
  fi
  local mode=${COMP_WORDS[$mode_index]}
  local previous_word=${COMP_WORDS[$((COMP_CWORD-1))]}
  case "$mode" in
    setup )
      case "$previous_word" in
        --shell-rc )
          suggestions=($(compgen -f -- "$current_word"))
        ;;
        * )
          suggestions=($(compgen -W "-h --help -n --dry-run --shell-rc" -- "$current_word"))
        ;;
      esac
    ;;
    public_key )
      case "$previous_word" in
        -o|--output )
          suggestions=($(compgen -f -- "$current_word"))
        ;;
        * )
          suggestions=($(compgen -W "-h --help -o --output" -- "$current_word"))
        ;;
      esac
    ;;
  esac
}
_sca_security_key_oath_complete() {
  local oath_index=$1
  local mode_index=$((oath_index+1))
  if [ $COMP_CWORD == $mode_index ]; then
    suggestions=($(compgen -W "-h --help add list code delete" -- "$current_word"))
    return
  fi
  local mode=${COMP_WORDS[$mode_index]}
  local previous_word=${COMP_WORDS[$((COMP_CWORD-1))]}
  case "$previous_word" in
    --device|--backup-device )
      _sca_security_key_device_complete
      return
    ;;
    --secret-file )
      suggestions=($(compgen -f -- "$current_word"))
      return
    ;;
    --issuer )
      return
    ;;
  esac
  case "$mode" in
    add )
      suggestions=($(compgen -W "-h --help --device --backup-device --issuer --touch --secret-file -f --force" -- "$current_word"))
    ;;
    list|code )
      suggestions=($(compgen -W "-h --help --device" -- "$current_word"))
    ;;
    delete )
      suggestions=($(compgen -W "-h --help --device -f --force" -- "$current_word"))
    ;;
  esac
}
_sca_security_key_otp_chalresp_complete() {
  local otp_chalresp_index=$1
  local mode_index=$((otp_chalresp_index+1))
  if [ $COMP_CWORD == $mode_index ]; then
    suggestions=($(compgen -W "-h --help setup backup test" -- "$current_word"))
    return
  fi
  local mode=${COMP_WORDS[$mode_index]}
  local previous_word=${COMP_WORDS[$((COMP_CWORD-1))]}
  case "$previous_word" in
    --device )
      _sca_security_key_device_complete
      return
    ;;
    --secret-file )
      suggestions=($(compgen -f -- "$current_word"))
      return
    ;;
  esac
  case "$mode" in
    setup|backup )
      suggestions=($(compgen -W "-h --help --device --touch --secret-file -f --force" -- "$current_word"))
    ;;
    test )
      suggestions=($(compgen -W "-h --help --device" -- "$current_word"))
    ;;
  esac
}
_sca_security_key_piv_ssh_complete() {
  local piv_ssh_index=$1
  local mode_index=$((piv_ssh_index+1))
  if [ $COMP_CWORD == $mode_index ]; then
    suggestions=($(compgen -W "-h --help setup public_key" -- "$current_word"))
    return
  fi
  local mode=${COMP_WORDS[$mode_index]}
  local previous_word=${COMP_WORDS[$((COMP_CWORD-1))]}
  case "$previous_word" in
    --device )
      _sca_security_key_device_complete
      return
    ;;
    -o|--output )
      [ "$mode" = public_key ] && suggestions=($(compgen -f -- "$current_word"))
      return
    ;;
  esac
  local options
  case "$mode" in
    setup )
      options="-h --help --device --agent -n --dry-run"
    ;;
    public_key )
      options="-h --help --device -o --output"
    ;;
    * )
      return
    ;;
  esac
  if [[ "$current_word" == -* ]]; then
    suggestions=($(compgen -W "$options" -- "$current_word"))
  else
    suggestions=($(compgen -W "$options ca subca user host service" -- "$current_word"))
  fi
}
_sca_security_key_reset_complete() {
  local reset_index=$1
  local entity_index=$((reset_index+1))
  while [[ ${COMP_WORDS[$entity_index]} == -* ]]; do
    if [ $COMP_CWORD == $entity_index ]; then
      suggestions=($(compgen -W "-h -y --help --yes --device" -- "$current_word"))
      return
    fi
    if [ "${COMP_WORDS[$entity_index]}" == --device ]; then
      if [ $((entity_index+1)) == $COMP_CWORD ]; then
        _sca_security_key_device_complete
        return
      fi
      entity_index=$((entity_index+1))
    fi
    entity_index=$((entity_index+1))
  done
  if [ -z "${COMP_WORDS[$entity_index]}" ]; then
    suggestions=($(compgen -W "ca subca host service user" -- "$current_word"))
  else
    case  "${COMP_WORDS[$entity_index]}" in
      ca|subca|host|service|user)
        :
        ;;
      *)
        suggestions=($(compgen -W "ca subca host service user" -- "$current_word"))
        ;;
    esac
  fi
}
_sca_security_key_unblock_pin_complete() {
  local unblock_pin_index=$1
  local entity_index=$((unblock_pin_index+1))
  while [[ ${COMP_WORDS[$entity_index]} == -* ]]; do
    if [ $COMP_CWORD == $entity_index ]; then
      suggestions=($(compgen -W "-h -k --help --keep-pin --device" -- "$current_word"))
      return
    fi
    if [ "${COMP_WORDS[$entity_index]}" == --device ]; then
      if [ $((entity_index+1)) == $COMP_CWORD ]; then
        _sca_security_key_device_complete
        return
      fi
      entity_index=$((entity_index+1))
    fi
    entity_index=$((entity_index+1))
  done
  if [ -z "${COMP_WORDS[$entity_index]}" ]; then
    suggestions=($(compgen -W "ca subca host service user" -- "$current_word"))
  else
    case  "${COMP_WORDS[$entity_index]}" in
      ca|subca|host|service|user)
        :
        ;;
      *)
        suggestions=($(compgen -W "ca subca host service user" -- "$current_word"))
        ;;
    esac
  fi
}
_sca_security_key_upload_complete() {
  local upload_index=$1
  local entity_index=$((upload_index+1))
  while [[ ${COMP_WORDS[$entity_index]} == -* ]]; do
    if [ $COMP_CWORD == $entity_index ]; then
      suggestions=($(compgen -W "-h -f --help --force --device" -- "$current_word"))
      return
    fi
    if [ "${COMP_WORDS[$entity_index]}" == --device ]; then
      if [ $((entity_index+1)) == $COMP_CWORD ]; then
        _sca_security_key_device_complete
        return
      fi
      entity_index=$((entity_index+1))
    fi
    entity_index=$((entity_index+1))
  done
  local document_index=$((entity_index+1))
  if [ -z "${COMP_WORDS[$entity_index]}" ]; then
    suggestions=($(compgen -W "ca subca host service user" -- "$current_word"))
  else
    case  "${COMP_WORDS[$entity_index]}" in
      ca|subca|host|service|user )
        if [ $document_index == $COMP_CWORD ]; then
          suggestions=($(compgen -W "crt key" -- "$current_word"))
        fi
        ;;
      *)
        suggestions=($(compgen -W "ca subca host service user" -- "$current_word"))
        ;;
    esac
  fi
}
_sca_security_key_verify_complete() {
  local verify_index=$1
  local entity_index=$((verify_index+1))
  while [[ ${COMP_WORDS[$entity_index]} == -* ]]; do
    if [ $COMP_CWORD == $entity_index ]; then
      suggestions=($(compgen -W "-h --help --device" -- "$current_word"))
      return
    fi
    if [ "${COMP_WORDS[$entity_index]}" == --device ]; then
      if [ $((entity_index+1)) == $COMP_CWORD ]; then
        _sca_security_key_device_complete
        return
      fi
      entity_index=$((entity_index+1))
    fi
    entity_index=$((entity_index+1))
  done
  if [ -z "${COMP_WORDS[$entity_index]}" ]; then
    suggestions=($(compgen -W "ca subca host service user" -- "$current_word"))
  else
    case  "${COMP_WORDS[$entity_index]}" in
      ca|subca|host|service|user)
        :
        ;;
      *)
        suggestions=($(compgen -W "ca subca host service user" -- "$current_word"))
        ;;
    esac
  fi
}
_sca_security_key_wait_for_complete() {
  local wait_for_index=$1
  local entity_index=$((wait_for_index+1))
  while [[ ${COMP_WORDS[$entity_index]} == -* ]]; do
    if [ $COMP_CWORD == $entity_index ]; then
      suggestions=($(compgen -W "-h --help --device --timeout" -- "$current_word"))
      return
    fi
    if [ "${COMP_WORDS[$entity_index]}" == --device ]; then
      if [ $((entity_index+1)) == $COMP_CWORD ]; then
        _sca_security_key_device_complete
        return
      fi
      entity_index=$((entity_index+1))
    elif [ "${COMP_WORDS[$entity_index]}" == --timeout ]; then
      # the value is a number of seconds: nothing to suggest, just skip it
      [ $((entity_index+1)) == $COMP_CWORD ] && return
      entity_index=$((entity_index+1))
    fi
    entity_index=$((entity_index+1))
  done
  if [ -z "${COMP_WORDS[$entity_index]}" ]; then
    suggestions=($(compgen -W "ca subca host service user" -- "$current_word"))
  else
    case  "${COMP_WORDS[$entity_index]}" in
      ca|subca|host|service|user)
        :
        ;;
      *)
        suggestions=($(compgen -W "ca subca host service user" -- "$current_word"))
        ;;
    esac
  fi
}
# the serials of the attached yubikeys, for the value of --device
_sca_security_key_device_complete() {
  suggestions=($(compgen -W "$(ykman list --serials 2>/dev/null)" -- "$current_word"))
}
