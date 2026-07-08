# ios-voicememo-recovery-skill

Recover Apple Voice Memos recordings — with their real titles — from a local
iPhone backup, when they've been deleted from the phone itself.

Apple doesn't provide an official way to do this: Voice Memos has no export
tool that preserves titles, and even third-party tools like iMazing only
support exporting recordings from a device, never importing them back. If a
recording is gone from your phone, the only way to get it back (as a normal
playable file, with its original name) is to pull it out of an old backup.
This script does that.

## What it does

Given a local, **unencrypted** Finder/iTunes-style iPhone backup folder, it:

1. Finds every Voice Memos recording in the backup (`.m4a` and the newer
   `.qta` format).
2. Looks up each recording's original title and duration from the Voice
   Memos app's own database.
3. Copies every recording out as a plain audio file named
   `<original timestamp> - <title>.<ext>`.
4. Writes a `manifest.csv` listing filename, title, extension, recording
   date/time, duration, file size, whether an edited version exists, source
   device, and the backup's internal file ID.

## Requirements

- macOS (or any Unix system with the `sqlite3` and `plutil`/equivalent CLI
  tools available).
- A local backup made via Finder ("Back Up Now", **not** encrypted) or
  iTunes. No jailbreak, no third-party software required.

## Usage

```sh
./scripts/extract_voice_memos.sh "<path-to-backup-folder>" "<output-folder>"
```

Example (macOS backup location):

```sh
./scripts/extract_voice_memos.sh \
  ~/Library/Application\ Support/MobileSync/Backup/00001234-0001234567890ABC \
  ~/Desktop/VoiceMemos_Recovered
```

The script will refuse to run if the backup is encrypted, since it can't
read file contents in that case (see [SKILL.md](SKILL.md) for details).

## Limitations

- **This does not put recordings back into the Voice Memos app on your
  phone.** There is no supported way to do that (see SKILL.md). The
  realistic use case is: get your recordings out safely as files, and keep
  or reorganize them however you like outside of Voice Memos.
- Only works on unencrypted local backups.
- Some very old or unusual recordings may have no title at all (the fallback
  filename is just the original timestamp).

## Why this exists / notes for contributors

See [SKILL.md](SKILL.md) for the reverse-engineered details of the backup
format and a list of non-obvious gotchas discovered while building this
(wrong column names, undercounted file extensions, etc.) — worth reading
before changing the SQL queries.

## Privacy

This tool only reads your local backup and writes files to a folder you
specify. It makes no network requests and sends no data anywhere.

## License

MIT — see [LICENSE](LICENSE).
