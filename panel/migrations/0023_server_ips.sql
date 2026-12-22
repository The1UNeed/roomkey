-- Seed each family's history from last_ip on the first sync. A backup
-- restored into an already initialized panel also starts with just last_ip.
ALTER TABLE servers ADD COLUMN last_ipv4 TEXT;
ALTER TABLE servers ADD COLUMN last_ipv6 TEXT;

-- Separate the working address from the address requested by an edit.
-- NULL keeps the original exported links intact until the server syncs.
ALTER TABLE nodes ADD COLUMN applied_address TEXT;
