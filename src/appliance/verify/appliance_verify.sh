################################################################################
# check that the appliance is set up as intended, one row per check, and exit
# non-zero if any check fails.
#
# six checks read only /proc, /sys, systemd and the journal, and so work on
# any platform. the seventh is the platform profile's probe, or n/a on a platform
# that needs no boot preparation or with the root on a medium the profile
# exempts from the probe (probe_skip_roots). the eighth, firstboot, reads /root
# and /etc/shadow on a platform whose image has a first-login wizard
# (first_boot=armbian), and is n/a on the others. every check runs, even after
# one has failed, so one run shows everything that is wrong.
#
# options
#   --platform PLATFORM - use this platform profile instead of detecting it
appliance_verify() {
  local platform=''
  local OPTS
  local OPTS
  OPTS=$(getopt -o h --long help,platform: -n "sca appliance verify" -- "$@") || error "failed parsing options. use sca appliance verify -h for help." 1
  eval set -- "$OPTS"
  while true; do
    case "$1" in
      -h | --help )
        appliance_verify_help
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
  if [ $# -gt 0 ]; then error "unexpected argument '$1'. use sca appliance verify -h for help." 1; fi
  log_detailed "appliance_verify: started (platform:'$platform')"
  local appliance_platform
  appliance_resolve_platform "$platform"
  platform=$appliance_platform

  if [ "$(appliance_profile_get "$platform" verified)" = no ]; then
    echo "profile ${platform} is a proposal (unverified)"
  fi

  local failed=0 detail skipped_medium
  local probe_label=$(appliance_profile_get "$platform" probe_label)
  if [ "$(appliance_profile_get "$platform" boot_prep)" = none ]; then
    appliance_verify_row "${probe_label:-boot}" "platform boots USB natively" n/a
  elif skipped_medium=$(appliance_probe_skipped "$platform"); then
    appliance_verify_probe_skipped "$platform" "$skipped_medium"
    appliance_verify_row "${probe_label:-boot}" "$detail" n/a
  else
    appliance_verify_probe "$platform"
    appliance_verify_row "${probe_label:-boot}" "$detail" $?
  fi
  appliance_verify_root "$platform"
  appliance_verify_row root "$detail" $?
  appliance_verify_rtc "$platform"
  appliance_verify_row rtc "$detail" $?
  appliance_verify_rtc_time
  appliance_verify_row "rtc time" "$detail" $?
  appliance_verify_clock
  appliance_verify_row clock "$detail" $?
  appliance_verify_units "$platform"
  appliance_verify_row hwclock "$detail" $?
  appliance_verify_power_cut
  appliance_verify_row "power cut" "$detail" $?
  local first_boot=$(appliance_profile_get "$platform" first_boot)
  if [ -z "$first_boot" ] || [ "$first_boot" = none ]; then
    appliance_verify_row firstboot "image has no first-login wizard" n/a
  else
    appliance_verify_first_boot
    appliance_verify_row firstboot "$detail" $?
  fi

  log_detailed "appliance_verify: finished (platform:'$platform', failed:'$failed')"
  if [ $failed -gt 0 ]; then
    error "appliance verify: ${failed} check(s) failed" 1
  fi
}
# print one row of the verify table, and count a failure in the caller's
# 'failed'
#
# parameters
#   label  - what is checked
#   detail - what was found
#   status - the check's return code, 0 for ok, 1 for FAIL, 2 for a check that
#            applies but could not run this time (skipped, not a failure), or
#            'n/a' for a check that does not apply to the platform (not a
#            failure)
appliance_verify_row() {
  local status=ok
  if [ "$3" = n/a ]; then
    status=n/a
  elif [ "$3" -eq 2 ]; then
    status=skipped
  elif [ "$3" -ne 0 ]; then
    status=FAIL; failed=$((failed + 1))
  fi
  printf '  %-9s %-40s %s\n' "$1" "$2" "$status"
}
# each appliance_verify_<check> sets detail and returns 0 for ok, 1 for FAIL.
# only the power cut check also returns 2, for skipped: with no previous boot
# in the journal there is nothing to compare, and that must not read as ok

