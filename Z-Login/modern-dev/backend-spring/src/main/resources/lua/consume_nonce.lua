-- ==============================================================================
-- Zero-Log: Atomic Ephemeral Nonce Consume (GET and DEL)
-- KEYS[1]: Nonce Key (e.g. "nonce:<uuid>")
--
-- Return:
--   string : 저장되어 있던 페이로드 반환 (소비 성공)
--   nil    : 이미 소비되었거나 만료된 Nonce
-- ==============================================================================
local val = redis.call('GET', KEYS[1])
if val then
    redis.call('DEL', KEYS[1])
    return val
else
    return nil
end
