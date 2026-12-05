################################################################################
# refuses to sign when the system clock is earlier than the signer's newest
# timestamp: its own certificate's notBefore, the newest notBefore among the
# certificates it has issued (newcerts/), and its CRL's lastUpdate. a clock
# that walked backwards (a dead rtc, fake-hwclock) would otherwise backdate
# what is signed, without a word. there is no option to skip it.
#
# the times are compared as 'YYYY-MM-DD HH:MM:SS' text, which sorts like the
# times themselves, so no GNU-only date -d is needed.
#
# parameters
#   command - the name used in the error, e.g. "create crt"
#   signer  - ca or subca
# exits through error ... 1 when the clock is earlier
check_signing_clock() {
  local command=$1
  local signer=$2
  local what="a certificate"
  case "$command" in
    "create crl") what="a CRL" ;;
    revoke) what="a revocation" ;;
  esac
  local crt_file new_certs_dir crl_file
  crt_file=$(eval echo "\${${signer}_crt_file}")
  new_certs_dir=$(eval echo "\${${signer}_new_certs_dir}")
  crl_file=$(eval echo "\${${signer}_crl_file}")

  local ref='' ref_file='' ref_kind='' time file
  if [ -f "$crt_file" ]; then
    if time=$(openssl_time_text "$(openssl x509 -noout -startdate -in "$crt_file" 2>/dev/null)"); then
      ref=$time; ref_file=$crt_file; ref_kind=certificate
    else
      (>&2 echo "warning: $command: could not read the start date of $crt_file, so it is not used to check the clock.")
    fi
  fi
  if [ -d "$new_certs_dir" ]; then
    for file in "$new_certs_dir"/*.pem; do
      [ -f "$file" ] || continue
      if ! time=$(openssl_time_text "$(openssl x509 -noout -startdate -in "$file" 2>/dev/null)"); then
        (>&2 echo "warning: $command: could not read the start date of $file, so it is not used to check the clock.")
        continue
      fi
      if [[ "$time" > "$ref" ]]; then
        ref=$time; ref_file=$file; ref_kind=certificate
      fi
    done
  fi
  if [ -f "$crl_file" ]; then
    if time=$(openssl_time_text "$(openssl crl -noout -lastupdate -in "$crl_file" 2>/dev/null)"); then
      if [[ "$time" > "$ref" ]]; then
        ref=$time; ref_file=$crl_file; ref_kind=CRL
      fi
    else
      (>&2 echo "warning: $command: could not read the last update of $crl_file, so it is not used to check the clock.")
    fi
  fi
  # nothing signed yet (the first self-signed ca): nothing to predate
  [ -n "$ref" ] || return 0

  local now
  now=$(date -u '+%Y-%m-%d %H:%M:%S')
  log_detailed "check_signing_clock: now='$now' reference='$ref' ($ref_file)"
  if [[ "$now" < "$ref" ]]; then
    local source="newest certificate"
    [ "$ref_kind" = CRL ] && source="CRL"
    error "$command: the system clock ($now UTC) is earlier than this CA's "\
"$source ($ref UTC, $ref_file). $what signed now would be backdated. set the "\
"clock to the current UTC time (for example: sudo date -u -s "\
"'YYYY-MM-DD HH:MM:SS') and try again." 1
  fi
}
################################################################################
# turns an openssl date line, such as 'notBefore=Dec  4 10:12:00 2026 GMT',
# into 'YYYY-MM-DD HH:MM:SS'. fails on anything else.
#
# parameters
#   line - the line openssl printed
openssl_time_text() {
  local line=${1#*=}
  local month day clock year zone
  read -r month day clock year zone <<<"$line"
  local months=(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)
  local i
  for i in "${!months[@]}"; do
    [ "${months[$i]}" = "$month" ] && break
  done
  [ "${months[$i]}" = "$month" ] || return 1
  [[ "$day" =~ ^[0-9]{1,2}$ ]] && [[ "$year" =~ ^[0-9]{4}$ ]] && \
    [[ "$clock" =~ ^[0-9]{2}:[0-9]{2}:[0-9]{2}$ ]] && [ "$zone" = GMT ] || return 1
  printf '%s-%02d-%02d %s\n' "$year" $((i + 1)) $((10#$day)) "$clock"
}
