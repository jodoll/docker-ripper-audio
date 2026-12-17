#!/bin/bash

# Wrapper around cdparanoia that enforces a per-track wall-clock timeout.
# abcde calls the reader once per track; without this, a damaged disc or a
# stuck drive can keep cdparanoia busy far longer than its retry count
# suggests (the retry counter resets on partial progress and a single
# device read can block for a long time).
#
# Pass 1 (full speed): timeout scales with the track length, using the TOC
# from cd-discid, via PASS1_TIMEOUT_PERCENT (default 67% of playing time,
# so a 3 minute track gets about 2 minutes) and PASS1_TIMEOUT_MIN. A fixed
# PASS1_TIMEOUT in seconds overrides the calculation.
# Passes 2 and 3 (low speed): fixed cap from PASS2_TIMEOUT/PASS3_TIMEOUT so
# a hanging drive does not block the whole rip forever.

PASS1_TIMEOUT_PERCENT_DEFAULT=67
PASS1_TIMEOUT_MIN_DEFAULT=30
PASS1_TIMEOUT_FALLBACK=600
PASS2_TIMEOUT_DEFAULT=1800
PASS3_TIMEOUT_DEFAULT=900
QUERY_TIMEOUT=60
CDPARANOIA_BIN=/usr/bin/cdparanoia

device=/dev/sr0
span=""
query=0
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
   case "${args[i]}" in
      -Q|--query)
         query=1
         ;;
      -d)
         ((i++))
         device="${args[i]}"
         ;;
      -d?*)
         device="${args[i]#-d}"
         ;;
   esac
done
if (( ! query )) && (( ${#args[@]} >= 2 )); then
   span="${args[${#args[@]}-2]}"
fi

pass="${RIPPER_PASS:-1}"
if (( query )); then
   timeout_secs="${QUERY_TIMEOUT}"
elif [[ "${pass}" == "2" || "${pass}" == "3" ]]; then
   timeout_secs="${RIPPER_PASS_TIMEOUT:-}"
   if [[ ! "${timeout_secs}" =~ ^[0-9]+$ ]] || (( 10#${timeout_secs} <= 0 )); then
      if [[ "${pass}" == "3" ]]; then
         timeout_secs="${PASS3_TIMEOUT_DEFAULT}"
      else
         timeout_secs="${PASS2_TIMEOUT_DEFAULT}"
      fi
   fi
elif [[ "${RIPPER_PASS1_TIMEOUT:-}" =~ ^[0-9]+$ ]] && (( 10#${RIPPER_PASS1_TIMEOUT} > 0 )); then
   timeout_secs=$((10#${RIPPER_PASS1_TIMEOUT}))
else
   percent="${RIPPER_PASS1_TIMEOUT_PERCENT:-${PASS1_TIMEOUT_PERCENT_DEFAULT}}"
   [[ "${percent}" =~ ^[0-9]+$ ]] || percent="${PASS1_TIMEOUT_PERCENT_DEFAULT}"
   floor="${RIPPER_PASS1_TIMEOUT_MIN:-${PASS1_TIMEOUT_MIN_DEFAULT}}"
   [[ "${floor}" =~ ^[0-9]+$ ]] || floor="${PASS1_TIMEOUT_MIN_DEFAULT}"

   track=""
   if [[ "${span}" =~ ^[0-9]+$ ]]; then
      track=$((10#${span}))
   fi
   frames=""
   if [[ -n "${track}" ]]; then
      mbinfo=$(cd-discid --musicbrainz "${device}" 2>/dev/null) || mbinfo=""
      if [[ -n "${mbinfo}" ]]; then
         read -r ntrk offs <<<"${mbinfo}"
         read -r -a toc <<<"${offs}"
         if [[ "${ntrk}" =~ ^[0-9]+$ ]] \
            && (( track >= 1 && track <= ntrk && track < ${#toc[@]} )); then
            frames=$(( toc[track] - toc[track - 1] ))
         fi
      fi
   fi
   if [[ "${frames}" =~ ^[0-9]+$ ]] && (( frames > 0 )); then
      # frames / 75 = playing seconds; percent is applied to that.
      timeout_secs=$(( (frames * percent + 7500 - 1) / 7500 ))
      (( timeout_secs < 10#${floor} )) && timeout_secs=$((10#${floor}))
      (( timeout_secs < 1 )) && timeout_secs=1
   else
      timeout_secs="${PASS1_TIMEOUT_FALLBACK}"
   fi
fi

timeout --foreground --kill-after=5s "${timeout_secs}s" "${CDPARANOIA_BIN}" "$@"
rc=$?
if (( rc == 124 || rc == 137 )); then
   if (( query )); then
      label="TOC query"
   else
      label="track ${span:-unknown}"
   fi
   printf '%s : cdparanoia %s timed out after %ss (pass %s), aborting read.\n' \
      "$(date "+%d.%m.%Y %T")" "${label}" "${timeout_secs}" "${pass}" >&2
fi
exit "${rc}"
