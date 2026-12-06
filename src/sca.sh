#!/usr/bin/env bash
################################################################################
# simple ca - main entry method
#
# parameters
#   verb
#     the verb (action) you want to run
#     allowed values are:
#       - create
#       - display
#       - export
#       - import
#       - init
#       - install
#       - request
#       - security_key
#       - appliance
#       - approve
#       - revoke
#       - scrub_log
#       - version
#       - config
#       - list
#       - completion
#       - test

################################################################################
# sca_check_requirements - stop early on a bash older than 4.4 or a non-GNU
# getopt (stock macOS has bash 3.2 and BSD getopt), with one message saying
# what to install
#
# this function and the call below it run as top-level code before bash has
# parsed anything else in build/sca.sh, so they must stay first in the file
# and use only bash 3.2 syntax (no local -n, [[ -v ]], ${x,,}, mapfile,
# ${@@Q} or declare -A)
#
# parameters
#   bash major version, bash minor version, bash version string
# returns 0 and prints nothing when both are fine, otherwise prints the
# message to stderr and returns 1
sca_check_requirements() {
  local bash_ok=true getopt_ok=true getopt_found
  if [ "$1" -lt 4 ] || { [ "$1" -eq 4 ] && [ "$2" -lt 4 ]; }; then
    bash_ok=false
  fi
  # util-linux (GNU-style) getopt exits 4 on -T
  getopt -T >/dev/null 2>&1
  case "$?" in
    4) getopt_found="GNU getopt" ;;
    127) getopt_found="no getopt"; getopt_ok=false ;;
    *) getopt_found="a non-GNU getopt"; getopt_ok=false ;;
  esac
  [ "${bash_ok}" = true ] && [ "${getopt_ok}" = true ] && return 0
  echo "sca needs bash 4.4 or newer and GNU getopt (found bash $3, ${getopt_found})." >&2
  # shellcheck disable=SC2016 # a command for the user to run, not expanded
  echo 'On macOS: brew install bash gnu-getopt, and put $(brew --prefix gnu-getopt)/bin first in PATH.' >&2
  return 1
}
# return stops a sourcing shell without closing it; run as a script, the
# return fails and exit runs
# shellcheck disable=SC2317
sca_check_requirements "${BASH_VERSINFO[0]}" "${BASH_VERSINFO[1]}" "${BASH_VERSION}" || { return 1 2>/dev/null; exit 1; }

sca() {
  export config_file
  export conventions_file
  export log_file=~/.sca/log

  # OPTS=`getopt -o vdhc: --long verbose,detailed-verbose,help,config-file: -n 'sca' -- "$@"`
  # if [ $? != 0 ] ; then error "failed parsing options. use sca -h for help." 1; fi
  while true; do
    case "$1" in
      -v | --verbose )
        verbosity=v
        shift
        ;;
      -d | --detailed-verbose )
        verbosity=vv
        shift
        ;;
      -h | --help )
        sca_banner
        sca_help
        return
        ;;
      -c | --config-file )
        config_file="$2"; shift; shift
        ;;
#      -s | --stack-size ) STACK_SIZE="$2"; shift; shift ;;
      -- )
        shift
        break
        ;;
      * )
        break
        ;;
    esac
  done
  verb=$1

  # tighten a log left behind by an older version, which created it at the
  # caller's umask and so usually world-readable.
  [ -f "${log_file}" ] && { touch "${log_file}"; chmod 600 "${log_file}"; }

  log_detailed "sca: start (verb=${verb})"

  # if sca_conf_folder not set, use the default /etc/ssl/ location
  [ -z "${sca_conf_folder}" ] && sca_conf_folder=~/.sca/config/

  # if config file was not provided use the default location
  if [ -z "${config_file}" ]; then
    log_detailed "sca: no config file specified. defaulting to sca.config"
    config_file="${sca_conf_folder}sca.config"
  fi

  # check if config file was specified in relative form
  # relative form assumes either
  #   ${sca_conf_folder}
  #   ${demo_folder}
  # as a parent folder for the config file. so we test both of them and if file
  # is found we use it. the ${sca_conf_folder} has precedance.
  log_detailed "sca: sca_conf_folder ${sca_conf_folder} sca_conf_folder_default ${sca_conf_folder_default}  demo_folder ${demo_folder} demo_folder_default ${demo_folder_default}"
  if [ -f "${sca_conf_folder}${config_file}" ]; then
    config_file="${sca_conf_folder}${config_file}"
    log_detailed "sca: the ${config_file} found in ${sca_conf_folder} folder. using ${config_file} ."
  else
    if [ -z "${demo_folder}" ] && [ -f "${sca_conf_folder}sca.config" ]; then
        # pre-load default sca.config do resolve default demo
        log_detailed "sca: preloading ${sca_conf_folder}sca.config to resolve demo_folder"
        . "${sca_conf_folder}sca.config"
        demo_folder=$demo_folder_default
    fi
    if [ -f "${demo_folder}${config_file}" ]; then
      config_file="${demo_folder}${config_file}"
      log_detailed "sca: the ${config_file} found in ${demo_folder} folder. using ${config_file}."
    fi
  fi
  # if conventions file was not provided use the default location
  if [ -z "${conventions_file}" ]; then
    conventions_file="${sca_conf_folder}sca.conventions"
    log_detailed "sca: conventions file was not provided. assuming  $conventions_file"
  fi

  # fail if sca_config is not present, otherwise load it
  if [ ! -f "${config_file}" ]; then
    sca_needs_no_config "$@" || error "the sca configuration file ${config_file} doesn't
