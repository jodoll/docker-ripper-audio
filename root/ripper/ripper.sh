#!/bin/bash

# UTF-8 locale so case conversion handles umlauts (e.g. HÖRBUCH -> hörbuch)
export LC_ALL=C.UTF-8

RIPPER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOGFILE="${LOG_FILE:-${RIPPER_DIR}/Ripper.log}"
# The log is read back (line offsets, skip summary), so it must exist.
: >>"${LOGFILE}" 2>/dev/null || true

# Startup Info
printf "%s : Starting Ripper. Optical Discs will be detected and ripped within 60 seconds.\n" "$(date "+%d.%m.%Y %T")"

# Set default values for configuration options if not already set
: "${EJECTENABLED:=true}"
: "${STORAGE_CD:=/out/Ripper/CD}"
: "${DRIVE:=/dev/sr0}"
: "${BAD_THRESHOLD:=5}"
: "${DEBUG:=false}"
: "${SEPARATERAWFINISH:=false}"
: "${TIMESTAMPPREFIX:=false}"
: "${FILEUSER:=nobody}"
: "${FILEGROUP:=users}"
: "${FILEMODE:=g+rw}"
: "${RIPMODE:=auto}"
: "${ABCDE_MUSIC_OUTPUTTYPE:=flac}"
: "${ABCDE_AUDIOBOOK_OUTPUTTYPE:=mp3}"
# gnudb (CDDB) endpoint for the disc lookups. gnudb's access policy asks
# for a valid-looking email in the hello string ("hello=user+host+client+
# version"): user+host form the address, the client/version identify the
# app. Users set their own email; a value without @ is used as a username
# paired with the container's hostname. Client/version stay descriptive.
: "${CDDB_URL:=http://gnudb.gnudb.org/~cddb/cddb.cgi}"
: "${MB_USERAGENT:=docker-ripper-audio/0.1 (https://github.com/jodoll/docker-ripper)}"
# Cache for MusicBrainz lookup responses, one JSON file per disc id.
# Successful lookups are stored and reused, so re-inserting a disc does
# not query MusicBrainz again. Settable to a path under the output tree
# to inspect and prune it alongside the media (use a dot-dir there so
# library scanners ignore it). $HOME survives container restarts but is
# recreated when the image is upgraded; /config may be read-only.
: "${MB_CACHE_DIR:=${HOME}/.cache/docker-ripper/mb}"
: "${CDDB_EMAIL:=ripper}"
email_user="${CDDB_EMAIL%%@*}"
email_host="${CDDB_EMAIL#*@}"
[[ "${CDDB_EMAIL}" == "${email_host}" ]] && email_host="$(hostname)"
CDDB_HELLO="${email_user}+${email_host}+docker-ripper-audio+1"

