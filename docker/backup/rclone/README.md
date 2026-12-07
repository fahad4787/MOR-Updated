# Outside backup place

The nightly backup (service `backup` in `compose.prod.yaml`) can copy every backup to a place outside
the server, so a lost or broken server does not take the backups with it. It uses
[rclone](https://rclone.org), which works with Amazon S3, Backblaze B2, Wasabi, Google Drive,
a Hetzner storage box (SFTP), another server (SFTP) and many more.

1. Make the settings file here (asks a few questions; the answers go into `rclone.conf` in this folder,
   which is never committed):

       docker compose -f compose.prod.yaml run --rm --entrypoint rclone backup config

   Name the place `offsite`. Recommended: add a second place of type `crypt` on top of it (e.g.
   `offsite-secret`, remote `offsite:ringguru`), so the backups are encrypted before they leave the
   server. Keep its password somewhere safe outside the server: without it the backups cannot be read.
2. In `.env`: `BACKUP_REMOTE=offsite-secret:` (or `offsite:ringguru` without encryption), then
   `docker compose -f compose.prod.yaml up -d backup`.
3. Test: `docker compose -f compose.prod.yaml exec backup backup.sh now`, then
   `docker compose -f compose.prod.yaml exec backup backup.sh list` shows the copies there.
