################################################################################
# print the number of days a new x509 certificate is valid for, the value sca
# passes to openssl ca -days. a user, host or service certificate takes
# --days, else the crt_validity_days setting, else 820 days: under the 825
# days apple devices accept for a tls server certificate. a ca or a subca
# certificate takes --days only; with none nothing is printed, and the
# template's default_days decides.
#
# called before any file, key or pin is touched; run it in $(...) and exit
# when it fails: days=$(common_crt_days ...) || exit $?
#
# parameters
#   command - the command as the user types it, e.g. "create crt"
#   entity  - ca, subca, user, host or service
#   days    - the --days value. optional: leave it out when --days was not
#             given (an empty value is a --days that is empty)
# exits through error ... 1 when the value is not a whole number of days
common_crt_days() {
  local command=$1
  local entity=$2
  local days source
  if [ $# -ge 3 ]; then
    days=$3
    source=--days
  else
    case "$entity" in
      ca|subca) return 0 ;;
    esac
    days=${crt_validity_days:-${crt_validity_days_default:-820}}
    source=crt_validity_days
  fi
  # at most 6 digits: more than 2700 years, and far below what openssl or the
  # 825 day check's arithmetic could overflow
  if [[ ! "$days" =~ ^[1-9][0-9]{0,5}$ ]]; then
    error "sca ${command}: invalid value '${days}' for ${source}. it must be "\
"a whole number of days from 1 to 999999." 1
  fi
  echo "$days"
}
