################################################################################
# resolve configuration settings values based on the sca.config environment
# variables
config_resolve() {

  local OPTS
  OPTS=$(getopt -o h --long help -n 'config resolve' -- "$@") || error "failed parsing options. use sca config resolve -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        config_resolve_help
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

  local conventions=${1:-$conventions_file}
  log_detailed "config_resolve: applying conventions as specified in file '${conventions}'."
  . "$conventions"
  get_relative_subfolder ca_files_folder_suffix "${key_folder}" "${ca_crt_file}"
  get_relative_subfolder subca_files_folder_suffix "${key_folder}" "${subca_crt_file}"
  get_relative_subfolder service_files_folder_suffix "${key_folder}" "${service_crt_file}"
  get_relative_subfolder host_files_folder_suffix "${key_folder}" "${host_crt_file}"
  get_relative_subfolder user_files_folder_suffix "${key_folder}" "${user_crt_file}"
  # the transfer folders depend on the suffixes above, which depend on the
  # *_crt_file paths the conventions set, so the conventions can't compute them
  # themselves. this also overrides the stale lines an older conventions file
  # still has (#428)
  local entity suffix_var
  for entity in ca subca service host user; do
    suffix_var="${entity}_files_folder_suffix"
    declare -gx "${entity}_transfer_files_folder=${transfer_folder}${!suffix_var}"
  done

  if [[ $verbosity == vv* ]]; then redirect_err="2>>$(printf '%q' "${log_file}")"; else redirect_err='2> /dev/null'; fi
  if [[ $verbosity == vv* ]]; then redirect_err_out="2>&1 1>>$(printf '%q' "${log_file}")"; else redirect_err_out='2>&1 1> /dev/null'; fi

}
config_resolve_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