# Scratchy disc handling: pass 1 reads at full speed and aborts a failed
# track; pass 2 retries it at PASS2_SPEED x with more retry cycles and
# aborts again; pass 3 retries at PASS3_SPEED x with fewer retries, skips
# unreadable sectors (zero filled) and reports them in a summary.
# Each pass is bounded by a per-track wall-clock timeout (see
# ripper-reader.sh): pass 1 scales with the track length (configurable
# percentage, floor and fixed override); passes 2 and 3 use fixed caps.
: "${PASS1_RETRIES:=10}"
: "${PASS1_TIMEOUT_PERCENT:=67}"
: "${PASS1_TIMEOUT_MIN:=30}"
: "${PASS1_TIMEOUT:=}"
: "${PASS2_SPEED:=4}"
: "${PASS2_RETRIES:=10}"
: "${PASS2_RETRIES_AUDIOBOOK:=5}"
: "${PASS2_TIMEOUT:=1800}"
: "${PASS3_SPEED:=4}"
: "${PASS3_RETRIES:=5}"
: "${PASS3_TIMEOUT:=900}"
# Print the values of configuration options if DEBUG is enabled
if [[ "$DEBUG" == true ]]; then
   printf "SEPARATERAWFINISH: %s\n" "$SEPARATERAWFINISH"
   printf "EJECTENABLED: %s\n" "$EJECTENABLED"
   printf "TIMESTAMPPREFIX: %s\n" "$TIMESTAMPPREFIX"
   printf "STORAGE_CD: %s\n" "$STORAGE_CD"
   printf "DRIVE: %s\n" "$DRIVE"
   printf "BAD_THRESHOLD: %s\n" "$BAD_THRESHOLD"
   printf "DEBUG: %s\n" "$DEBUG"
   printf "FILEUSER: %s\n" "$FILEUSER"
   printf "FILEGROUP: %s\n" "$FILEGROUP"
   printf "FILEMODE: %s\n" "$FILEMODE"
   printf "RIPMODE: %s\n" "$RIPMODE"
   printf "ABCDE_MUSIC_OUTPUTTYPE: %s\n" "$ABCDE_MUSIC_OUTPUTTYPE"
   printf "ABCDE_AUDIOBOOK_OUTPUTTYPE: %s\n" "$ABCDE_AUDIOBOOK_OUTPUTTYPE"
   printf "CDDB_URL: %s\n" "$CDDB_URL"
   printf "CDDB_EMAIL: %s\n" "$CDDB_EMAIL"
   printf "CDDB_HELLO: %s\n" "$CDDB_HELLO"
   printf "MB_CACHE_DIR: %s\n" "$MB_CACHE_DIR"
   printf "PASS1_RETRIES: %s\n" "$PASS1_RETRIES"
   printf "PASS1_TIMEOUT_PERCENT: %s\n" "$PASS1_TIMEOUT_PERCENT"
   printf "PASS1_TIMEOUT_MIN: %s\n" "$PASS1_TIMEOUT_MIN"
   printf "PASS1_TIMEOUT: %s\n" "${PASS1_TIMEOUT:-auto}"
   printf "PASS2_SPEED: %s\n" "$PASS2_SPEED"
   printf "PASS2_RETRIES: %s\n" "$PASS2_RETRIES"
   printf "PASS2_RETRIES_AUDIOBOOK: %s\n" "$PASS2_RETRIES_AUDIOBOOK"
   printf "PASS2_TIMEOUT: %s\n" "$PASS2_TIMEOUT"
   printf "PASS3_SPEED: %s\n" "$PASS3_SPEED"
   printf "PASS3_RETRIES: %s\n" "$PASS3_RETRIES"
   printf "PASS3_TIMEOUT: %s\n" "$PASS3_TIMEOUT"
fi

BAD_RESPONSE=0
DISC_TYPE=""
OUTPUT_FORMAT=""
# Define the drive types and patterns to match against the output of setcd -i
declare -A DRIVE_TYPE_PATTERNS=(
   [empty]='No disc is inserted'
   [open]='CD tray is open'
   [loading]='not ready'
   [audio]='(audio disc|mixed type CD .*audio)'
)

debug_log() {
   if [[ "$DEBUG" == true ]]; then
      printf "[DEBUG] %s: %s\n" "$(date "+%d.%m.%Y %T")" "$1"
   fi
}

get_timestamp() {
   echo "$(date "+%Y%m%d_%H%M%S")"
}

get_disc_directory() {
   local storage_root="$1"
   local disc_label="$2"
   local timestamp_prefix="$3"
   local disc_directory=""

   if [[ "$TIMESTAMPPREFIX" == "true" ]]; then
      disc_directory="${storage_root}/$(get_timestamp)_${disc_label}"
   else
      disc_directory="${storage_root}/${disc_label}"
   fi

   echo "$disc_directory"
}

