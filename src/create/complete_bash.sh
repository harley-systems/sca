_sca_create_complete() {
  local create_verb_index=$1
  local document_type_index=$((create_verb_index+1))

  while [[ ${COMP_WORDS[$document_type_index]} == -* ]]; do
    if [ $COMP_CWORD == $document_type_index ]; then
      suggestions=($(compgen -W "-h --help" -- "$current_word"))
      COMPREPLY=("${suggestions[@]}")
      return
    fi
    document_type_index=$((document_type_index+1))
  done

  if [ -z "${COMP_WORDS[$document_type_index]}" ]; then
    suggestions=($(compgen -W "key csr crt crl pub pub_ssh crt_pub_ssh ssh_crt" -- "$current_word"))
  else
    case "${COMP_WORDS[$document_type_index]}" in
      key)
        _sca_create_key_complete $document_type_index
        ;;
      csr)
        _sca_create_csr_complete $document_type_index
        ;;
      crt)
        _sca_create_crt_complete $document_type_index
        ;;
      crl)
        _sca_create_crl_complete $document_type_index
        ;;
      pub)
        _sca_create_pub_complete $document_type_index
        ;;
      pub_ssh)
        _sca_create_pub_ssh_complete $document_type_index
        ;;
      crt_pub_ssh)
        _sca_create_crt_pub_ssh_complete $document_type_index
        ;;
      ssh_crt)
        _sca_create_ssh_crt_complete $document_type_index
        ;;
      *)
        suggestions=($(compgen -W "key csr crt crl pub pub_ssh crt_pub_ssh ssh_crt" -- "$current_word"))
        ;;
    esac
  fi
}
_sca_create_crt_complete() {
  local crt_index=$1
  local entity_index=$((crt_index+1))

  while [[ ${COMP_WORDS[$entity_index]} == -* ]]; do
    if [ $COMP_CWORD == $entity_index ]; then
      suggestions=($(compgen -W "-h -f --help --force --device --days" -- "$current_word"))
      COMPREPLY=("${suggestions[@]}")
      return
    fi
    if [ "${COMP_WORDS[$entity_index]}" == "--device" ]; then
      entity_index=$((entity_index+1))
      if [ $COMP_CWORD == $entity_index ]; then
        _sca_security_key_device_complete
        COMPREPLY=("${suggestions[@]}")
        return
      fi
    fi
    # --days takes a number: nothing to complete, skip over it
    if [ "${COMP_WORDS[$entity_index]}" == "--days" ]; then
      entity_index=$((entity_index+1))
      if [ $COMP_CWORD == $entity_index ]; then
        return
      fi
    fi
    entity_index=$((entity_index+1))
  done

  local sign_by_index=$((entity_index+1))
  if [ -z "${COMP_WORDS[$entity_index]}" ]; then
    suggestions=($(compgen -W "ca subca host service user" -- "$current_word"))
  else
    case  "${COMP_WORDS[$entity_index]}" in
      ca|subca|host|service|user)
        if [ $COMP_CWORD == $sign_by_index ]; then
          suggestions=($(compgen -W "ca subca" -- "$current_word"))
        fi
        ;;
      *)
        suggestions=($(compgen -W "ca subca host service user" -- "$current_word"))
        ;;
    esac
  fi
}
_sca_create_crl_complete() {
  local crl_index=$1
  local entity_index=$((crl_index+1))

  while [[ ${COMP_WORDS[$entity_index]} == -* ]]; do
    if [ $COMP_CWORD == $entity_index ]; then
      suggestions=($(compgen -W "-h --help --device" -- "$current_word"))
      COMPREPLY=("${suggestions[@]}")
      return
    fi
    if [ "${COMP_WORDS[$entity_index]}" == "--device" ]; then
      entity_index=$((entity_index+1))
      if [ $COMP_CWORD == $entity_index ]; then
        _sca_security_key_device_complete
        COMPREPLY=("${suggestions[@]}")
        return
      fi
    fi
    entity_index=$((entity_index+1))
  done

  if [ -z "${COMP_WORDS[$entity_index]}" ]; then
    suggestions=($(compgen -W "ca subca" -- "$current_word"))
  else
    case  "${COMP_WORDS[$entity_index]}" in
      ca|subca)
        :
        ;;
      *)
        suggestions=($(compgen -W "ca subca" -- "$current_word"))
        ;;
    esac
  fi
}
_sca_create_crt_pub_ssh_complete() {
  local crt_pub_ssh_index=$1
  local entity_index=$((crt_pub_ssh_index+1))

  while [[ ${COMP_WORDS[$entity_index]} == -* ]]; do
    if [ $COMP_CWORD == $entity_index ]; then
      suggestions=($(compgen -W "-h -f --help --force --device --days" -- "$current_word"))
      COMPREPLY=("${suggestions[@]}")
      return
    fi
    if [ "${COMP_WORDS[$entity_index]}" == "--device" ]; then
      entity_index=$((entity_index+1))
      if [ $COMP_CWORD == $entity_index ]; then
        _sca_security_key_device_complete
        COMPREPLY=("${suggestions[@]}")
        return
      fi
    fi
    # --days takes a number: nothing to complete, skip over it
    if [ "${COMP_WORDS[$entity_index]}" == "--days" ]; then
      entity_index=$((entity_index+1))
      if [ $COMP_CWORD == $entity_index ]; then
        return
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
_sca_create_csr_complete() {
  local csr_index=$1
  local entity_index=$((csr_index+1))

  while [[ ${COMP_WORDS[$entity_index]} == -* ]]; do
    if [ $COMP_CWORD == $entity_index ]; then
      suggestions=($(compgen -W "-h -f --help --force --device" -- "$current_word"))
      COMPREPLY=("${suggestions[@]}")
      return
    fi
    if [ "${COMP_WORDS[$entity_index]}" == "--device" ]; then
      entity_index=$((entity_index+1))
      if [ $COMP_CWORD == $entity_index ]; then
        _sca_security_key_device_complete
        COMPREPLY=("${suggestions[@]}")
        return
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
_sca_create_key_complete() {
  local key_index=$1
  local entity_index=$((key_index+1))

  while [[ ${COMP_WORDS[$entity_index]} == -* ]]; do
    if [ $COMP_CWORD == $entity_index ]; then
      suggestions=($(compgen -W "-h -f --help --force --format --device" -- "$current_word"))
      COMPREPLY=("${suggestions[@]}")
      return
    fi
    if [ "${COMP_WORDS[$entity_index]}" == "--device" ]; then
      entity_index=$((entity_index+1))
      if [ $COMP_CWORD == $entity_index ]; then
        _sca_security_key_device_complete
        COMPREPLY=("${suggestions[@]}")
        return
      fi
    fi
    if [ "${COMP_WORDS[$entity_index]}" == "--format" ]; then
      entity_index=$((entity_index+1))
      if [ $COMP_CWORD == $entity_index ]; then
        suggestions=($(compgen -W "pkcs1 pkcs8" -- "$current_word"))
        COMPREPLY=("${suggestions[@]}")
        return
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
_sca_create_pub_complete() {
  local pub_index=$1
  local entity_index=$((pub_index+1))

  while [[ ${COMP_WORDS[$entity_index]} == -* ]]; do
    if [ $COMP_CWORD == $entity_index ]; then
      suggestions=($(compgen -W "-h -f --help --force" -- "$current_word"))
      COMPREPLY=("${suggestions[@]}")
      return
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
_sca_create_pub_ssh_complete() {
  local pub_ssh_index=$1
  local entity_index=$((pub_ssh_index+1))

  while [[ ${COMP_WORDS[$entity_index]} == -* ]]; do
    if [ $COMP_CWORD == $entity_index ]; then
      suggestions=($(compgen -W "-h -f --help --force" -- "$current_word"))
      COMPREPLY=("${suggestions[@]}")
      return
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
_sca_create_ssh_crt_complete() {
  local ssh_crt_index=$1
  local entity_index=$((ssh_crt_index+1))

  while [[ ${COMP_WORDS[$entity_index]} == -* ]]; do
    if [ $COMP_CWORD == $entity_index ]; then
      suggestions=($(compgen -W "-h -f --help --force --validity --principals --pub" -- "$current_word"))
      COMPREPLY=("${suggestions[@]}")
      return
    fi
    case "${COMP_WORDS[$entity_index]}" in
      --pub)
        entity_index=$((entity_index+1))
        if [ $COMP_CWORD == $entity_index ]; then
          suggestions=($(compgen -f -- "$current_word"))
          COMPREPLY=("${suggestions[@]}")
          return
        fi
        ;;
      --validity|--principals)
        entity_index=$((entity_index+1))
        [ $COMP_CWORD == $entity_index ] && return
        ;;
    esac
    entity_index=$((entity_index+1))
  done

  local sign_by_index=$((entity_index+1))
  if [ -z "${COMP_WORDS[$entity_index]}" ]; then
    suggestions=($(compgen -W "user host" -- "$current_word"))
  else
    case  "${COMP_WORDS[$entity_index]}" in
      user|host)
        if [ $COMP_CWORD == $sign_by_index ]; then
          suggestions=($(compgen -W "ca subca" -- "$current_word"))
        fi
        ;;
      *)
        suggestions=($(compgen -W "user host" -- "$current_word"))
        ;;
    esac
  fi
}
