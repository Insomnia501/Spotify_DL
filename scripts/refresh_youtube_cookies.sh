#!/usr/bin/env bash
set -euo pipefail

# Refresh SpotifyDL's YouTube cookies from the dedicated Firefox profile.
# Run as root; browserdesk owns only the temporary working directory.

TARGET="/opt/Spotify_DL/cookies.txt"
WORKDIR="/opt/Spotify_DL/cookie-refresh"
PROFILE="/home/browserdesk/.mozilla/firefox/bbricjhz.default-default"
BROWSER_USER="browserdesk"
YTDLP="/opt/Spotify_DL/venv/bin/yt-dlp"
LOCKFILE="/run/lock/spotifydl-cookie-refresh.lock"

log() { printf '%s %s\n' "$(date -Is)" "$*"; }

mkdir -p "$WORKDIR"
install -d -o "$BROWSER_USER" -g "$BROWSER_USER" -m 700 "$WORKDIR"
install -d -m 755 "$(dirname "$LOCKFILE")"

exec 9>"$LOCKFILE"
if ! flock -n 9; then
    log "refresh already running; exiting"
    exit 0
fi

if [[ ! -x "$YTDLP" ]]; then
    log "yt-dlp not found: $YTDLP"
    exit 1
fi
if [[ ! -d "$PROFILE" ]]; then
    log "Firefox profile not found"
    exit 1
fi
if ! id "$BROWSER_USER" >/dev/null 2>&1; then
    log "browser user not found"
    exit 1
fi

stamp=$(date +%Y%m%d-%H%M%S)
raw_tmp="$WORKDIR/.cookies.raw.$stamp.$$"
tmp="$WORKDIR/.cookies.youtube.$stamp.$$"
cleanup() { rm -f -- "$raw_tmp" "$tmp"; }
trap cleanup EXIT

log "extracting cookies from Firefox profile"
set +e
runuser -u "$BROWSER_USER" -- "$YTDLP" \
    --cookies-from-browser "firefox:$PROFILE" \
    --cookies "$raw_tmp" \
    --skip-download \
    --ignore-errors \
    --no-playlist \
    --no-warnings \
    'https://www.youtube.com/watch?v=WN_PIWkKO5s' \
    >/dev/null 2>"$WORKDIR/.yt-dlp.$$.log"
extract_rc=$?
set -e

if [[ ! -s "$raw_tmp" ]]; then
    log "yt-dlp cookie extraction failed (rc=$extract_rc) and produced no file"
    exit "${extract_rc:-1}"
fi
if ! grep -q '^# Netscape HTTP Cookie File' "$raw_tmp"; then
    log "extraction produced an invalid Netscape cookie file"
    exit 1
fi

# Keep only cookies scoped to YouTube. Firefox exports Google account cookies too,
# but those are not sent to youtube.com and should not replace a valid YouTube set.
{
    sed -n '1,3p' "$raw_tmp"
    awk 'BEGIN { FS="\\t"; OFS="\\t" }
         !/^#/ && NF >= 7 && ($1 == "youtube.com" || $1 == ".youtube.com" || $1 ~ /\\.youtube\\.com$/) { print }' "$raw_tmp"
} > "$tmp"

entries=$(awk '!/^#/ && NF >= 7 {count++} END {print count + 0}' "$tmp")
if (( entries < 1 )); then
    log "extraction produced no YouTube cookie entries"
    exit 1
fi
if ! awk -F '\\t' '!/^#/ && NF >= 7 && ($6 == "SID" || $6 == "__Secure-1PSID" || $6 == "__Secure-3PSID" || $6 == "LOGIN_INFO") { found=1 } END { exit(found ? 0 : 1) }' "$tmp"; then
    log "extraction produced no YouTube login cookie; refusing to replace target"
    exit 1
fi

chmod 600 "$tmp"
chown root:root "$tmp"
install -o root -g root -m 600 "$tmp" "$TARGET"
rm -f -- "$WORKDIR"/.yt-dlp.*.log
log "YouTube cookies refreshed successfully: entries=$entries target=$TARGET"
