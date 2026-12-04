################################################################################
# runs an openssl command string with its stderr captured, so a failure can be
# reported with openssl's own words instead of a bare "error while running the
# openssl command". the capture is left, redacted, in openssl_stderr. with -vv
# it is also appended to the log, as the old 2>>${log_file} redirect did;
# otherwise nothing of it is shown unless the caller reports a failure.
#
# stderr is captured by command substitution rather than into a temp file, so
# there is nothing to clean up on any path. stdin is left as it is: the caller's
# when no stdin text is given, so an interactive prompt still reads from it.
#
# parameters
#   command    - the command string, run with eval
#   stdin_text - optional text fed to the command on stdin (such as a pin)
# returns
#   the exit status of the command
run_openssl_command() {
  local command=$1
  local stdin_text=$2
  local status
  {
    openssl_stderr=$(
      if [ -n "${stdin_text}" ]; then
        eval "${command}" <<< "${stdin_text}" 2>&1 >&3 3>&-
      else
        eval "${command}" 2>&1 >&3 3>&-
      fi
    )
    status=$?
  } 3>&1
  openssl_stderr=$(printf '%s\n' "${openssl_stderr}" | redact_secrets)
  [[ $verbosity == vv* ]] && [ -n "${openssl_stderr}" ] && log "${openssl_stderr}"
  return "${status}"
}
################################################################################
# reports a failed run_openssl_command and exits 1: the message, then what
# openssl wrote to stderr
#
# parameters
#   message - the first line of the error, such as
#             "create_csr: error while running the openssl command."
openssl_command_error() {
  local message=$1
  error "${message}${openssl_stderr:+$'\n'${openssl_stderr}}" 1
}
