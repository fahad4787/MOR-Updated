-- Calls to our DIDs: the DID owner pays the owner rate while the call runs, but the old table only
-- kept the caller's rate (user_rate). The engine stores the owner's per-minute rate (default
-- currency) here, so the every-second balance check and the next call's balance check count what
-- the owner's running DID calls cost so far. NULL for ordinary calls and when the owner is the caller.
-- dst_user_id gets an index: the balance check looks up a DID owner's running calls by it.
ALTER TABLE activecalls
  ADD COLUMN `did_owner_rate` decimal(30,15) DEFAULT NULL,
  ADD KEY `dst_user_id_index` (`dst_user_id`);
