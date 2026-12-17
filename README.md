# docker-ripper-audio

This is a slimmed down version of rix1337 docker-ripper, supporting only audio ripping. 

Therefore it was possible to remove the dependency on MakeMKV. This dependency may be problematic in some countries and is not needed to rip audio discs.

Other than being based on his work, this isn't related to him at all, but if you want to support him, please do: [![Github Sponsorship](https://img.shields.io/badge/support-me-red.svg)](https://github.com/users/rix1337/sponsorship).

This container will detect audio disks and rip them automatically.

# Output

Disc Type | Output | Tools used
---|---|---
Audio-CD | MP3 FLAC | abcde (lame and flac)

### Prerequistites

#### (1) Create the required directories, for example, in /home/yourusername. Do _not_ use sudo mkdir to achieve this.

```
mkdir ripper-output
```

_A `ripper-config` folder is only needed if you want to override `abcde.conf` via the optional `/config` mount._

#### (2) Find out the name(s) of the optical drive

```
lsscsi -g
```

In this example, /dev/sr0 and /dev/sg0 are the two files that refer to a single optical drive. These names will be
needed to configure the container.  
![lsscsi -g](.github/screenshots/lsscsi.png)

## Docker compose

Check the device mount points and optional settings before you run the container.

`docker-compose up -d`

Some systems are not able to pass through optical drives without privileged mode. Uncomment `privileged: true` in
`docker-compose.yaml` if your drive does not show up in the container.

### Environment Variables

