-- 번호표가 이미 있는 가장 큰 번호보다 뒤처지지 않게 맞춘다.
DO $$
DECLARE
  r record;
  top bigint;
  cur bigint;
BEGIN
  FOR r IN
    SELECT n.nspname AS s, c.relname AS t, a.attname AS col,
           pg_catalog.pg_get_serial_sequence(pg_catalog.format('%I.%I', n.nspname, c.relname), a.attname) AS seq
    FROM pg_catalog.pg_attribute a
    JOIN pg_catalog.pg_class c ON c.oid = a.attrelid AND c.relkind = 'r'
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE a.attnum > 0 AND NOT a.attisdropped AND n.nspname NOT IN ('pg_catalog', 'information_schema')
  LOOP
    CONTINUE WHEN r.seq IS NULL;
    EXECUTE pg_catalog.format('SELECT pg_catalog.max(%I) FROM %I.%I', r.col, r.s, r.t) INTO top;
    EXECUTE 'SELECT last_value FROM ' || r.seq INTO cur;
    IF top IS NOT NULL AND top >= cur THEN
      PERFORM pg_catalog.setval(r.seq::pg_catalog.regclass, top);
    END IF;
  END LOOP;
END
$$;
