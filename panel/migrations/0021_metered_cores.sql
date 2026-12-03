-- The cores that count each user's traffic on a server, as its usage report
-- says: a JSON list such as ["xray","sing-box","mihomo"]. NULL until the
-- server says (then Xray only).
ALTER TABLE servers ADD COLUMN metered_cores TEXT;