cleanup_tmp_files() {
   debug_log "Cleaning up temporary files."
   local tmp_dir="/tmp"
   cd "$tmp_dir" || exit
   rm -rf ./*.tmp 2>/dev/null
   cd - || exit
   debug_log "Temporary file cleanup completed."
}

check_disc() {
   debug_log "Checking disc."
   INFO=$(setcd -i $DRIVE | tail -n +2 | head -n 1)
   debug_log "INFO: $INFO"
   DISC_TYPE="" # Clear previous disc type value

   for TYPE in "${!DRIVE_TYPE_PATTERNS[@]}"; do
      PATTERN=${DRIVE_TYPE_PATTERNS[$TYPE]}
      if echo "$INFO" | grep -E -q "$PATTERN"; then
         DISC_TYPE=$TYPE
         debug_log "Detected disc type: $DISC_TYPE"
         break
      fi
   done

   if [[ -z "$DISC_TYPE" ]]; then
      printf "%s : Unexpected setcd output: %s\n" "$(date "+%d.%m.%Y %T")" "$INFO"
      debug_log "Unexpected setcd output."
      ((BAD_RESPONSE++))
   else
      BAD_RESPONSE=0
   fi
}

# MusicBrainz disc id for the inserted disc, computed locally with
# abcde's helper (the same calcid command abcde's cue path uses):
# cd-discid --musicbrainz prints the track count, the frame offsets
# (150-based) and the lead-out sector, and calcid hashes them with the
# lead-in 0, since the offsets already include the standard lead-in.
# Empty output (no disc, missing helper): the caller falls back to gnudb.
mb_discid() {
   local mbinfo ntracks offsets_rest leadout
   mbinfo=$(cd-discid --musicbrainz "${DRIVE}" 2>/dev/null) || return 1
   [[ -z "${mbinfo}" ]] && return 1
   read -r ntracks offsets_rest <<<"${mbinfo}"
   leadout="${offsets_rest##* }"
   offsets_rest="${offsets_rest% *}"
   abcde-musicbrainz-tool --command calcid \
      --discinfo 1 "${ntracks}" 0 "${leadout}" ${offsets_rest} 2>/dev/null
}

# curl for the two MusicBrainz requests (disc lookup and Cover Art
# Archive): both services answer 503 (busy) under load, so those are
# retried with an exponential backoff of 5, 15, 45 and 135 s (five
# attempts total). Any other failure fails fast like plain curl, so the
# existing fallbacks (gnudb, glyrc, retry on the next disc insertion)
# apply unchanged. Prints the body on success, nothing and a non-zero
# status otherwise.
mb_curl() {
   local maxtime="$1" url="$2" attempt body code delay
   shift 2
   for attempt in 1 2 3 4 5; do
      body=$(curl -s --max-time "${maxtime}" -w '\n%{http_code}' \
         -A "${MB_USERAGENT}" "$@" "${url}" 2>/dev/null)
      code="${body##*$'\n'}"
      if [[ "${code}" == 503 && "${attempt}" -lt 5 ]]; then
         delay=$(( 5 * 3 ** (attempt - 1) ))
         printf "%s : MusicBrainz: server busy (503), retrying in %ss.\n" \
            "$(date "+%d.%m.%Y %T")" "${delay}" >&2
         sleep "${delay}"
      elif [[ "${code}" =~ ^2 ]]; then
         printf '%s' "${body%$'\n'*}"
         return 0
      else
         return 1
      fi
   done
   return 1
}

# Determine the disc kind: audiobook or music CD.
# RIPMODE pins it; otherwise auto-detect via gnudb (CDDB): audiobooks are
# usually filed under the 'spokenword' category or carry matching title
# keywords. Fallback on any lookup failure: audio.
detect_disc_kind() {
   case "${RIPMODE}" in
      audio|audiobook)
         echo "${RIPMODE}"
         return
         ;;
   esac

   local info discid ntracks offsets query response categories match title genre entry
   info=$(cd-discid "${DRIVE}" 2>/dev/null)
   if [[ -z "${info}" ]]; then
      printf "%s : CDDB lookup: cd-discid failed, assuming audio.\n" "$(date "+%d.%m.%Y %T")" >&2
      echo "audio"
      return
   fi
   read -r discid ntracks offsets <<< "${info}"

   # MusicBrainz first: release group types are a closed vocabulary
   # (Audiobook, Spokenword, Drama, ...), so a disc match classifies
   # definitively. The response carries the full release data: prepare_mb_tags
   # also seeds abcde's local CDDB cache from it for tagging. Responses are
   # cached per disc id (MB_CACHE_DIR) and reused, so re-inserting a disc
   # does not query MusicBrainz again. No match or lookup failure: gnudb
   # decides as before.
   local mbdiscid mb_cache mb_response mb_count mb_types
   mbdiscid=$(mb_discid)
   if [[ -n "${mbdiscid}" ]]; then
      mb_cache="${MB_CACHE_DIR}/${mbdiscid}.json"
      if [[ -s "${mb_cache}" ]]; then
         printf "%s : MusicBrainz: cached response reused for %s.\n" "$(date "+%d.%m.%Y %T")" "${mbdiscid}" >&2
         mb_response=$(cat "${mb_cache}")
      else
         printf "%s : MusicBrainz query: discid=%s\n" "$(date "+%d.%m.%Y %T")" "${mbdiscid}" >&2
         mb_response=$(mb_curl 15 \
            "https://musicbrainz.org/ws/2/discid/${mbdiscid}?inc=artists+artist-credits+recordings+release-groups&fmt=json")
         # only successful lookups get cached: an empty body (server busy,
         # unreachable) must be retried on the next insertion
         if [[ -n "${mb_response}" ]]; then
            mkdir -p "${MB_CACHE_DIR}" 2>/dev/null \
               && printf '%s\n' "${mb_response}" >"${mb_cache}" 2>/dev/null
         fi
      fi
      mb_count=$(echo "${mb_response}" | jq -r '.releases | length' 2>/dev/null)
      if [[ "${mb_count}" =~ ^[0-9]+$ ]] && [[ "${mb_count}" -gt 0 ]]; then
         mb_types=$(echo "${mb_response}" | jq -r '.releases[]?."release-group"?."secondary-types"[]?' 2>/dev/null | sort -u | tr '\n' ',')
         printf "%s : MusicBrainz release types: %s\n" "$(date "+%d.%m.%Y %T")" "${mb_types%,}" >&2
         if [[ "${mb_types,,}" =~ (audiobook|audio drama|spokenword|drama|interview) ]]; then
            echo "audiobook"
            return
         fi
         echo "audio"
         return
      fi
      printf "%s : MusicBrainz: no disc match, trying gnudb.\n" "$(date "+%d.%m.%Y %T")" >&2
   else
      printf "%s : MusicBrainz: disc id unavailable, trying gnudb.\n" "$(date "+%d.%m.%Y %T")" >&2
   fi

   query="${CDDB_URL}?cmd=cddb+query+${discid}+${ntracks}+${offsets// /+}&hello=${CDDB_HELLO}&proto=6"
   printf "%s : CDDB query: %s\n" "$(date "+%d.%m.%Y %T")" "${query}" >&2
   response=$(curl -sf --max-time 15 "${query}" 2>/dev/null)
   if [[ -z "${response}" ]]; then
      printf "%s : CDDB lookup: no response, assuming audio.\n" "$(date "+%d.%m.%Y %T")" >&2
      echo "audio"
      return
   fi
   printf "%s : CDDB response: %s\n" "$(date "+%d.%m.%Y %T")" "${response}" >&2

   # match lines look like: "200 <category> <discid> <artist> / <title>"
   categories=$(echo "${response}" | awk '/^(200|210|211) /{print $2}')
   if echo "${categories}" | grep -q "^spokenword$"; then
      echo "audiobook"
      return
   fi

   # the query line already carries the disc title ("... <artist> / <title>"):
   # when it matches the audiobook keywords no entry fetch is needed
   match_title=$(echo "${response}" | awk '/^(200|210|211) /{$1=$2=$3=""; sub(/^ */, ""); print; exit}')
   if [[ "${match_title,,}" =~ (audiobook|unabridged|spoken|hoerbuch|hörbuch|non-music) ]]; then
      printf "%s : CDDB title: %s\n" "$(date "+%d.%m.%Y %T")" "${match_title}" >&2
      echo "audiobook"
      return
   fi

   # gnudb files non-music titles (audiobooks etc.) under DGENRE=Non-Music:
   # fetch the entry of the first match and check its title and genre
   match=$(echo "${response}" | awk '/^(200|210|211) /{print $2" "$3; exit}')
   if [[ -n "${match}" ]]; then
      match="${match// /+}"
      entry=$(curl -sf --max-time 15 "${CDDB_URL}?cmd=cddb+read+${match}&hello=${CDDB_HELLO}&proto=6" 2>/dev/null)
      title=$(echo "${entry}" | grep -m1 -i "^DTITLE=")
      genre=$(echo "${entry}" | grep -m1 -i "^DGENRE=")
      printf "%s : CDDB title: %s\n" "$(date "+%d.%m.%Y %T")" "${title:-none}" >&2
      printf "%s : CDDB genre: %s\n" "$(date "+%d.%m.%Y %T")" "${genre:-none}" >&2
      title="${title,,}"
      genre="${genre,,}"
      if [[ "${title}" =~ (audiobook|unabridged|spoken|hoerbuch|hörbuch|non-music) ]] \
         || [[ "${genre}" =~ (audiobook|unabridged|spoken|hoerbuch|hörbuch|non-music) ]]; then
         echo "audiobook"
         return
      fi
   fi

   echo "audio"
}

