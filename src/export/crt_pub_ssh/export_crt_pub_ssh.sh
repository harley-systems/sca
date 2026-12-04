################################################################################
# export public security documents for entity (crt, pub and ssh)
#
# parameters
#   entity
#     the entity for which to export public documents
#     allowed values are 'user' 'host' and 'service'
#
export_crt_pub_ssh() {

  local OPTS
  OPTS=$(getopt -o h --long help -n "export crt_pub_ssh" -- "$@") || error "failed parsing options. use sca export crt_pub_ssh -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        export_crt_pub_ssh_help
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

  local entity=$1
  log_detailed "export_crt_pub_ssh: start (entity=${entity})"
  case "$entity" in
    ca|subca|user|host|service ) ;;
    * )
      error "export crt_pub_ssh: invalid entity '$entity'. allowed values are "\
"'ca', 'subca', 'user', 'host' and 'service'." 1
      ;;
  esac
  # the archive members, relative to the key folder: the crt, pub and pub_ssh
  # of the ca, the sub-ca and the entity, each once (for the ca or sub-ca
  # itself they are the same files) and only those that exist. an ml-dsa key,
  # or a system without ssh-keygen, has no ssh public key
  local entity_crt_file_name="${entity}_crt_file"
  local entity_crt_file="${!entity_crt_file_name}"
  if ! [ -f "$entity_crt_file" ]; then
    error "export crt_pub_ssh: the certificate '$entity_crt_file' was not found." 1
  fi
  local members=() candidate_entity kind suffix_name filename_name member existing
  for candidate_entity in ca subca "$entity"; do
    suffix_name="${candidate_entity}_files_folder_suffix"
    for kind in crt pub pub_ssh; do
      filename_name="${candidate_entity}_${kind}_filename"
      member="${!suffix_name}${!filename_name}"
      for existing in "${members[@]}"; do
        [ "$existing" = "$member" ] && continue 2
      done
      if [ "$kind" = pub_ssh ]; then
        if ! [ -s "${key_folder}${member}" ]; then
          # don't leave a stale or empty copy from an earlier export behind
          rm -f "${transfer_folder}${member}"
          continue
        fi
      elif ! [ -f "${key_folder}${member}" ]; then
        continue
      fi
      members+=("$member")
    done
  done
  # copy them to the transfer folder, in the same layout
  for member in "${members[@]}"; do
    if ! mkdir -p "$(dirname "${transfer_folder}${member}")" || \
        ! cp "${key_folder}${member}" "${transfer_folder}${member}"; then
      error "export crt_pub_ssh: could not copy '${key_folder}${member}' to '${transfer_folder}${member}'." 1
    fi
  done
  # create certificate archive
  local entity_crt_filename_name="${entity}_crt_filename"
  local archive="${transfer_folder}${!entity_crt_filename_name}.tgz"
  tar czf "$archive" -C "$key_folder" "${members[@]}" || \
    error "export crt_pub_ssh: could not create '$archive'." 1
  log_detailed "export_crt_pub_ssh: finish (entity=${entity})"
}
export_crt_pub_ssh_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
