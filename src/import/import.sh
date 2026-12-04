################################################################################
# import files from archives in $transfer_folder into $key_folder
#
import() {

  local OPTS
  OPTS=$(getopt -o h --long help -n 'import' -- "$@") || error "failed parsing options. use sca import -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        import_help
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
  [ $# -eq 0 ] || error "import takes no arguments: it imports every *.tgz in ${transfer_folder}. use sca import -h for help." 1

  log_detailed "import: start (transfer_folder ${transfer_folder} key_folder ${key_folder})"
  # check both folders before anything is written: tar -C would otherwise
  # fail on every archive, and the old cd extracted into the current folder
  [ -d "${key_folder}" ] || error "import: key folder ${key_folder} does not exist. check key_folder in ${config_file}, or create a key first (sca create key ...)" 1
  [ -d "${transfer_folder}" ] || error "import: transfer folder ${transfer_folder} does not exist. check transfer_folder in ${config_file}" 1

  local archives=() archive
  for archive in "${transfer_folder}"*.tgz; do
    [ -f "${archive}" ] && archives+=("${archive}")
  done
  if [ ${#archives[@]} -eq 0 ]; then
    echo "import: nothing to import in ${transfer_folder}"
    log_detailed "import: finish (nothing to import)"
    return 0
  fi

  # extract every archive into key_folder (tar keeps its default of stripping
  # a leading / and refusing .. members). an archive that fails stays in the
  # transfer folder; the others are still imported
  local failed=() tar_output=/dev/null tar_flags=xzf
  [[ $verbosity = vv* ]] && tar_output="${log_file}" tar_flags=xvzf
  for archive in "${archives[@]}"; do
    log_detailed "import: extracting ${archive}"
    if ! tar "${tar_flags}" "${archive}" -C "${key_folder}" >> "${tar_output}"; then
      printf 'import: failed to extract %s, left in %s\n' "${archive##*/}" "${transfer_folder}" >&2
      failed+=("${archive##*/}")
    elif ! { mkdir -p "${transfer_folder}imported/" &&
             mv "${archive}" "${transfer_folder}imported/"; }; then
      printf 'import: extracted %s, but failed to move it to %simported/\n' "${archive##*/}" "${transfer_folder}" >&2
      failed+=("${archive##*/}")
    fi
  done
  [ ${#failed[@]} -eq 0 ] || error "import: ${#failed[@]} archive(s) failed to import: ${failed[*]}" 1

  # TODO: upload relevant certificates that has been imported to yubikey.
  # for example, in case we're the one that requested it, and the entity has
  # been configured to be held in the key.


  # TODO: check if the destination yubikey slot doesn't already have an
  # uploaded certificate


  log_detailed "import: finish"
}
import_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
  }