# Seed abcde's local CDDB cache with a tagging entry converted from the
# cached MusicBrainz response, so abcde names and tags the disc offline
# (CDDBUSELOCAL=y in abcde.conf) instead of querying gnudb: the service
# that identified the disc also provides its metadata. The pristine
# abcde-musicbrainz-tool does the conversion against the cached response,
# served by the WebService::MusicBrainz shim (installed under
# /usr/share/perl5, reading RIPPER_MB_JSON). The entry is stored under the
# CDDB disc id, exactly like the entries abcde itself caches
# (CDDBCOPYLOCAL), and any failure leaves abcde's gnudb lookup in place.
prepare_mb_tags() {
   local cddbdiscid="$1" mbdiscid="$2"
   [[ -n "${mbdiscid}" ]] || return 0
   local mb_cache nrel workdir entry
   mb_cache="${MB_CACHE_DIR}/${mbdiscid}.json"
   [[ -s "${mb_cache}" ]] || return 0
   nrel=$(jq -r '.releases | length' "${mb_cache}" 2>/dev/null)
   [[ "${nrel}" =~ ^[0-9]+$ ]] && [[ "${nrel}" -gt 0 ]] || return 0
   workdir=$(mktemp -d) || return 0
   if RIPPER_MB_JSON="${mb_cache}" \
      abcde-musicbrainz-tool --command data --discid "${mbdiscid}" \
         --workdir "${workdir}" --start 0 >>"${LOGFILE}" 2>&1 \
      && [[ -s "${workdir}/cddbread.1" ]]; then
      mkdir -p "${HOME}/.cddb" 2>/dev/null
      entry="${HOME}/.cddb/${cddbdiscid}"
      if cp "${workdir}/cddbread.1" "${entry}" 2>/dev/null; then
         printf "%s : MusicBrainz: tagging entry seeded from cached response (%s).\n" "$(date "+%d.%m.%Y %T")" "${entry}" >&2
      fi
   else
      printf "%s : MusicBrainz: tag conversion failed, abcde will use gnudb.\n" "$(date "+%d.%m.%Y %T")" >&2
   fi
   rm -rf "${workdir}"
}