exist. if this is the first time run, make sure to run

  sca config create all

otherwise,
- check the sca_conf_folder environment variable.
- run 'sca config create -h' to read on sca configuration
- for general info on sca run 'sca -h'
exiting.

" 1
    log_detailed "sca: configuration file ${config_file} doesn't exist but creating it now."
  else
    log_detailed "sca: ${config_file} found. loading config from it."
    config_load "${config_file}" "${conventions_file}"
  fi

  log_detailed "sca: OPTS=${OPTS}"
  # eval set -- "$OPTS"

  local rc=0
  case "$verb" in
    create|display|export|import|init|request|security_key|appliance|approve|revoke|scrub_log|version|config|list|completion|install|test)
      shift
      # only the verb and the subcommand: the rest of argv can hold a secret
      # (export p12 -p <password>), and each subcommand logs what it parsed.
      log_detailed "sca: calling function for the verb ${verb} ${1}"
      if [ $verb == 'export' ]; then eval ${verb}_ "${@@Q}"; else eval $verb "${@@Q}"; fi
      rc=$?
      ;;
    *)
      read -r -d '' message <<- ____EOM
invalid value '$verb' for first argument - the command.
supported commands are 'create' 'display' 'export' 'import' 'init' 'install'
'request' 'security_key' 'appliance' 'approve' 'revoke' 'scrub_log' 'version'
'config' 'list' 'completion' 'test'.
____EOM
      error "$message" 1
      ;;
  esac
  log_detailed "sca:  finish (verb=${verb}, rc=${rc})"
  return $rc
}
################################################################################
# tell whether an invocation can run without a sca configuration file
#
# parameters
#   the verb, the subcommand and their arguments, as passed to sca
# returns
#   0 when the invocation needs no configuration, 1 otherwise
#
sca_needs_no_config() {
  case "$1" in
    # install (the bootstrap command), completion (only prints a script) and
    # version (only prints the build stamps) need no configuration, whatever
    # their options
    config|scrub_log|appliance|install|completion|version ) return 0 ;;
  esac
  # with no subcommand the dispatcher prints its own message, and 'create'
  # as the subcommand (config create, security_key create...) needs none
  if [ -z "$1" ] || [ -z "$2" ] || [ "$2" = create ]; then return 0; fi
  case "$1 $2" in
    # these use gpg, git, ykman or ssh-keygen, and no CA settings
    "security_key fido2_credentials"|\
    "security_key fido2_git"|"security_key fido2_init"|"security_key fido2_login"|\
    "security_key fido2_reset"|\
    "security_key fido2_ssh"|"security_key oath"|\
    "security_key openpgp_ssh"|\
    "security_key openpgp_git"|"security_key openpgp_key"|\
    "security_key openpgp_init"|"security_key openpgp_reset"|\
    "security_key openpgp_change_pin"|"security_key openpgp_unblock_pin"|\
    "security_key otp_chalresp" ) return 0 ;;
  esac
  # a help request only prints text. only the first option after the verb
  # counts: a later -h can be an option's value (export p12 -p -h)
  local arg
  shift
  for arg in "$@"; do
    case "${arg}" in
      -h|--help ) return 0 ;;
      -* ) return 1 ;;
    esac
  done
  return 1
}
################################################################################
# print the sca logo: a hedgehog, with the name beside it
#
# printed above the top-level help only (sca -h, sca --help). the drawing is
# in a quoted heredoc, so its backticks and quotes are printed as they are
#
sca_banner() {
  cat <<'SCA_BANNER'

      .##.  .##.
  .##.###########.##.
 .####################.
 ##########'    `"#####
 ########'           `##.
 #######'     O       `-@      sca
 '######.           `-' /      Simple Certificate Authority
   UU UU  `-.______.-'
SCA_BANNER
}
sca_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
################################################################################
# error reporting and failing
#
# parameters
#   message
#     message to print on stderr, verbatim (line breaks, spacing and glob
#     characters kept), followed by a newline
#   exit_code
#     exit code to use when exiting the program
#
error() {
  local message=$1
  local exit_code=$2
  printf '%s\n' "$message" >&2
  exit "$exit_code"
}
################################################################################
# resolve relative subfolder
#
# parameters
#   - result (relative subfolder) environment variable name
#   - reference parent folder - fullpath relative to which we return the result
#   - file full path
# returns
#   the file name without the path
# example call
# get_relative_subfolder subca_files_folder_suffix ${key_folder} ${subca_crt_file}
get_relative_subfolder() {
   local __resultvar=$1
   local __ref_parent_folder=$2
   local __file_fullpath=$3
   log_extreemly_detailed "get_relative_subfolder start (__resultvar=${__resultvar},__ref_parent_folder=${__ref_parent_folder},__file_fullpath=${__file_fullpath})"
   if [ -z "$__file_fullpath" ]; then
     eval $__resultvar="''"
     return
   fi
   local __base_name=$(basename "$__file_fullpath")
   local folder_suffix=${__file_fullpath:${#__ref_parent_folder}:`expr ${#__file_fullpath} - ${#__ref_parent_folder} - ${#__base_name}`}
   eval $__resultvar="'$folder_suffix'"
   log_extreemly_detailed "get_relative_subfolder finish (__resultvar=${__resultvar},__ref_parent_folder=${__ref_parent_folder},__file_fullpath=${__file_fullpath})"
}
log_extreemly_detailed() {
  local message="${@}"
  [[ $verbosity == vvv* ]] && log "${message}" || true
}
log_detailed() {
  local message="${@}"
  [[ $verbosity == vv* ]] && log "${message}" || true
}
log_verbose() {
  local message="${@}"
  [[ $verbosity == v* ]] && log "${message}" || true
}
# a credential must never reach the log. the redaction happens here rather than
# at each log_* call site, because this is the single point every one of them
# funnels through -- which also covers call sites nobody has written yet.
# the case test keeps the sed fork off the overwhelming majority of lines.
# the last five rules match only the lines older versions wrote with the raw
# argv of 'export p12' and 'display p12' (-p, -lp<pw>, --pass[word][=]), so
# scrub_log can clean the p12 password out of an existing log.
redact_secrets() {
  sed -E \
    -e 's/(pin-value=)[^"[:space:];]+/\1<REDACTED>/g' \
    -e 's/(pass(in|out) pass:)[^"[:space:]]+/\1<REDACTED>/g' \
    -e 's/(OPENSSL_PKCS11_PIN=)[^"[:space:]]+/\1<REDACTED>/g' \
    -e 's/(--key=)"?[0-9a-fA-F]{16,}"?/\1<REDACTED>/g' \
    -e 's/(-k[[:space:]]+)[0-9a-fA-F]{16,}/\1<REDACTED>/g' \
    -e "s/(key is set,? ')[0-9a-fA-F]{16,}'/\\1<REDACTED>'/g" \
    -e 's/(calling function for the verb (export|display) p12 ([^[:space:]]+ )*(--p[a-z]*|-[hl]*p)[[:space:]]+)[^[:space:]]+/\1<REDACTED>/' \
    -e 's/(calling function for the verb (export|display) p12 ([^[:space:]]+ )*(--p[a-z]*=|-[hl]*p))[^[:space:]]+/\1<REDACTED>/' \
    -e 's/(display: start \(document_type=p12, entity=(--p[a-z]*|-[hl]*p), entity_id=).+\)$/\1<REDACTED>)/' \
    -e 's/((display|export_): (start|finish) \(document_type=p12, entity=(--p[a-z]*=|-[hl]*p)).+(, (entity_id|rc)=[^,]*\))$/\1<REDACTED>\5/' \
    -e 's/(export_: start \(document_type=p12, entity=(--p[a-z]*=|-[hl]*p)).+\)$/\1<REDACTED>)/'
}
log() {
  local message="${@}"
  case "${message}" in
    *pin-value=*|*"pass:"*|*OPENSSL_PKCS11_PIN=*|*--key=*|*"-k "*|*"key is set"*)
      message=$(printf '%s' "${message}" | redact_secrets)
      ;;
  esac
  # the log can still hold a path, a subject or a serial, so it is created
  # 0600 rather than at the caller's umask -- which is what left it 0644 --
  # and a missing folder for it 0700. if they can't be created (a read-only
  # HOME), log to /dev/null for the rest of the run, so no log line and no
  # '>> ${log_file}' redirect elsewhere prints an error or stops the command
  # it redirects.
  if [ ! -e "${log_file}" ]; then
    ( umask 077; mkdir -p -- "${log_file%/*}" && : >> "${log_file}" ) 2>/dev/null \
      || log_file=/dev/null
  fi
  echo "${message}" >> "${log_file}"
}
