################################################################################
# export entity csr request archive
#
# parameters
#   entity
#     the entity for which to export public documents
#     allowed values are 'user' 'host' and 'service'
#     the entity for which to export public documents
#     allowed values are 'ca' 'subca'
export_csr() {

  local OPTS
  OPTS=$(getopt -o h --long help -n "export csr" -- "$@") || error "failed parsing options. use sca export csr -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        export_csr_help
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
  common_require_entity "export csr" "$entity"
  local transfer_files_folder_name="${entity}_transfer_files_folder"
  local entity_transfer_files_folder="${!transfer_files_folder_name}"
  local csr_file_name="${entity}_csr_file"
  local entity_csr_file="${!csr_file_name}"
  local csr_filename_name="${entity}_csr_filename"
  local suffix_name="${entity}_files_folder_suffix"
  # the archive member, relative to the key folder
  local member="${!suffix_name}${!csr_filename_name}"
  local csr_archive="${transfer_folder}${!csr_filename_name}.tgz"
  log_detailed "export_csr: start (entity=${entity} transfer_folder ${transfer_folder} entity_transfer_files_folder ${entity_transfer_files_folder} csr_archive=${csr_archive})"
  # copy the generated request to transfer_folder
  mkdir -p "$entity_transfer_files_folder" || \
    error "export csr: could not create '$entity_transfer_files_folder'." 1
  cp "$entity_csr_file" "$entity_transfer_files_folder" || \
    error "export csr: could not copy '$entity_csr_file' to '$entity_transfer_files_folder'." 1
  # create request archive
  local tar_output=/dev/null
  [[ $verbosity == vv* ]] && tar_output="$log_file"
  tar cvzf "$csr_archive" -C "$key_folder" "$member" >> "$tar_output" || \
    error "export csr: could not create '$csr_archive'." 1
  log_detailed "export_csr: finish (entity=${entity})"
}
export_csr_help() {
    cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
