-- 세탁실 예약 시스템 PostgreSQL 스키마
-- 적용: psql -d laundry -f schema.sql
-- 날짜·시간은 기존 Supabase 응답과 같은 'YYYY-MM-DD' / 'HH:MM' 문자열로 저장한다
-- (server.js와 프론트엔드가 문자열 비교에 의존)

CREATE TABLE IF NOT EXISTS users (
  room          TEXT PRIMARY KEY,
  name          TEXT NOT NULL,
  registered_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS reservations (
  id         SERIAL PRIMARY KEY,
  room       TEXT NOT NULL,
  name       TEXT NOT NULL,
  date       TEXT NOT NULL,
  start_time TEXT NOT NULL,
  end_time   TEXT NOT NULL,
  machine    TEXT NOT NULL CHECK (machine IN ('washer', 'dryer', 'both')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS reservations_date_idx ON reservations (date);
CREATE INDEX IF NOT EXISTS reservations_room_idx ON reservations (room);

-- 형식 제약(12/01 추가): 앱 검사를 우회한 값이 들어가 문자열 비교 · 잠금 키를 피하지 않게
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'reservations_format_chk') THEN
    ALTER TABLE reservations ADD CONSTRAINT reservations_format_chk CHECK (
      date ~ '^\d{4}-\d{2}-\d{2}$' AND start_time ~ '^\d{2}:\d{2}$' AND end_time ~ '^\d{2}:\d{2}$') NOT VALID;
  END IF;
END $$;

-- 예약 생성(11/30 추가): 잠금 · 충돌 확인 · 삽입을 DB 안에서 한 번에 처리해 웹 → DB 왕복을 5회에서 1회로 줄인다.
-- 날짜별 advisory lock을 잡은 뒤 조회하므로(PL/pgSQL은 문장마다 새 스냅샷) 웹 서버가 여러 대여도 이중 예약이 생기지 않는다.
CREATE OR REPLACE FUNCTION create_reservation(p_room TEXT, p_name TEXT, p_date TEXT, p_start TEXT, p_end TEXT, p_machine TEXT)
RETURNS JSON LANGUAGE plpgsql AS $$
DECLARE
  c reservations;
  created reservations;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext(p_date));
  SELECT * INTO c FROM reservations
   WHERE date = p_date
     AND (machine = 'both' OR p_machine = 'both' OR machine = p_machine)
     AND NOT (end_time <= p_start OR start_time >= p_end)
   ORDER BY start_time LIMIT 1;
  IF FOUND THEN
    RETURN json_build_object('conflict', json_build_object(
      'machine', CASE WHEN p_machine = 'both' THEN (CASE WHEN c.machine = 'both' THEN 'washer' ELSE c.machine END) ELSE p_machine END,
      'start_time', c.start_time, 'end_time', c.end_time, 'room', c.room));
  END IF;
  INSERT INTO reservations (room, name, date, start_time, end_time, machine)
  VALUES (p_room, p_name, p_date, p_start, p_end, p_machine) RETURNING * INTO created;
  RETURN json_build_object('created', row_to_json(created));
END $$;
