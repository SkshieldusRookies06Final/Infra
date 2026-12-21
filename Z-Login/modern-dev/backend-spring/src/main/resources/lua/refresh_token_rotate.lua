-- ==============================================================================
-- Zero-Log: Atomic Refresh Token Rotation (RTR) Script
-- KEYS[1]: Current Refresh Token Key (e.g. "rt:<current_hash>")
-- KEYS[2]: New Refresh Token Key     (e.g. "rt:<new_hash>")
-- KEYS[3]: User Sessions Set Key     (e.g. "user_sessions:<user_id>")
-- ARGV[1]: Expected User ID
-- ARGV[2]: New Token Payload (JSON string)
-- ARGV[3]: New TTL in Seconds
-- ARGV[4]: Current Token Hash (to remove from set)
-- ARGV[5]: New Token Hash (to add to set)
--
-- Return:
--   1 : Rotation 성공
--   0 : 토큰 없음 (만료되었거나 이미 사용/폐기됨 -> 탈취/재사용 공격 의심)
--  -1 : 사용자 불일치
-- ==============================================================================
local current = redis.call('GET', KEYS[1])
if not current then
    return 0
end

-- 간단한 사용자 식별자 포함 여부 검증
if not string.find(current, ARGV[1], 1, true) then
    return -1
end

-- 1. 이전 토큰 삭제 (원자적 무효화)
redis.call('DEL', KEYS[1])
if ARGV[4] and ARGV[4] ~= '' then
    redis.call('SREM', KEYS[3], ARGV[4])
end

-- 2. 신규 토큰 등록 및 TTL 설정
redis.call('SET', KEYS[2], ARGV[2], 'EX', tonumber(ARGV[3]))
if ARGV[5] and ARGV[5] ~= '' then
    redis.call('SADD', KEYS[3], ARGV[5])
    redis.call('EXPIRE', KEYS[3], tonumber(ARGV[3]) + 86400)
end

return 1
