#!/usr/bin/env bash
# claw-convert-proxy — konversi Clawbrowser API key menjadi raw proxy URL.
#
# Pemakaian:
#   claw-convert-proxy <API_KEY> [opsi]
#
# Opsi:
#   -c, --country CC     Kode negara ISO (SG, US, JP, GB, DE, ...)
#   -s, --sid ID         Session ID untuk sticky proxy (IP tetap)
#   -r, --rotating       Rotating proxy (tanpa session ID)
#   -n, --count N        Buat N proxy sekaligus (session ID otomatis)
#       --check          Uji koneksi & tampilkan IP egress
#   -f, --format FMT     Format output: url | json | csv | curl (default: url)
#   -o, --output FILE    Simpan hasil ke file
#   -q, --quiet          Hanya cetak proxy URL (tanpa header)
#   -h, --help           Tampilkan bantuan
#
# Dependensi: curl, jq

set -u

API_BASE="https://api.clawbrowser.ai"
SESSION_ENDPOINT="${API_BASE}/v1/proxy/session"
IP_CHECK_URL="http://ip-api.com/json"
TIMEOUT=15

# --- Warna terminal ---
if [ -t 1 ]; then
  BLUE=$'\033[1;34m'; GREEN=$'\033[1;32m'; YELLOW=$'\033[1;33m'
  RED=$'\033[1;31m'; OFF=$'\033[0m'
else
  BLUE=''; GREEN=''; YELLOW=''; RED=''; OFF=''
fi

log()  { printf '%s==>%s %s\n' "$BLUE" "$OFF" "$*" >&2; }
ok()   { printf '%s  \u2714%s %s\n' "$GREEN" "$OFF" "$*" >&2; }
warn() { printf '%s  !%s %s\n' "$YELLOW" "$OFF" "$*" >&2; }
die()  { printf '%s  \u2718%s %s\n' "$RED" "$OFF" "$*" >&2; exit "${2:-1}"; }

usage() {
  sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Perintah '$1' tidak ditemukan. Install dulu: $2"
}

# Global state
API_KEY=""
COUNTRY=""
SID=""
ROTATING=0
COUNT=1
DO_CHECK=0
FORMAT="url"
OUTPUT=""
QUIET=0

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      -c|--country)  [ $# -ge 2 ] || die "Opsi $1 butuh argumen."; COUNTRY="$2"; shift 2 ;;
      -s|--sid)      [ $# -ge 2 ] || die "Opsi $1 butuh argumen."; SID="$2"; shift 2 ;;
      -r|--rotating) ROTATING=1; shift ;;
      -n|--count)    [ $# -ge 2 ] || die "Opsi $1 butuh argumen."; COUNT="$2"; shift 2 ;;
      --check)       DO_CHECK=1; shift ;;
      -f|--format)   [ $# -ge 2 ] || die "Opsi $1 butuh argumen."; FORMAT="$2"; shift 2 ;;
      -o|--output)   [ $# -ge 2 ] || die "Opsi $1 butuh argumen."; OUTPUT="$2"; shift 2 ;;
      -q|--quiet)    QUIET=1; shift ;;
      -h|--help)     usage; exit 0 ;;
      --)            shift; break ;;
      -*)            die "Opsi tidak dikenal: $1 (lihat --help)" ;;
      *)
        if [ -z "$API_KEY" ]; then
          API_KEY="$1"
        else
          die "Argumen berlebih: $1"
        fi
        shift
        ;;
    esac
  done
  if [ $# -gt 0 ]; then
    if [ -z "$API_KEY" ]; then API_KEY="$1"; shift; fi
    [ $# -eq 0 ] || die "Argumen berlebih: $1"
  fi
  [ -n "$API_KEY" ] || die "API key wajib diisi (lihat --help)."
}

# --- respons API ---
RESP_BODY=""
RESP_CODE=""

fetch_session() {
  local body_file code
  body_file=$(mktemp) || die "Gagal membuat file sementara."
  code=$(curl -sS -m "$TIMEOUT" -o "$body_file" -w '%{http_code}' \
    -H "Authorization: Bearer ${API_KEY}" \
    -H "Accept: application/json" \
    "$SESSION_ENDPOINT" 2>/dev/null) || {
      rm -f "$body_file"
      die "Tidak dapat menghubungi API."
    }
  RESP_BODY=$(cat "$body_file")
  rm -f "$body_file"

  case "$code" in
    200)
      printf '%s' "$RESP_BODY" | jq -e 'type == "object"' >/dev/null 2>&1 \
        || die "Respons API bukan JSON yang valid."
      ;;
    401) die "API key tidak valid atau kedaluwarsa (HTTP 401)." ;;
    429) die "Rate limit terlampaui (HTTP 429). Coba lagi nanti." ;;
    *)   die "Permintaan API gagal (HTTP ${code})." ;;
  esac
}

