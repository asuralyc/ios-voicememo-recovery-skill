#!/bin/bash
#
# extract_voice_memos.sh
#
# Extracts Voice Memos recordings (audio files + their custom titles) from a
# local, unencrypted Finder/iTunes-style iPhone backup, and writes them out
# as normal, playable files named "<timestamp> - <title>.<ext>", alongside a
# manifest.csv describing every recording found.
#
# Usage:
#   ./extract_voice_memos.sh <path-to-backup-folder> <destination-folder>
#
# <path-to-backup-folder> is a folder such as:
#   ~/Library/Application Support/MobileSync/Backup/<UDID>/   (macOS)
#   %APPDATA%\Apple Computer\MobileSync\Backup\<UDID>\        (Windows)
#
# Requirements: sqlite3 CLI (ships with macOS). The backup must be
# unencrypted (this script checks and refuses to run on an encrypted one).

set -euo pipefail

BACKUP="${1:-}"
DEST="${2:-}"

if [ -z "$BACKUP" ] || [ -z "$DEST" ]; then
  echo "Usage: $0 <path-to-backup-folder> <destination-folder>" >&2
  exit 1
fi

if [ ! -f "$BACKUP/Manifest.db" ]; then
  echo "Error: $BACKUP/Manifest.db not found. Is this a valid iOS backup folder?" >&2
  exit 1
fi

MANIFEST_URI="file:$BACKUP/Manifest.db?immutable=1&mode=ro"

if [ -f "$BACKUP/Manifest.plist" ]; then
  ENCRYPTED=$(plutil -p "$BACKUP/Manifest.plist" 2>/dev/null | grep -m1 '"IsEncrypted"' | grep -o 'true\|false' || echo "unknown")
  if [ "$ENCRYPTED" = "true" ]; then
    echo "Error: this backup is encrypted. This script only supports unencrypted backups." >&2
    echo "(In Finder, uncheck 'Encrypt local backup' and make a fresh backup, or supply the" >&2
    echo "backup password to a decryption tool first.)" >&2
    exit 1
  fi
fi

mkdir -p "$DEST"

DOMAIN="AppDomainGroup-group.com.apple.VoiceMemos.shared"

echo "Looking up Voice Memos' CloudRecordings.db in this backup..."
CLOUDDB_FILEID=$(sqlite3 "$MANIFEST_URI" \
  "SELECT fileID FROM Files WHERE domain='$DOMAIN' AND relativePath='Recordings/CloudRecordings.db';")

if [ -z "$CLOUDDB_FILEID" ]; then
  echo "Warning: could not find CloudRecordings.db for domain '$DOMAIN'." >&2
  echo "Recordings will still be extracted, but without titles/durations." >&2
  CLOUDDB_URI=""
else
  CLOUDDB_PATH="$BACKUP/${CLOUDDB_FILEID:0:2}/$CLOUDDB_FILEID"
  CLOUDDB_URI="file:$CLOUDDB_PATH?immutable=1&mode=ro"
fi

echo "Counting recordings..."
# NOTE: recordings are not only .m4a. Voice Memos versions from ~iOS 18 onward
# also save some recordings as .qta (a QuickTime-container audio file). A
# query that only matches .m4a will silently undercount.
COUNT=$(sqlite3 "$MANIFEST_URI" \
  "SELECT COUNT(*) FROM Files WHERE domain='$DOMAIN' AND flags=1 AND (relativePath LIKE 'Recordings/%.m4a' OR relativePath LIKE 'Recordings/%.qta');")
echo "Found $COUNT recordings (.m4a + .qta)."

TITLE_MAP=""
if [ -n "$CLOUDDB_URI" ]; then
  echo "Reading titles and durations from CloudRecordings.db..."
  # NOTE: the real user-visible title lives in ZENCRYPTEDTITLE, not the
  # similarly-named ZCUSTOMLABEL column. ZCUSTOMLABEL is always populated
  # with an auto-generated date string, whether or not the recording was
  # ever renamed by the user -- it is NOT a reliable "has this been renamed"
  # signal. ZENCRYPTEDTITLE, despite its name, is plain text in a local,
  # unencrypted backup.
  TITLE_MAP=$(mktemp)
  sqlite3 -separator '|' "$CLOUDDB_URI" \
    "SELECT ZPATH, REPLACE(IFNULL(ZENCRYPTEDTITLE,''), '|', ' '), IFNULL(ZDURATION,'')
     FROM ZCLOUDRECORDING
     WHERE ZPATH IS NOT NULL;" \
    | sort -t'|' -k1,1 > "$TITLE_MAP"
  # ZPATH IS NULL rows are orphaned/corrupted Core Data records with no
  # backing file; they are excluded above and should not be counted as
  # "missing" recordings.
