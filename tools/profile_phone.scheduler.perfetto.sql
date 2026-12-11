-- Local analysis only: trace_processor_shell -q <this file> <trace>.
-- Check capture health and the eight phase-1 markers with profile_phone.perfetto.sql first.
-- Compare per-buffer rows against the Flutter frame log using the marker clocks.
WITH markers AS (
  SELECT s.ts, s.name, t.upid
  FROM slice s JOIN thread_track tt ON tt.id = s.track_id JOIN thread t USING (utid)
  WHERE s.name GLOB 'NVStart:1:smooth:*' OR s.name GLOB 'NVEnd:1:*'
), phase AS (
  SELECT a.upid, a.ts AS start_ts, b.ts AS end_ts
  FROM markers a JOIN markers b USING (upid)
  WHERE a.name GLOB 'NVStart:*' AND b.name GLOB 'NVEnd:*' AND b.ts > a.ts
), draws AS MATERIALIZED (
  SELECT d.id, d.ts, d.dur, t.utid
  FROM slice d JOIN thread_track tt ON tt.id = d.track_id JOIN thread t USING (utid)
  JOIN phase p USING (upid)
  WHERE d.name = 'GPURasterizer::Draw' AND d.dur > 0
    AND d.ts >= p.start_ts AND d.ts + d.dur <= p.end_ts
), buffers AS MATERIALIZED (
  SELECT d.ts AS draw_ts, d.dur AS draw_ns, d.utid, q.id, q.ts, q.dur
  FROM draws d JOIN descendant_slice(d.id) q
  WHERE q.name = 'queueBuffer' AND q.dur > 0
), raster_states AS MATERIALIZED (
  SELECT s.utid, s.ts, s.dur, s.state
  FROM thread_state s
  WHERE s.utid IN (SELECT DISTINCT utid FROM draws) AND s.dur > 0
), overlaps AS (
  SELECT b.id, s.state, MIN(b.ts+b.dur, s.ts+s.dur)-MAX(b.ts,s.ts) AS ns
  FROM buffers b JOIN raster_states s USING (utid)
  WHERE b.ts < s.ts+s.dur AND s.ts < b.ts+b.dur
)
SELECT b.draw_ts, b.draw_ns, b.ts AS queue_ts, b.dur AS queue_ns,
  SUM(CASE WHEN state = 'S' THEN ns ELSE 0 END) AS sleep_ns,
  SUM(CASE WHEN state = 'Running' THEN ns ELSE 0 END) AS running_ns,
  SUM(CASE WHEN state IN ('R', 'R+') THEN ns ELSE 0 END) AS runnable_ns,
  SUM(CASE WHEN state NOT IN ('S', 'Running', 'R', 'R+') THEN ns ELSE 0 END) AS other_ns,
  b.dur - COALESCE(SUM(ns), 0) AS uncovered_ns
FROM buffers b LEFT JOIN overlaps o USING (id)
GROUP BY b.id
ORDER BY b.draw_ts, b.ts;
