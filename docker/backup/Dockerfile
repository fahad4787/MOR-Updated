# Backup helper of the live server (compose.prod.yaml, service "backup"; script: backup.sh).
# Built on the MySQL image, so the dump program matches the database exactly; rclone copies the
# backups to an outside place (S3, Backblaze, Google Drive, SFTP, a storage box, ...).
FROM rclone/rclone:1 AS rclone
FROM mysql:8.4
COPY --from=rclone /usr/local/bin/rclone /usr/local/bin/rclone
COPY backup.sh /usr/local/bin/backup.sh
ENTRYPOINT ["/usr/local/bin/backup.sh"]
CMD ["loop"]
HEALTHCHECK --interval=10m --timeout=10s CMD ["/usr/local/bin/backup.sh", "check"]
