# Test data sources and licensing

## Where the files come from

- `musicbrainz-response-sample.json` — a MusicBrainz Web Service discid lookup
  response (`https://musicbrainz.org/ws/2/discid/<mbdiscid>?inc=...&fmt=json`),
  captured from musicbrainz.org. It seeds the local tagging cache for
  abcde-musicbrainz-tool.
- `musicbrainz-discid-response-sample.json` — the Web Service response for
  `/<mbdiscid>` without lookup parameters, used for release-type based
  audiobook detection.
- `cd-discid-audiobook-sample.txt` — local output of
  `cd-discid --musicbrainz /dev/sr0` for the same disc.

## Disclaimer

The license of this repository does **not** apply to the files in this folder.
They are third-party content captured from musicbrainz.org; anyone using them
is responsible for complying with the license that governs these contents,
as defined at <https://musicbrainz.org/doc/MusicBrainz_Database> and
<https://musicbrainz.org/doc/About/Data_License>.

The JSON fixtures contain only MusicBrainz core database data (release,
release group, medium/track and area fields), which per those pages is
licensed under CC0 1.0 (public domain dedication).