# Fetch the front cover of the identified release from the Cover Art
# Archive (the MBID is in the cached lookup response) and export its
# path as RIPPER_COVER; abcde.conf's post_encode then prefers it over
# glyrc results when embedding. One request per release ever: covers
# are cached next to the MusicBrainz responses. A missing or failed
# cover simply leaves RIPPER_COVER unset (glyrc fallback stays).
fetch_mb_cover() {
   local mbdiscid="$1"
   [[ -n "${mbdiscid}" ]] || return 0
   local mb_cache mbid cover_dir cover magic size tmpfile
   mb_cache="${MB_CACHE_DIR}/${mbdiscid}.json"
   [[ -s "${mb_cache}" ]] || return 0
   mbid=$(jq -r '.releases[0].id' "${mb_cache}" 2>/dev/null)
   [[ "${mbid}" =~ ^[0-9a-f-]{36}$ ]] || return 0
   cover_dir="${MB_CACHE_DIR}/art"
   cover="${cover_dir}/${mbid}.jpg"
   if [[ ! -s "${cover}" ]]; then
      tmpfile="${cover_dir}/.${mbid}.tmp"
      mkdir -p "${cover_dir}" 2>/dev/null || return 0
      mb_curl 30 "https://coverartarchive.org/release/${mbid}/front" -L -o "${tmpfile}" \
         || { rm -f "${tmpfile}"; return 0; }
      # accept real images only (jpeg/png/gif/webp), at least 1 kB: error
      # pages are the usual junk otherwise
      size=$(wc -c 2>/dev/null <"${tmpfile}" || echo 0)
      magic=$(head -c 4 "${tmpfile}" 2>/dev/null | od -An -tx1 | tr -d ' \n')
      if [[ "${size}" -lt 1024 ]] \
         || [[ "${magic}" != ffd8ff* && "${magic}" != 89504e47 \
            && "${magic}" != 47494638 && "${magic}" != 52494646 ]]; then
         rm -f "${tmpfile}"
         return 0
      fi
      mv "${tmpfile}" "${cover}"
   fi
   export RIPPER_COVER="${cover}"
   printf "%s : MusicBrainz: cover available (%s).\n" "$(date "+%d.%m.%Y %T")" "${cover}" >&2
}

# Rip the given tracks with the given pass conf (reader speed/retry
# behavior). $2 is an optional track list; empty means the disc.
# abcde must not eject the disc: ripper ejects after the whole ladder.
rip_tracks() {
   /usr/bin/abcde -d "${DRIVE}" -c "${RIPPER_DIR}/abcde.conf" -c "$1" -N -l -o "${OUTPUT_FORMAT}" ${2:+$2} >>"${LOGFILE}" 2>&1
}

