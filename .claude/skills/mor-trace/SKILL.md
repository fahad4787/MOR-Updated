---
name: mor-trace
description: Trace how a feature works in the old MOR system (web screens, models, database tables, Asterisk dial plan, AGI helpers) before porting or rebuilding it. Use when asked how an old MOR feature works, or before changing any feature in web/, asterisk/ or engine/.
---

# Trace an old MOR feature

The old server copy is at `reference/` (read-only). Never edit it, never print secrets from it.

Work through these layers and stop at the ones the feature does not use.

1. **Screens and actions.** Find the controller in `reference/home/mor/app/controllers/`
   (for example `tariffs_controller.rb`). List the actions the feature uses and their parameters.
   Routes: `reference/home/mor/config/routes.rb` (mostly `:controller/:action` style).
2. **Views.** `reference/home/mor/app/views/<controller>/`. Note forms, fields and JS
   (`prototype-rails` calls such as `remote_function`, `link_to_remote`, `observe_field` need replacing).
3. **Models and rules.** `reference/home/mor/app/models/`: validations, callbacks, scopes and
   any raw SQL. Business rules often sit in models and in `reference/home/mor/lib/`.
4. **Settings.** Many options live in the `conflines` table, read with `Confline.get_value('Name')`.
   Grep the name in the code and in `reference/mordb.sql` (`grep -a "INSERT INTO \`conflines\`"`).
5. **Database tables.** Get the table definition from the dump without loading it:
   `grep -a -n "CREATE TABLE \`<table>\`" reference/mordb.sql` then read about 60 lines from there.
6. **Dial plan.** `grep -n` the feature in `reference/etc/asterisk/extensions_mor*.conf`. Note
   channel variables (`MOR_*`), `Dial()` options, and `chan_sip` / MeetMe use that must change for
   PJSIP / ConfBridge on Asterisk 22.
7. **AGI helpers.** `reference/var/lib/asterisk/agi-bin/`. Most are compiled: use
   `file` and `strings` (SQL strings show which tables they read and write). Do not decompile.

## Output

Write a short summary: what the feature does, the files and tables involved, the settings that
change its behaviour, and what must change for the new stack. When useful, save it in
`docs/features/<feature>.md`.
