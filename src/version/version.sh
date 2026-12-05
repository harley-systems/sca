################################################################################
# print which sca this is: its release version, commit and commit date
#
# one key=value line each, with the keys /opt/sca/build-info uses, so the
# output can be parsed by a script and pasted into a bug report as it is. the
# values are stamped at build time (see src/common/sca_commit.sh). needs no
# sca configuration.
#
version() {

  # read the options
  local OPTS
  OPTS=$(getopt -o h --long help -n 'version' -- "$@") || error "failed parsing options. use sca version -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        version_help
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

  [ $# -eq 0 ] || error "version: unexpected argument '$1'. use sca version -h for help." 1

  printf 'sca_version=%s\nsca_commit=%s\nsca_commit_date=%s\n' \
    "${sca_version}" "${sca_commit}" "${sca_commit_date}"
}
version_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