# Print the track number of the first failed read logged after line $1.
# abcde lists such failures at the end of a run as "readtrack-N: ...".
parse_failed_track() {
   tail -n "+$(( $1 + 1 ))" "${LOGFILE}" 2>/dev/null \
      | grep -oE "read(track|encodetrack)-[0-9]+:" | head -n 1 | grep -oE "[0-9]+"
}

# Echo "track sector" pairs for skipped sectors logged between lines $1 and $2.
# Tracks are taken from the last "Grabbing track N" line before the skip event.
collect_skips() {
   local line track="" count=$(( $2 > $1 ? $2 - $1 : 0 ))
   tail -n "+$(( $1 + 1 ))" "${LOGFILE}" 2>/dev/null | head -n "${count}" | while read -r line; do
      if [[ "${line}" == "Grabbing track "* ]]; then
         track="${line#Grabbing track }"
         track="${track%%:*}"
         track="${track%%...}"
      elif [[ "${line}" == "##: "*"[skip] @ "* ]]; then
         echo "${track} ${line##*@ }"
      fi
   done
}

# Report the skipped sectors of the final rip, grouped per track.
summarize_skips() {
   [[ -z "${SKIP_EVENTS//[$' \n']/}" ]] && return 0
   local track sector line
   local -A by_track
   while read -r track sector; do
      [[ -z "${sector}" ]] && continue
      by_track[${track}]="${by_track[${track}]:+${by_track[${track}]} }${sector}"
   done <<<"${SKIP_EVENTS}"
   printf "%s : WARNING: This rip contains skipped (unreadable) sectors:\n" "$(date "+%d.%m.%Y %T")"
   for track in $(echo "${!by_track[@]}" | tr ' ' '\n' | sort -n); do
      line="Track ${track:-unknown}: skipped sector(s) at:${by_track[${track}]// /, }"
      printf "%s : %s\n" "$(date "+%d.%m.%Y %T")" "${line}"
      echo "${line}" >>"${LOGFILE}"
   done
}

handle_cd_disc() {
   local disc_info="$1"
   debug_log "Handling CD disc."

   local kind pass2_retries
   kind=$(detect_disc_kind)
   case "${kind}" in
      audiobook)
         OUTPUT_FORMAT="${ABCDE_AUDIOBOOK_OUTPUTTYPE}"
         pass2_retries="${PASS2_RETRIES_AUDIOBOOK}"
         printf "%s : CD detected: Audiobook, saving as ${OUTPUT_FORMAT}\n" "$(date "+%d.%m.%Y %T")"
         ;;
      *)
         # the audio classification is also the fallback for discs the
         # lookup could not pin down, which may be audiobooks: rip both
         OUTPUT_FORMAT="${ABCDE_MUSIC_OUTPUTTYPE},${ABCDE_AUDIOBOOK_OUTPUTTYPE}"
         pass2_retries="${PASS2_RETRIES}"
         printf "%s : CD detected: Music, saving as ${OUTPUT_FORMAT}\n" "$(date "+%d.%m.%Y %T")"
         ;;
   esac
   debug_log "Disc kind: ${kind}, output format: ${OUTPUT_FORMAT}"

   # Pass confs override the reader behavior from abcde.conf. abcde stops
   # reading at the first track it cannot read, so failed tracks are
   # retried alone at low speed (pass 2, aborting on skip), then retried
   # at low speed once more skipping unreadable sectors (pass 3), and the
   # remaining tracks are read at full speed again.
   local pass1_conf="${RIPPER_DIR}/ripper-pass1.conf"
   local pass2_conf="${RIPPER_DIR}/ripper-pass2.conf"
   local pass3_conf="${RIPPER_DIR}/ripper-pass3.conf"
   local reader="/ripper/ripper-reader.sh"
   cat >"${pass1_conf}" <<EOF
CDPARANOIA="${reader}"
CDPARANOIAOPTS="--never-skip=${PASS1_RETRIES} --abort-on-skip --stderr-progress"
export RIPPER_PASS=1
export RIPPER_PASS1_TIMEOUT_PERCENT="${PASS1_TIMEOUT_PERCENT}"
export RIPPER_PASS1_TIMEOUT_MIN="${PASS1_TIMEOUT_MIN}"
export RIPPER_PASS1_TIMEOUT="${PASS1_TIMEOUT}"
EJECTCD=n
EOF
   cat >"${pass2_conf}" <<EOF
