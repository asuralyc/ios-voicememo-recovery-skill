---
name: ios-voicememo-recovery-skill
description: Extract Apple Voice Memos recordings (with their original titles) from a local, unencrypted iPhone Finder/iTunes backup into plain audio files plus a CSV manifest. Use when the user wants to recover, export, or list Voice Memos from an iOS backup folder (e.g. paths under "MobileSync/Backup/<UDID>"), especially when recordings are no longer present on the device itself.
---

# Voice Memo Backup Extractor

Apple's Voice Memos app has no official export-with-titles tool and no way to
import audio files back into it. If recordings get deleted from a phone, the
only way to get them back (with their real names) is by digging them out of
an old local backup. This skill automates that.

## When to use this

- The user points at an iOS backup folder (typically
  `~/Library/Application Support/MobileSync/Backup/<UDID>/` on macOS) and
  asks to list, export, or recover Voice Memos.
- The user says some voice memos are "missing" or "deleted" from their phone
  but they still have an old backup.

## How it works

iOS Finder/iTunes backups store every file under a content-addressed path:
`Manifest.db` (a SQLite database) maps `(domain, relativePath)` to a
`fileID` (a hash), and the actual file lives on disk at
`<backup>/<fileID[0:2]>/<fileID>`.

Voice Memos recordings live under domain
`AppDomainGroup-group.com.apple.VoiceMemos.shared`, at paths like
`Recordings/20250101 120000.m4a`. That same domain also contains
`Recordings/CloudRecordings.db`, a Core Data SQLite store (table
`ZCLOUDRECORDING`) holding each recording's title and duration.

Run `scripts/extract_voice_memos.sh <backup-folder> <output-folder>` — it
queries both databases, copies every recording out, renames each file to
`<timestamp> - <title>.<ext>`, and writes `manifest.csv` describing the lot.

## Non-obvious gotchas (learned the hard way — verify counts before trusting them)

1. **Recordings aren't only `.m4a`.** Newer iOS versions also save some
   recordings as `.qta` (a QuickTime-container audio file). A query that
   only matches `.m4a` will silently undercount — sometimes by a lot.
2. **The title is not in `ZCUSTOMLABEL`.** That column name is misleading —
   it's always auto-populated with a date-based string, whether or not the
   user ever renamed the recording, so it can't be used to detect "was this
   renamed?". The actual user-visible title is in `ZENCRYPTEDTITLE`, which
   despite its name is plain, unencrypted text in a local backup.
3. **`ZCLOUDRECORDING` can contain orphan rows** (`ZPATH IS NULL`) with no
   backing audio file — corrupted/stale Core Data records. Don't count these
   as "missing" files; exclude them.
4. **There is no location/GPS data anywhere in Voice Memos' schema**, and
   none is embedded in the audio files. If you're looking for a recording's
   location, it doesn't exist — that's not this tool's limitation, Apple
   just doesn't record it.
5. **There is no supported way to import files back into Voice Memos** on a
   device — not via the Files app share sheet, not via third-party tools
   like iMazing (export-only). The only way to fully restore recordings onto
   a device is a full backup restore, which overwrites everything on the
   phone since that backup's date. Don't promise round-trip import; the
   realistic value of this tool is safe extraction to a computer.
6. Always check `Manifest.plist`'s `IsEncrypted` key before doing anything —
   an encrypted backup's file contents (and this whole approach) are not
   readable without the backup password.

## Verification

After running, cross-check the file count against an independent source:
`SELECT COUNT(*) FROM ZCLOUDRECORDING WHERE ZPATH IS NOT NULL` in
`CloudRecordings.db` should match the number of files copied. If the user
tells you the count still doesn't match what they see on-device, the gap is
almost always explained by one of the gotchas above (extension filtering,
orphan rows) rather than genuinely missing data — check those first before
assuming files are lost.
