CREATE TABLE IF NOT EXISTS storage_version(version integer PRIMARY KEY);
CREATE TABLE IF NOT EXISTS worlds (id text PRIMARY KEY, manifest jsonb NOT NULL, claim_page bigint NOT NULL DEFAULT 0);
-- Frozen on upgrade. Only generation 56 used the smaller world.
CREATE TABLE IF NOT EXISTS original_islands (
 world text REFERENCES worlds(id), island text, PRIMARY KEY(world,island));
ALTER TABLE original_islands ADD COLUMN IF NOT EXISTS generator integer NOT NULL DEFAULT 56;
CREATE TABLE IF NOT EXISTS hosts (
 world text REFERENCES worlds(id), id text, boot text NOT NULL, endpoint jsonb NOT NULL,
 expires timestamptz NOT NULL, PRIMARY KEY(world,id));
CREATE TABLE IF NOT EXISTS domains (
 world text REFERENCES worlds(id), id text, host text NOT NULL, boot text NOT NULL,
 epoch bigint NOT NULL DEFAULT 1,
 version bigint NOT NULL DEFAULT 0, tick bigint NOT NULL DEFAULT 0, wake_tick bigint NOT NULL DEFAULT -1, clock_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(world,id));
CREATE INDEX IF NOT EXISTS domains_host ON domains(world,host,boot);
CREATE INDEX IF NOT EXISTS domains_activity_scan ON domains(world,host,boot,id);
CREATE TABLE IF NOT EXISTS players (
 world text REFERENCES worlds(id), id text, island text NOT NULL, home jsonb NOT NULL,
 PRIMARY KEY(world,id), UNIQUE(world,island));
CREATE TABLE IF NOT EXISTS commands (
 world text REFERENCES worlds(id), player text, id text, domain text NOT NULL,
 result jsonb NOT NULL, PRIMARY KEY(world,player,id));
CREATE TABLE IF NOT EXISTS entities (
 world text REFERENCES worlds(id), id text, domain text NOT NULL, data jsonb NOT NULL,
 PRIMARY KEY(world,id), FOREIGN KEY(world,domain) REFERENCES domains(world,id));
CREATE INDEX IF NOT EXISTS entities_domain ON entities(world,domain,id);
CREATE INDEX IF NOT EXISTS entities_active ON entities(world,domain) WHERE NOT COALESCE((data->>'frozen')::boolean,false);
CREATE TABLE IF NOT EXISTS tile_edits (
 world text, domain text, key text, x integer NOT NULL, y integer NOT NULL, layer smallint NOT NULL,
 chunk_x integer NOT NULL, chunk_y integer NOT NULL, tile integer NOT NULL,
 PRIMARY KEY(world,domain,key), FOREIGN KEY(world,domain) REFERENCES domains(world,id));
CREATE INDEX IF NOT EXISTS edits_chunk ON tile_edits(world,domain,chunk_x,chunk_y);
CREATE INDEX IF NOT EXISTS edits_map ON tile_edits(world,chunk_y,chunk_x,key,domain);
CREATE TABLE IF NOT EXISTS transfers (
 world text REFERENCES worlds(id), id text, source text NOT NULL, destination text NOT NULL,
 entity text NOT NULL, status text NOT NULL CHECK(status IN ('prepared','committed')),
 payload jsonb NOT NULL, PRIMARY KEY(world,id));
CREATE TABLE IF NOT EXISTS outbox (
 world text REFERENCES worlds(id), id bigint GENERATED ALWAYS AS IDENTITY,
 domain text NOT NULL, version bigint NOT NULL, payload jsonb NOT NULL,
 delivered boolean NOT NULL DEFAULT false, PRIMARY KEY(world,id));
CREATE UNIQUE INDEX IF NOT EXISTS outbox_revision ON outbox(world,domain,version);
CREATE INDEX IF NOT EXISTS outbox_pending ON outbox(world,domain,id) WHERE NOT delivered;
CREATE INDEX IF NOT EXISTS incoming ON transfers(world,destination) WHERE status='prepared';