CDPARANOIA="${reader}"
CDPARANOIAOPTS="--never-skip=${pass2_retries} --abort-on-skip --stderr-progress"
CDSPEEDVALUE="${PASS2_SPEED}"
export RIPPER_PASS=2
export RIPPER_PASS_TIMEOUT="${PASS2_TIMEOUT}"
EJECTCD=n
EOF
   cat >"${pass3_conf}" <<EOF
CDPARANOIA="${reader}"
CDPARANOIAOPTS="--never-skip=${PASS3_RETRIES} --stderr-progress"
CDSPEEDVALUE="${PASS3_SPEED}"
export RIPPER_PASS=3
export RIPPER_PASS_TIMEOUT="${PASS3_TIMEOUT}"
EJECTCD=n
EOF

   local info discid ntracks offsets
   info=$(cd-discid "${DRIVE}" 2>/dev/null)
   if [[ -z "${info}" ]]; then
      printf "%s : ERROR: could not read the disc TOC, not ripping.\n" "$(date "+%d.%m.%Y %T")"
      unset RIPPER_DISCID
      return
   fi
   read -r discid ntracks offsets <<<"${info}"
   # Expose the disc id to abcde: when a CDDB lookup fails, abcde.conf
   # appends it to the "Unknown Album" folder name so consecutive unknown
   # discs do not overwrite each other.
   export RIPPER_DISCID="${discid}"

   # If MusicBrainz identified this disc (cached response present), seed
   # abcde's local CDDB cache from it so the rip is named and tagged from
   # MusicBrainz instead of gnudb, and fetch the release's front cover
   # for embedding (see abcde.conf post_encode). The disc id is computed
   # once here and passed to both.
   local mbdiscid
   mbdiscid=$(mb_discid)
   prepare_mb_tags "${discid}" "${mbdiscid}"
   fetch_mb_cover "${mbdiscid}"

   local trackqueue remaining start_line skip_start failed seen t
   SKIP_EVENTS=""
   trackqueue=$(seq 1 "${ntracks}" | tr '\n' ' ')
   trackqueue="${trackqueue% }"

   while [[ -n "${trackqueue}" ]]; do
      printf "%s : Ripping track(s): %s\n" "$(date "+%d.%m.%Y %T")" "${trackqueue// /, }"
      start_line=$(wc -l 2>/dev/null <"${LOGFILE}" || echo 0)
      rip_tracks "${pass1_conf}" "${trackqueue}"
      failed=$(parse_failed_track "${start_line}")

      # no failures or an untrackable failure: the queue is done
      if [[ -z "${failed}" ]] || [[ ! " ${trackqueue} " =~ " ${failed} " ]]; then
         break
      fi

      printf "%s : Track %s could not be read, retrying at %sx speed (pass 2)\n" "$(date "+%d.%m.%Y %T")" "${failed}" "${PASS2_SPEED}"
      skip_start=$(wc -l 2>/dev/null <"${LOGFILE}" || echo 0)
      rip_tracks "${pass2_conf}" "${failed}"
      if [[ -n "$(parse_failed_track "${skip_start}")" ]]; then
         printf "%s : Track %s is still unreadable at %sx speed, retrying at %sx speed and zero-filling skipped sectors (pass 3)\n" "$(date "+%d.%m.%Y %T")" "${failed}" "${PASS2_SPEED}" "${PASS3_SPEED}"
         skip_start=$(wc -l 2>/dev/null <"${LOGFILE}" || echo 0)
         rip_tracks "${pass3_conf}" "${failed}"
         SKIP_EVENTS="${SKIP_EVENTS}
$(collect_skips "${skip_start}" "$(wc -l 2>/dev/null <"${LOGFILE}" || echo 0)")"
         if [[ -n "$(parse_failed_track "${skip_start}")" ]]; then
            printf "%s : ERROR: Track %s is unreadable even at %sx speed, giving up on it.\n" "$(date "+%d.%m.%Y %T")" "${failed}" "${PASS3_SPEED}"
         fi
      fi

      # continue with the tracks after the failed one
      remaining=""
      seen=0
      for t in ${trackqueue}; do
         [[ "${seen}" = 1 ]] && remaining="${remaining} ${t}"
         [[ "${t}" = "${failed}" ]] && seen=1
      done
      trackqueue="${remaining# }"
   done

   summarize_skips

   printf "%s : Completed CD rip.\n" "$(date "+%d.%m.%Y %T")"
   debug_log "Completed CD rip."
   chown -R "$FILEUSER":"$FILEGROUP" "$STORAGE_CD" && chmod -R "$FILEMODE" "$STORAGE_CD"
   debug_log "Changed owner and permissions for: $STORAGE_CD"
}