# --- representasi proxy (5 kolom + country/sid/sticky) ---
P_URL=(); P_SCHEME=(); P_HOST=(); P_PORT=(); P_USER=(); P_PASS=()
P_COUNTRY=(); P_SID=(); P_STICKY=()

json_field() {
  # $1=body $2=key
  printf '%s' "$1" | jq -r --arg k "$2" '.[$k] // empty'
}

build_proxies() {
  local host port base_user password scheme type
  host=$(json_field "$RESP_BODY" host)
  port=$(json_field "$RESP_BODY" port)
  base_user=$(json_field "$RESP_BODY" username)
  password=$(json_field "$RESP_BODY" password)
  type=$(json_field "$RESP_BODY" type)

  [ -n "$host" ] && [ -n "$port" ] && [ -n "$base_user" ] && [ -n "$password" ] \
    || die "Respons API tidak memuat kredensial proxy yang lengkap."

  scheme="${type:-http}"

  # Bersihkan parameter bawaan agar tidak duplikat
  local marker
  for marker in "-country-" "-sid-" "-filter-"; do
    if [[ "$base_user" == *"$marker"* ]]; then
      base_user="${base_user%%$marker*}"
      break
    fi
  done

  local sids=() i s u c_up sid_val
  if [ "$ROTATING" -eq 1 ]; then
    for ((i=1; i<=COUNT; i++)); do sids+=(""); done
  elif [ "$COUNT" -gt 1 ]; then
    for ((i=1; i<=COUNT; i++)); do printf -v s "ses%02d" "$i"; sids+=("$s"); done
  else
    sids+=("${SID:-ses01}")
  fi

  c_up=""
  if [ -n "$COUNTRY" ]; then
    c_up=$(printf '%s' "$COUNTRY" | tr '[:lower:]' '[:upper:]')
  fi

  P_URL=(); P_SCHEME=(); P_HOST=(); P_PORT=(); P_USER=(); P_PASS=()
  P_COUNTRY=(); P_SID=(); P_STICKY=()
  for i in "${!sids[@]}"; do
    sid_val="${sids[$i]}"
    u="$base_user"
    [ -n "$c_up" ] && u="${u}-country-${c_up}"
    [ -n "$sid_val" ] && u="${u}-sid-${sid_val}"

    P_URL+=("${scheme}://${u}:${password}@${host}:${port}")
    P_SCHEME+=("$scheme")
    P_HOST+=("$host")
    P_PORT+=("$port")
    P_USER+=("$u")
    P_PASS+=("$password")
    P_COUNTRY+=("$c_up")
    P_SID+=("$sid_val")
    if [ -n "$sid_val" ]; then P_STICKY+=("true"); else P_STICKY+=("false"); fi
  done
}

check_egress() {
  # $1=proxy url; prints JSON or empty on failure
  curl -sS -m "$TIMEOUT" --proxy "$1" -A "curl/8.0.0" "$IP_CHECK_URL" 2>/dev/null
}