fi

COMP_LIST=$(mktemp)
sqlite3 -separator '|' "$MANIFEST_URI" \
  "SELECT relativePath FROM Files WHERE domain='$DOMAIN' AND relativePath LIKE 'Recordings/%.composition' AND flags=2;" \
  | xargs -I{} basename {} .composition > "$COMP_LIST" 2>/dev/null || true

DEVICE_SOURCE=""
if [ -f "$BACKUP/Info.plist" ]; then
  DEVICE_NAME=$(plutil -p "$BACKUP/Info.plist" 2>/dev/null | grep -m1 '"Display Name"' | sed -E 's/.*=> "(.*)"/\1/')
  PRODUCT_NAME=$(plutil -p "$BACKUP/Info.plist" 2>/dev/null | grep -m1 '"Product Name"' | sed -E 's/.*=> "(.*)"/\1/')
  DEVICE_SOURCE="$DEVICE_NAME / $PRODUCT_NAME"
fi

CSV="$DEST/manifest.csv"
echo "filename,title,extension,recording_datetime,duration_seconds,file_size_bytes,has_edited_composition,device_source,fileID" > "$CSV"

echo "Copying and renaming files..."
COPIED=0
while IFS='|' read -r fileID relPath; do
  fname=$(basename "$relPath")
  ext="${fname##*.}"
  basen="${fname%.*}"
  prefix="${fileID:0:2}"
  src="$BACKUP/$prefix/$fileID"

  title=""
  dur=""
  if [ -n "$TITLE_MAP" ]; then
    line=$(grep -F "${fname}|" "$TITLE_MAP" | head -n1 || true)
    title=$(echo "$line" | cut -d'|' -f2)
    dur=$(echo "$line" | cut -d'|' -f3)
  fi

  safe_title=$(echo "$title" | tr '/:' '--' | sed 's/^ *//; s/ *$//')
  if [ -n "$safe_title" ]; then
    newname="${basen} - ${safe_title}.${ext}"
  else
    newname="$fname"
  fi

  dst="$DEST/$newname"
  if [ -e "$dst" ]; then
    newname="${basen} - ${safe_title} (${fileID:0:6}).${ext}"
    dst="$DEST/$newname"
  fi

  cp -p "$src" "$dst"
  COPIED=$((COPIED + 1))

  size=$(stat -f%z "$dst" 2>/dev/null || stat -c%s "$dst")

  datepart=$(echo "$fname" | grep -oE '^[0-9]{8} [0-9]{6}' || true)
  if [ -n "$datepart" ]; then
    iso=$(echo "$datepart" | sed -E 's/([0-9]{4})([0-9]{2})([0-9]{2}) ([0-9]{2})([0-9]{2})([0-9]{2})/\1-\2-\3 \4:\5:\6/')
  else
    iso=""
  fi

  if grep -Fxq "$basen" "$COMP_LIST" 2>/dev/null; then hascomp="yes"; else hascomp="no"; fi

  echo "\"$newname\",\"$title\",\"$ext\",\"$iso\",\"$dur\",\"$size\",\"$hascomp\",\"$DEVICE_SOURCE\",\"$fileID\"" >> "$CSV"
done < <(sqlite3 -separator '|' "$MANIFEST_URI" \
  "SELECT fileID, relativePath FROM Files WHERE domain='$DOMAIN' AND flags=1 AND (relativePath LIKE 'Recordings/%.m4a' OR relativePath LIKE 'Recordings/%.qta') ORDER BY relativePath;")

[ -n "$TITLE_MAP" ] && rm -f "$TITLE_MAP"
rm -f "$COMP_LIST"

echo ""
echo "Done. Copied $COPIED files to: $DEST"
echo "Manifest: $CSV"

ACTUAL=$(find "$DEST" -type f \( -name '*.m4a' -o -name '*.qta' \) | wc -l | tr -d ' ')
if [ "$ACTUAL" != "$COUNT" ]; then
  echo "Warning: expected $COUNT files but destination has $ACTUAL. Please double-check." >&2
fi
