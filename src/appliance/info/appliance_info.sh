################################################################################
# describe the platform and what verify would look at, without judging it.
# always exits 0, so it is the command to run when verify fails.
#
# with no profile matching the platform and no --platform, the
# platform-independent facts are still shown.
#
# options
#   --platform PLATFORM - use this platform profile instead of detecting it
appliance_info() {
  local platform=''
  local OPTS
  local OPTS
  OPTS=$(getopt -o h --long help,platform: -n "sca appliance info" -- "$@") || error "failed parsing options. use sca appliance info -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        appliance_info_help
        return
      ;;
      --platform )
        platform=$2
        shift;shift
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
  if [ $# -gt 0 ]; then error "unexpected argument '$1'. use sca appliance info -h for help." 1; fi
  log_detailed "appliance_info: started (platform:'$platform')"
  local appliance_platform=''
  if [ -n "$platform" ]; then
    appliance_resolve_platform "$platform"
  else
    # detection failing is information here, not an error
    appliance_platform=$(appliance_resolve_platform '' 2>/dev/null && echo "$appliance_platform")
  fi
  platform=$appliance_platform

  local model=$(tr -d '\0' 2>/dev/null < "$(appliance_path /proc/device-tree/model)")
  appliance_info_row model "${model:-unknown}"
  if [ -n "$platform" ]; then
    appliance_info_row profile "$platform ($(appliance_profile_get "$platform" name))"
    local key
    for key in verified arch irreversible base_image base_image_check \
        boot_prep rtc rtc_method i2c_bus root_transports probe_skip_roots \
        first_boot; do
      appliance_info_row "" "${key}: $(appliance_profile_get "$platform" "$key")"
    done
  else
    appliance_info_row profile "none matches; known platforms: $(appliance_platforms | paste -sd ' ' -)"
  fi

  local rtcs=$(appliance_gather_rtcs)
  appliance_info_rows rtc "${rtcs:-no rtc}"

  if appliance_gather_root; then
    appliance_info_row root "${appliance_root_source} on ${appliance_root_disk}, transport: ${appliance_root_tran:-none}${appliance_root_mmc_type:+, mmc type: ${appliance_root_mmc_type}}"
  else
    appliance_info_row root "$appliance_root_error"
  fi

  if appliance_gather_ntp; then
    appliance_info_row ntp "NTP=${appliance_ntp} NTPSynchronized=${appliance_ntp_synced}"
  else
    appliance_info_row ntp "$appliance_ntp_error"
  fi

  local rtc_time
  if appliance_gather_rtc_time; then
    rtc_time="rtc0=${appliance_rtc_epoch}"
  else
    rtc_time=$appliance_rtc_error
  fi
  appliance_info_rows time "LocalRTC=${appliance_local_rtc:-unknown}
${rtc_time}
system=${appliance_now_epoch}
floor=${appliance_source_epoch} (sca's source date, $(date -u -d "@${appliance_source_epoch}" +%F))"

  if [ -n "$platform" ]; then
    local unit units=''
    for unit in $(appliance_profile_get "$platform" masked_units); do
      units="${units}${unit} $(appliance_gather_unit_state "$unit")"$'\n'
    done
    appliance_info_rows units "${units:-none listed}"

    local first_boot=$(appliance_profile_get "$platform" first_boot)
    if [ -z "$first_boot" ] || [ "$first_boot" = none ]; then
      appliance_info_row firstboot "n/a - image has no first-login wizard"
    elif appliance_gather_first_boot; then
      appliance_info_row firstboot "wizard armed: ${appliance_first_boot_armed}, root password: ${appliance_root_password}, expired: ${appliance_root_password_expired}"
    else
      appliance_info_row firstboot "$appliance_first_boot_error"
    fi

    local probe_label=$(appliance_profile_get "$platform" probe_label)
    local skipped_medium
    if [ "$(appliance_profile_get "$platform" boot_prep)" = none ]; then
      appliance_info_row "${probe_label:-boot}" "n/a - platform boots USB natively"
    elif appliance_gather_probe "$platform"; then
      appliance_info_rows "${probe_label:-boot}" "${appliance_probe_value:-(empty)}"
    else
      appliance_info_row "${probe_label:-boot}" "$appliance_probe_error"
    fi
    if [ "$(appliance_profile_get "$platform" boot_prep)" != none ] \
        && skipped_medium=$(appliance_probe_skipped "$platform"); then
      appliance_info_row "" "not checked by verify: root on ${skipped_medium}"
    fi
  fi

  appliance_info_row sca "${sca_version}, commit ${sca_commit} (${sca_commit_date})"
  local build_info=$(appliance_path /opt/sca/build-info)
  if [ -f "$build_info" ]; then
    appliance_info_row image "sca $(appliance_build_info "$build_info" sca_version), commit $(appliance_build_info "$build_info" sca_commit) ($(appliance_build_info "$build_info" sca_commit_date)), built $(appliance_build_info "$build_info" image_built)"
  else
    appliance_info_row image "no /opt/sca/build-info: not built by sca init sca_usb_stick, or built before it was recorded"
  fi
  log_detailed "appliance_info: finished (platform:'$platform')"
  return 0
}
# print the value of a key in the build-info file sca init sca_usb_stick writes
# into the image, or 'unknown'. the file is read, never sourced, so whatever it
# holds is not run
#
# parameters
#   file - the build-info file
#   key  - e.g. sca_commit
appliance_build_info() {
  local value=$(grep -m 1 "^$2=" "$1" 2>/dev/null | cut -d = -f 2-)
  echo "${value:-unknown}"
}
# print one row of info
#
# parameters
#   label - what is shown, empty for a continuation row
#   value - what was found
appliance_info_row() {
  printf '  %-9s %s\n' "$1" "$2"
}
# print a multi-line value, the label on its first line only
appliance_info_rows() {
  local label=$1 line
  while IFS= read -r line; do
    [ -z "$line" ] && continue
    appliance_info_row "$label" "$line"
    label=''
  done <<< "$2"
}
appliance_info_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
