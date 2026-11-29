-- The names from before roomkey had its own server software: the protocol a
-- node has on its server, and the server software's version.
ALTER TABLE nodes RENAME COLUMN psm_protocol TO core_protocol;
ALTER TABLE servers RENAME COLUMN psm_version TO stack_version;
