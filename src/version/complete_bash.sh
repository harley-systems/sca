_sca_version_complete() {
  local version_index=$1

  if [ "$COMP_CWORD" == "$((version_index+1))" ]; then
    mapfile -t suggestions < <(compgen -W "-h --help" -- "$current_word")
  fi
}