move_to_finished() {
   local src_path="$1"
   local dst_root="$2"
   if [ "$SEPARATERAWFINISH" = 'true' ]; then
      local finish_path="${dst_root}/finished/"
      mkdir -p "$finish_path"
      local base_name=$(basename "$src_path")
      finish_path+="$base_name"
      debug_log "Moving ${src_path} to finished directory: ${finish_path}"
      mv -v "$src_path" "$finish_path"
      chown -R "$FILEUSER":"$FILEGROUP" "$dst_root" && chmod -R "$FILEMODE" "$dst_root"
      debug_log "Moved $src_path to $finish_path"
   else
      debug_log "SEPARATERAWFINISH is disabled, not moving $src_path"
      chown -R "$FILEUSER":"$FILEGROUP" "$src_path" && chmod -R "$FILEMODE" "$src_path"
      debug_log "Changed owner and permissions for: $src_path"
   fi
}

ejectdisc() {
   if [[ "$EJECTENABLED" == "true" ]]; then
      if eject -v "$DRIVE" &>/dev/null; then
         printf "Ejecting disc Succeeded\n"
         debug_log "Ejecting disc succeeded."
      else
         printf "%s : Ejecting disc Failed. Attempting Alternative Method.\n" "$(date "+%d.%m.%Y %T")" >>"$LOGFILE"
         debug_log "Ejecting disc failed. Attempting alternative method."
         sleep 2
         sdparm --command=unlock "$DRIVE"
         sleep 1
         sdparm --command=eject "$DRIVE"
      fi
   else
      printf "It is now safe to eject.\n"
      debug_log "Ejecting is disabled, waiting for manual eject."
      while true; do
         check_disc
         if [[ "$DISC_TYPE" == "open" || "$DISC_TYPE" == "empty" ]]; then
            break
         fi
         debug_log "Disc still present or drive not open; rechecking in 5 seconds."
         sleep 5
      done
   fi
}

process_disc_type() {
   debug_log "Processing disc type."
   case "$DISC_TYPE" in
   "empty")
      printf "%s : No disc inserted.\n" "$(date "+%d.%m.%Y %T")"
      debug_log "No disc inserted."
      ;;
   "open")
      printf "%s : Disc tray open.\n" "$(date "+%d.%m.%Y %T")"
      debug_log "Disc tray open."
      ;;
   "loading")
      printf "%s : Disc loading.\n" "$(date "+%d.%m.%Y %T")"
      debug_log "Disc loading."
      ;;
   "audio")
      handle_cd_disc "$INFO"
      ;;
   *)
      printf "%s : Disc type not recognized.\n" "$(date "+%d.%m.%Y %T")"
      debug_log "Disc type not recognized."

      ;;
   esac
}

launcher_function() {
   debug_log "Starting main function."
   while true; do
      cleanup_tmp_files
      check_disc
      case "$DISC_TYPE" in
      "empty")
         printf "%s : No disc inserted, checking again in 1 minute.\n" "$(date "+%d.%m.%Y %T")"
         debug_log "No disc inserted, checking again in 1 minute."
         ;;
      "open")
         printf "%s : Disc tray open, checking again in 1 minute.\n" "$(date "+%d.%m.%Y %T")"
         debug_log "Disc tray open, checking again in 1 minute."
         ;;
      "loading")
         printf "%s : Disc loading, checking again in 1 minute.\n" "$(date "+%d.%m.%Y %T")"
         debug_log "Disc loading, checking again in 1 minute."
         ;;
      *)
         if [ "$BAD_RESPONSE" -lt "$BAD_THRESHOLD" ]; then
               process_disc_type
               ejectdisc
         else
            printf "%s : Too many bad responses, checking stopped.\n" "$(date "+%d.%m.%Y %T")"
            debug_log "Too many bad responses, checking stopped."
            ejectdisc
            exit 1
         fi
         ;;
      esac
      sleep 1m # Wait 1 minute before checking for a new disc
   done
}

debug_log "Script start."
launcher_function