# the platform-specific probe matches probe_expect and not probe_reject
appliance_verify_probe() {
  local platform=$1
  if ! appliance_gather_probe "$platform"; then
    detail=$appliance_probe_error
    return 1
  fi
  local expect=$(appliance_profile_get "$platform" probe_expect)
  local reject=$(appliance_profile_get "$platform" probe_reject)
  local matched=$(printf '%s\n' "$appliance_probe_value" | grep -E -m 1 -- "$expect")
  detail=${matched:-$(printf '%s\n' "$appliance_probe_value" | head -n 1)}
  [ -z "$detail" ] && detail='(empty)'
  if [ -z "$matched" ]; then
    detail="${detail} (expected /${expect}/)"
    return 1
  fi
  if [ -n "$reject" ] && printf '%s\n' "$appliance_probe_value" | grep -qE -- "$reject"; then
    detail="${detail} (matches /${reject}/)"
    return 1
  fi
  return 0
}
# the detail of a probe that does not apply to the root medium (one of the
# profile's probe_skip_roots): the probe value, if it can be read, and why it
# is not checked. not a check, so it sets no status
#
# parameters
#   platform - the platform name
#   medium   - the root medium, e.g. mmc-emmc
appliance_verify_probe_skipped() {
  local platform=$1 medium=$2 name
  case "$medium" in
    mmc-emmc ) name=eMMC ;;
    mmc-sd ) name='SD card' ;;
    usb ) name='USB disk' ;;
    * ) name=$medium ;;
  esac
  local reason="root on ${name}: booted from the ${name}, not checked"
  local value=''
  appliance_gather_probe "$platform" && value=$(printf '%s\n' "$appliance_probe_value" | head -n 1)
  if [ -n "$value" ]; then
    detail="${value} (${reason})"
  else
    detail=$reason
  fi
}
# the root file system is on one of the profile's root media: a disk with one
# of its transports, or an mmc disk of one of its mmc-<type>s
appliance_verify_root() {
  local platform=$1
  if ! appliance_gather_root; then
    detail=$appliance_root_error
    return 1
  fi
  local transports=$(appliance_profile_get "$platform" root_transports)
  local medium=$(appliance_root_medium)
  case "$medium" in
    mmc-emmc ) detail="${appliance_root_source} (mmc, eMMC)" ;;
    mmc-sd ) detail="${appliance_root_source} (mmc, SD card)" ;;
    mmc-unknown ) detail="${appliance_root_source} (mmc, type unknown)" ;;
    mmc-* ) detail="${appliance_root_source} (mmc, ${appliance_root_mmc_type})" ;;
    * ) detail="${appliance_root_source} (${appliance_root_tran:-no transport})" ;;
  esac
  if [ -z "$medium" ] || [[ " ${transports} " != *" ${medium} "* ]]; then
    detail="${detail}, not ${transports}"
    return 1
  fi
  return 0
}
# rtc0 is the profile's battery-backed clock, and the kernel sets the time
# from it. otherwise the detail names the remedy, for the first of:
#   - the clock holds no valid time: it was never set, or lost its cell
#   - it is rtc0, but the kernel did not set the time from it at this boot
#   - it is not rtc0: a PMIC clock holds rtc0, the alias overlay is missing
#   - there is no such clock: its I2C bus is off, or it is not wired
# the last two list every rtc.
appliance_verify_rtc() {
  local platform=$1
  local rtc_name=$(appliance_profile_get "$platform" rtc_name)
  local rtcs=$(appliance_gather_rtcs)
  local rtc_list=$(printf '%s\n' "$rtcs" | paste -sd ';' - | sed 's/;/; /g')
  local rtc0=$(appliance_path /sys/class/rtc/rtc0)
  local name=$(cat "$rtc0/name" 2>/dev/null)
  local hctosys=$(cat "$rtc0/hctosys" 2>/dev/null)
  local rtc0_matches=false
  [ -n "$name" ] && printf '%s\n' "$name" | grep -qE -- "$rtc_name" && rtc0_matches=true
  if [ $rtc0_matches = true ] && [ "$hctosys" = 1 ]; then
    detail="${name%% *} is rtc0, hctosys=1"
    return 0
  fi
  # the profile's clocks, "<rtcN> <driver>", in the order of appliance_gather_rtcs
  local line rtc rtc_device rtc_driver matching='' unset=''
  while IFS= read -r line; do
    [ -z "$line" ] && continue
    rtc=${line%% *}
    rtc_device=$(cat "$(appliance_path "/sys/class/rtc/$rtc")/name" 2>/dev/null)
    if [ -z "$rtc_device" ] || ! printf '%s\n' "$rtc_device" | grep -qE -- "$rtc_name"; then
      continue
    fi
    rtc_driver="$rtc ${rtc_device%% *}"
    matching=${matching:-$rtc_driver}
    [[ "$line" == *" time=unreadable" ]] && unset=${unset:-$rtc_driver}
  done <<< "$rtcs"
  if [ -n "$unset" ]; then
    detail="${unset#* } (${unset%% *}) holds no valid time: never set, or its cell is flat. set the clock once: sudo timedatectl set-time 'YYYY-MM-DD HH:MM:SS UTC', then reboot"
  elif [ $rtc0_matches = true ]; then
    detail="${name%% *} is rtc0, but the kernel did not set the time from it at this boot (hctosys=${hctosys:-?}): reboot"
  elif [ -n "$matching" ]; then
    detail="${matching#* } is ${matching%% *}, not rtc0: the alias overlay is missing (${rtc_list})"
  else
    detail="no rtc matches /${rtc_name}/: no battery-backed rtc, check its I2C bus and wiring (${rtc_list:-no rtc})"
  fi
  return 1
}
# the clock the certificates' dates come from can be trusted, as far as the
# appliance can tell on its own. fails on the first of:
#   - rtc0's time cannot be read: a flat cell, or the clock was never set
#   - the rtc holds local time: it is off by the utc offset whenever the zone
#     is not known yet, and an hour off around every daylight saving change
#   - the system time is before the date of the source sca was built from,
#     which a correct clock cannot be: e.g. a reset or never set clock
#   - rtc0 and the system time disagree: e.g. an rtc that still holds local
#     time from an older image, now read as utc
# a clock that is wrong but plausible, minutes stale, cannot be told from
# inside the box: setting it at commissioning is the control for that.
appliance_verify_rtc_time() {
  # the most rtc0 and the system time may differ, in seconds: with no NTP
  # nothing writes the system time back to rtc0, so the two drift apart by a
  # few seconds a day while the appliance runs
  local max_skew=120
  if ! appliance_gather_rtc_time; then
    detail="rtc0 time unreadable: set the clock"
    return 1
  fi
  appliance_gather_ntp
  if [ -z "$appliance_local_rtc" ]; then
    case "$appliance_ntp_error" in
      "timedatectl not found" | "timedatectl failed"* ) detail=$appliance_ntp_error ;;
      * ) detail="timedatectl did not report LocalRTC" ;;
    esac
    return 1
  fi
  if [ "$appliance_local_rtc" != no ]; then
    detail="rtc in local time (set-local-rtc 0)"
    return 1
  fi
  if [ "$appliance_now_epoch" -lt "$appliance_source_epoch" ]; then
    detail="clock before sca's source $(date -u -d "@${appliance_source_epoch}" +%F)"
    return 1
  fi
  local skew=$((appliance_rtc_epoch - appliance_now_epoch))
  if [ $skew -gt $max_skew ]; then
    detail="rtc0 ${skew}s ahead of system clock"
    return 1
  fi
  if [ $skew -lt -$max_skew ]; then
    detail="rtc0 $((-skew))s behind system clock"
    return 1
  fi
  detail="rtc0 in UTC, ${skew#-}s from system clock"
  return 0
}
# the time does not come from the network
appliance_verify_clock() {
  if ! appliance_gather_ntp; then
    detail=$appliance_ntp_error
    return 1
  fi
  if [ "$appliance_ntp_synced" = yes ]; then
    detail="synchronised by NTP: the time comes from the network"
    return 1
  fi
  if [ "$appliance_ntp" = yes ]; then
    detail="ntp enabled, not synchronised"
  else
    detail="not synchronised by NTP"
  fi
  return 0
}
# the units that would overwrite the rtc's time (fake-hwclock) are masked, or
# not installed
appliance_verify_units() {
  local platform=$1
  local units=$(appliance_profile_get "$platform" masked_units)
  local unit state bad='' count=0
  for unit in $units; do
    count=$((count + 1))
    state=$(appliance_gather_unit_state "$unit")
    case "$state" in
      masked|not-found ) ;;
      * ) bad="${bad:+${bad}, }${unit} is ${state:-unknown}" ;;
    esac
  done
  if [ -n "$bad" ]; then
    detail=$bad
    return 1
  fi
  detail="${count} unit(s) masked or absent"
  return 0
}
# the time the kernel took from rtc0 at boot is not earlier than the end of the
# previous boot, i.e. the clock kept running while the power was off. skipped
# when the journal holds no previous boot, with the first reason that applies:
#   - runtime journal files in /run/log/journal: journald writes there only
#     when it does not persist (or before systemd-journal-flush, long before
#     a login shell), whatever /var/log/journal looks like
#   - /var/log on a zram disk (armbian-ramlog): a persistent journal is still
#     in RAM, and lost at a power cut
#   - otherwise, genuinely the first boot since the journal persists
appliance_verify_power_cut() {
  local rtc0_name=$(cat "$(appliance_path /sys/class/rtc/rtc0/name)" 2>/dev/null)
  if [ -z "$rtc0_name" ]; then
    detail="no rtc0"
    return 1
  fi
  if ! appliance_gather_journal "$rtc0_name"; then
    detail=$appliance_journal_error
    return 1
  fi
  if [ -z "$appliance_previous_boot_epoch" ]; then
    local runtime_journal
    for runtime_journal in "$(appliance_path /run/log/journal)"/*/*.journal*; do
      if [ -e "$runtime_journal" ]; then
        detail="journal is volatile: kept in /run/log/journal"
        return 2
      fi
    done
    local var_log_source=$(findmnt -n -o SOURCE /var/log 2>/dev/null | head -n 1)
    if [[ "$var_log_source" == /dev/zram* ]]; then
      detail="journal is in RAM: /var/log is on zram"
      return 2
    fi
    detail="no previous boot in the journal"
    return 2
  fi
  local behind=$((appliance_previous_boot_epoch - appliance_boot_clock_epoch))
  if [ $behind -gt 0 ]; then
    detail="boot clock ${behind}s behind the previous boot"
    return 1
  fi
  detail="clock kept through power-off"
  return 0
}
# the first-login wizard is not armed and root has a password of its own:
# the module was commissioned (docs/air-gapped-appliance.md 4.8). a locked
# root is fine once the wizard is gone. a /root or /etc/shadow that cannot be
# read fails: it must never read as commissioned
appliance_verify_first_boot() {
  if ! appliance_gather_first_boot; then
    detail=$appliance_first_boot_error
    return 1
  fi
  if [ "$appliance_first_boot_armed" = yes ]; then
    detail="first-login wizard armed (/root/.not_logged_in_yet)"
    return 1
  fi
  if [ "$appliance_root_password" = empty ]; then
    detail="root has no password"
    return 1
  fi
  if [ "$appliance_root_password_expired" = yes ]; then
    detail="root password not set: still the initial one, expired"
    return 1
  fi
  detail="commissioned: no wizard, root password set"
  return 0
}
appliance_verify_help() {
  cat <<'SCA_HELP'

@@@HELP@@@

SCA_HELP
}