render() {
  local i n=${#P_URL[@]}
  case "$FORMAT" in
    url)
      for ((i=0; i<n; i++)); do printf '%s\n' "${P_URL[$i]}"; done
      ;;
    json)
      # Bangun array JSON lewat jq agar escaping aman.
      local jq_arr='[]' c sid sticky
      for ((i=0; i<n; i++)); do
        if [ -n "${P_COUNTRY[$i]}" ]; then c=$(jq -n --arg v "${P_COUNTRY[$i]}" '$v'); else c='null'; fi
        if [ -n "${P_SID[$i]}" ]; then sid=$(jq -n --arg v "${P_SID[$i]}" '$v'); else sid='null'; fi
        sticky="${P_STICKY[$i]}"
        jq_arr=$(printf '%s' "$jq_arr" | jq \
          --arg url "${P_URL[$i]}" \
          --arg scheme "${P_SCHEME[$i]}" \
          --arg host "${P_HOST[$i]}" \
          --argjson port "${P_PORT[$i]}" \
          --arg username "${P_USER[$i]}" \
          --arg password "${P_PASS[$i]}" \
          --argjson country "$c" \
          --argjson sid "$sid" \
          --argjson sticky "$sticky" \
          '. + [{url:$url, scheme:$scheme, host:$host, port:$port, username:$username, password:$password, country:$country, sid:$sid, sticky:$sticky}]')
      done
      printf '%s\n' "$jq_arr" | jq .
      ;;
    csv)
      if [ "$QUIET" -eq 0 ]; then
        printf 'url,host,port,username,password,country,sid,sticky\n'
      fi
      for ((i=0; i<n; i++)); do
        printf '%s,%s,%s,%s,%s,%s,%s,%s\n' \
          "${P_URL[$i]}" "${P_HOST[$i]}" "${P_PORT[$i]}" "${P_USER[$i]}" \
          "${P_PASS[$i]}" "${P_COUNTRY[$i]}" "${P_SID[$i]}" "${P_STICKY[$i]}"
      done
      ;;
    curl)
      for ((i=0; i<n; i++)); do
        printf 'curl -x "%s" https://ipinfo.io/json\n' "${P_URL[$i]}"
      done
      ;;
    *)
      die "Format tidak dikenal: $FORMAT"
      ;;
  esac
}

main() {
  parse_args "$@"
  require_cmd curl "apt install curl"
  require_cmd jq "apt install jq"

  case "$COUNT" in
    ''|*[!0-9]*) die "--count harus angka minimal 1." ;;
  esac
  [ "$COUNT" -ge 1 ] || die "--count minimal 1."
  if [ "$ROTATING" -eq 1 ] && [ -n "$SID" ]; then
    die "--rotating dan --sid tidak dapat digabung."
  fi
  if [ "$COUNT" -gt 1 ] && [ -n "$SID" ]; then
    die "--sid tidak dapat digabung dengan --count (session ID dibuat otomatis)."
  fi
  case "$FORMAT" in
    url|json|csv|curl) ;;
    *) die "Format tidak dikenal: $FORMAT" ;;
  esac

  [ "$QUIET" -eq 1 ] || log "Mengambil kredensial proxy..."

  fetch_session
  build_proxies

  local n=${#P_URL[@]}
  if [ "$QUIET" -eq 0 ]; then
    local mode="sticky" target="auto"
    [ "$ROTATING" -eq 1 ] && mode="rotating"
    [ -n "$COUNTRY" ] && target=$(printf '%s' "$COUNTRY" | tr '[:lower:]' '[:upper:]')
    ok "${n} proxy dibuat (mode: ${mode}, negara: ${target})"
    if [ "$ROTATING" -eq 1 ]; then
      warn "Rotating proxy mengubah IP setiap request; hindari untuk sesi login."
    fi
  fi

  if [ "$DO_CHECK" -eq 1 ]; then
    [ "$QUIET" -eq 1 ] || log "Menguji IP egress..."
    local failed=0 i info ip city cc isp masked
    for ((i=0; i<n; i++)); do
      info=$(check_egress "${P_URL[$i]}")
      masked="${P_SCHEME[$i]}://${P_USER[$i]}:***@${P_HOST[$i]}:${P_PORT[$i]}"
      if [ -z "$info" ] || ! printf '%s' "$info" | jq -e 'type == "object"' >/dev/null 2>&1; then
        warn "[$((i+1))/${n}] Gagal terhubung: ${masked}"
        failed=$((failed+1))
        continue
      fi
      ip=$(printf '%s' "$info" | jq -r '.query // "?"')
      city=$(printf '%s' "$info" | jq -r '.city // "?"')
      cc=$(printf '%s' "$info" | jq -r '.countryCode // "?"')
      isp=$(printf '%s' "$info" | jq -r '.isp // "?"')
      ok "[$((i+1))/${n}] ${ip} (${city}, ${cc}) - ${isp}"
    done
    [ "$failed" -eq "$n" ] && die "Semua proxy gagal diuji."
    [ "$failed" -gt 0 ] && warn "${failed} dari ${n} proxy gagal diuji."
  fi

  local out
  out=$(render)

  if [ -n "$OUTPUT" ]; then
    printf '%s\n' "$out" > "$OUTPUT" 2>/dev/null || die "Gagal menulis file: ${OUTPUT}"
    ok "Tersimpan: ${OUTPUT}"
  else
    printf '%s\n' "$out"
  fi
  return 0
}

trap 'printf "\n" >&2; die "Dibatalkan." 130' INT
main "$@"