- `EJECTENABLED`: Optional - If set to `true`, the disc is ejected after ripping is completed. Default is `true`.
- `STORAGE_CD`: Optional - The path for storing ripped CD content. Default is `/out/Ripper/CD`.
- `DRIVE`: Optional - The device file for the optical drive (e.g., `/dev/sr0`). Default is `/dev/sr0`.
- `BAD_THRESHOLD`: Optional - The number of allowed consecutive bad read attempts before failing. Default is `5`.
- `DEBUG`: Optional - Enables verbose logging when set to `true`. Default is `false`.
- `SEPARATERAWFINISH`: Optional - When `true`, separates raw and final rips into different directories. Default is `false`.
- `TIMESTAMPPREFIX`: Optional - If `true`, prefixes output folders with a timestamp for organization. Default is `false`.
- `FILEUSER`: Optional - user name that owns the created files. If the user does not exist, it is created (with `FILEUSERID` as its id). Default is `nobody`.
- `FILEUSERID`: Optional - user id used when creating `FILEUSER`. Default is `321`.
- `FILEGROUP`: Optional - group name for the created files. If the group does not exist, it is created (with `FILEGROUPID` as its id). Default is `users`.
- `FILEGROUPID`: Optional - group id used when creating `FILEGROUP`. Default is `4321`.
- `FILEMODE`: Optional - permissions set on created files (e.g. `g+rw`). Default is `g+rw`.
- `LOG_FILE`: Optional - path of the Ripper log file. Default is `/work/Ripper.log`
- `RIPMODE`: Optional - `auto`, `audio` or `audiobook`. With `auto`, audiobooks are detected via MusicBrainz release types (closed vocabulary, e.g. `Audiobook`, `Audio drama`) first and gnudb category/title/genre second, then ripped as MP3; music CDs and discs neither lookup can classify (the fallback) are ripped as FLAC and MP3. Default is `auto`.
- `MB_CACHE_DIR`: Optional - directory for the MusicBrainz lookup responses, one JSON file per disc id. Successful lookups are cached and reused, so re-inserting a disc does not query MusicBrainz again; the cached response also provides the tagging metadata (abcde's local CDDB cache is seeded from it, so a MusicBrainz-identified disc is named and tagged offline on every rip). Set it to a path under the output tree to inspect and prune it alongside the media; use a dot-directory there so library scanners ignore it. The default lives under `$HOME` and survives container restarts (it is recreated on image upgrades). Default is `$HOME/.cache/docker-ripper/mb`. Both MusicBrainz requests (the disc lookup and the Cover Art Archive cover) retry a busy server (503) with an exponential backoff of 5/15/45/135 s before falling back as usual.
- `ABCDE_MUSIC_OUTPUTTYPE`: Optional - the output type abcde rips music/fallback CDs with (`abcde -o`). Default is `flac` (the audio branch additionally appends the audiobook type, so the fallback yields FLAC and MP3).
- `ABCDE_AUDIOBOOK_OUTPUTTYPE`: Optional - the output type abcde rips audiobooks with (`abcde -o`). Default is `mp3`.
- `ABCDE_ACTIONS`: Optional - overrides `ACTIONS` in abcde.conf, e.g. add `getalbumart` to embed album art. If unset, abcde.conf defaults apply. Embedding happens in abcde's `post_encode`: for discs identified via MusicBrainz, the official front cover is fetched from the Cover Art Archive (one request per release ever, cached in `MB_CACHE_DIR/art/`) and preferred; the `getalbumart` action's glyrc search remains the fallback for other discs.
- `ABCDE_OUTPUTFORMAT`: Optional - overrides `OUTPUTFORMAT` in abcde.conf (file naming for single-artist albums). In docker-compose, escape `$` as `$$` so the `${...}` placeholders survive interpolation.
- `ABCDE_VAOUTPUTFORMAT`: Optional - overrides `VAOUTPUTFORMAT` in abcde.conf (file naming for various-artist albums).
- `ABCDE_ONETRACKOUTPUTFORMAT`: Optional - overrides `ONETRACKOUTPUTFORMAT` in abcde.conf (single-track rips).
- `ABCDE_VAONETRACKOUTPUTFORMAT`: Optional - overrides `VAONETRACKOUTPUTFORMAT` in abcde.conf (various-artist single-track rips).
- `PASS1_RETRIES`: Optional - full-speed pass retry cycles before cdparanoia gives up on a track and it is retried at low speed. This is a cdparanoia retry limit, not a per-sector attempt count, and cdparanoia only checks it in steps of 5: use a multiple of 5 (`5`, `10`, `15`, ...); values below 5 do not trigger the skip/abort path promptly. Default is `10`. Full-speed reads are also aborted if a track takes longer than the timeout calculated from the TOC sector count, so a stuck read falls back to the low-speed pass.
- `PASS1_TIMEOUT_PERCENT`: Optional - full-speed pass per-track timeout, as a percentage of the track's playing time calculated from the TOC. Default is `67` (a 3 minute track gets about 2 minutes).
- `PASS1_TIMEOUT_MIN`: Optional - minimum full-speed pass timeout in seconds for short tracks. Default is `30`.
- `PASS1_TIMEOUT`: Optional - fixed full-speed pass timeout in seconds per track; overrides `PASS1_TIMEOUT_PERCENT` and `PASS1_TIMEOUT_MIN` when set. Default is unset.
- `PASS2_SPEED`: Optional - drive speed (x) used for the second pass on tracks that failed the full-speed pass. Default is `4`.
- `PASS2_RETRIES`: Optional - retry cycles for the second pass on music CDs (use a multiple of 5, see `PASS1_RETRIES`). Default is `10`.
- `PASS2_RETRIES_AUDIOBOOK`: Optional - retry cycles for the second pass on audiobooks (use a multiple of 5, see `PASS1_RETRIES`; `5` is the minimum useful value). Default is `5`.
- `PASS2_TIMEOUT`: Optional - maximum time in seconds the second pass may spend on a single track before aborting it and moving to the third pass. Default is `1800` (30 minutes).
- `PASS3_SPEED`: Optional - drive speed (x) used for the third pass, which skips and zero-fills unreadable sectors. Default is `4`.
- `PASS3_RETRIES`: Optional - retry cycles for the third (zero-fill) pass (use a multiple of 5, see `PASS1_RETRIES`; `5` is the minimum useful value). Default is `5`.
- `PASS3_TIMEOUT`: Optional - maximum time in seconds the third pass may spend on a single track before giving up on it. Default is `900` (15 minutes).
- `CDDB_URL`: Optional - gnudb (CDDB) endpoint used for the disc lookups (audiobook detection and abcde's metadata for discs MusicBrainz does not know). Default is `http://gnudb.gnudb.org/~cddb/cddb.cgi`.
- `CDDB_EMAIL`: Optional - email address gnudb receives with every lookup (`hello=<user>+<host>+docker-ripper-audio+1`; user and host are split from the address). gnudb's access policy asks for a valid-looking address, so set your own. Without an `@`, the value is used as a username paired with the container hostname. Also used as abcde's `HELLOINFO` for its own lookups. Default is `ripper`.

### Building and Running with Docker Compose

- To build the image:
  
  ```docker-compose build``` or ```docker-compose build --no-cache```

- To start the container:

```docker-compose up -d``` or ```docker-compose up```
This command with the `-d` flag will start the container in detached mode, meaning it will run in the background. Without the `-d` flag, the container will run in the foreground and log to the console. You can stop the container with `docker-compose stop` or `docker-compose down`. The latter will also remove the container. 

- Logs

Logs can be viewed with `docker-compose logs` or `docker-compose logs -f` to follow the logs in real time.

If you prefer to build the Docker image manually without Docker Compose, you can use the docker build command:

To build the "latest" image using docker build:

```docker build -f audio/Dockerfile -t jodoll/docker-ripper-audio:latest .```

This command performs the same operation as the docker-compose build but requires manual input of build context and parameters.

Remember to periodically pull the latest changes from the git repository to keep your Dockerfile up to date and rebuild the image if any updates have been made.



# FAQ

### How are scratched discs handled?

_Tracks are ripped at full speed (pass 1). If cdparanoia gives up on a track
after `PASS1_RETRIES` retry cycles, or if the full-speed read takes longer
than the timeout derived from the track's playing time (default 67% of the
track length, minimum 30 s; tunable via `PASS1_TIMEOUT_PERCENT`,
`PASS1_TIMEOUT_MIN` or a fixed `PASS1_TIMEOUT`), the track is aborted and
retried alone at `PASS2_SPEED` (default 4x) with more retry cycles (10 for
music, 5 for audiobooks) and a per-track cap of `PASS2_TIMEOUT` seconds
(default 30 minutes). If it still cannot be read, a third pass retries it at
`PASS3_SPEED` (default 4x) with `PASS3_RETRIES` (default 5) and a cap of
`PASS3_TIMEOUT` seconds (default 15 minutes): this pass skips unreadable
sectors instead of aborting the track, zero-filling them and summarizing them
in the log at the end of the rip, so you know which tracks need another look.
cdparanoia checks retry limits in steps of 5, so configure `PASS1_RETRIES`,
`PASS2_RETRIES`, `PASS2_RETRIES_AUDIOBOOK` and `PASS3_RETRIES` as multiples
of 5; `5` is the minimum useful value._

### How do I rip from multiple drives simultaneously?

**This is unsupported!**

Users have however been able to achieve this by running multiple containers of this image, passing through each drive to only one instance of the container, when disabling privileged mode.

### How do I customize the audio ripping output?

_You need to edit /config/abcde.conf. Ripper's script itself (`ripper.sh`) ships with the image and is not overridable;
behavior is configured via environment variables and abcde.conf. Common settings can also be overridden
via environment variables without a config mount: `ABCDE_ACTIONS` and the file
naming variables `ABCDE_OUTPUTFORMAT`, `ABCDE_VAOUTPUTFORMAT`,
`ABCDE_ONETRACKOUTPUTFORMAT` and `ABCDE_VAONETRACKOUTPUTFORMAT` are appended
to abcde.conf at container start and thus win over both the defaults and a
mounted /config/abcde.conf. In docker-compose, escape `$` as `$$` so the
abcde `${...}` placeholders survive interpolation._

### The docker keeps locking up and/or crashing and/or stops reading from the drive

_Have you checked the docker host's udev rule for persistent storage for a common flaw?_

```
sudo cp /usr/lib/udev/rules.d/60-persistent-storage.rules /etc/udev/rules.d/60-persistent-storage.rules
sudo vim /etc/udev/rules.d/60-persistent-storage.rules
```

_In the file you should be looking for this line:_
```
# probe filesystem metadata of optical drives which have a media inserted
KERNEL=="sr*", ENV{DISK_EJECT_REQUEST}!="?*", ENV{ID_CDROM_MEDIA_TRACK_COUNT_DATA}=="?*", ENV{ID_CDROM_MEDIA_SESSION_LAST_OFFSET}=="?*", \
  IMPORT{builtin}="blkid --offset=$env{ID_CDROM_MEDIA_SESSION_LAST_OFFSET}"
# single-session CDs do not have ID_CDROM_MEDIA_SESSION_LAST_OFFSET
KERNEL=="sr*", ENV{DISK_EJECT_REQUEST}!="?*", ENV{ID_CDROM_MEDIA_TRACK_COUNT_DATA}=="?*", ENV{ID_CDROM_MEDIA_SESSION_LAST_OFFSET}=="", \
  IMPORT{builtin}="blkid --noraid"
```

_Those IMPORT lines cause issues so we need to replace them with a line that tells udev to end additional rules for SR* devices:_
```
# probe filesystem metadata of optical drives which have a media inserted
KERNEL=="sr*", ENV{DISK_EJECT_REQUEST}!="?*", ENV{ID_CDROM_MEDIA_TRACK_COUNT_DATA}=="?*", ENV{ID_CDROM_MEDIA_SESSION_LAST_OFFSET}=="?*", \
  GOTO="persistent_storage_end"
##  IMPORT{builtin}="blkid --offset=$env{ID_CDROM_MEDIA_SESSION_LAST_OFFSET}"
# single-session CDs do not have ID_CDROM_MEDIA_SESSION_LAST_OFFSET
KERNEL=="sr*", ENV{DISK_EJECT_REQUEST}!="?*", ENV{ID_CDROM_MEDIA_TRACK_COUNT_DATA}=="?*", ENV{ID_CDROM_MEDIA_SESSION_LAST_OFFSET}=="", \
  GOTO="persistent_storage_end"
##  IMPORT{builtin}="blkid --noraid"
```

_You can comment these lines out or delete them all together, then replace them with the GOTO lines. You may then either reboot OR reload the rules. If you're using Unraid, you'll need to edit the original udev rule and reload._
```
root@linuxbox# udevadm control --reload-rules && udevadm trigger
```


# Credits

- [rix1337 docker-ripper](https://github.com/rix1337/docker-ripper)

# Licensing

The MIT license in `LICENSE.md` covers the files of this repository only.

Third-party content keeps its own copyright and licensing: the container
image bundles Ubuntu packages, whose statements live inside the image under
`/usr/share/doc/<package>/copyright`, and files in `test/` are third-party
content with their own sources and licensing, see `test/DATA-SOURCES.md`.
Where a license is specified further in a specific place, that applies.