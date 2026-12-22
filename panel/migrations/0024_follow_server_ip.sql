-- A server that changed IP before 0023 left its nodes at an address no sync
-- recognises as its own, so they never followed again. Move every node with
-- an IPv4 address to its server's IPv4, once; from there each sync keeps it.
-- Host names stay. So do IPv6 addresses, as one server can have several, and
-- the nodes of a server seen through Cloudflare WARP (AS13335), whose IP no
-- client can reach.
UPDATE nodes SET
    address = CASE WHEN address NOT GLOB '*[^0-9.]*' THEN s.ip ELSE address END,
    applied_address = CASE WHEN applied_address NOT GLOB '*[^0-9.]*' THEN s.ip ELSE applied_address END
  FROM (SELECT id, COALESCE(last_ipv4, CASE WHEN last_ip NOT GLOB '*[^0-9.]*' THEN last_ip END) AS ip
          FROM servers WHERE asn IS NOT 13335) AS s
 WHERE s.id = nodes.server_id AND s.ip IS NOT NULL;
