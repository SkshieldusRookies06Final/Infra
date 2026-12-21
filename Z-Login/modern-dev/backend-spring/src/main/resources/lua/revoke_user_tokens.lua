-- ==============================================================================
-- Zero-Log: Atomic Revoke All User Sessions
-- KEYS[1]: User Sessions Set Key (e.g. "user_sessions:<user_id>")
-- ARGV[1]: Token key prefix (e.g. "rt:")
--
-- Return:
--   number : 삭제된 세션 수
-- ==============================================================================
local prefix = ARGV[1] or "rt:"
local tokens = redis.call('SMEMBERS', KEYS[1])
local count = 0

for _, token_hash in ipairs(tokens) do
    redis.call('DEL', prefix .. token_hash)
    count = count + 1
end

redis.call('DEL', KEYS[1])
return count
