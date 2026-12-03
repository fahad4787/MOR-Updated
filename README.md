# MOR-Updated

Rebuild of the MOR VoIP billing switch on current software (Ubuntu 24.04, Asterisk 22 + PJSIP, MySQL 8, Rails 7.2).

- Plan: [docs/PLAN.md](docs/PLAN.md)
- Progress: [docs/PROGRESS.md](docs/PROGRESS.md)

## Local database

1. Copy `.env.example` to `.env` and set the passwords.
2. `docker compose up -d`
3. `scripts/import-dump.sh path/to/mordb.sql`
