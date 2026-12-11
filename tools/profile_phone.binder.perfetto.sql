-- Local analysis only: trace_processor_shell -q <this file> <trace>.
-- Use the marker clocks and Flutter log to identify slow raster frames.
INCLUDE PERFETTO MODULE android.binder;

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
  SELECT d.ts AS draw_ts, d.dur AS draw_ns, d.utid, q.ts, q.dur
  FROM draws d JOIN descendant_slice(d.id) q
  WHERE q.name = 'queueBuffer' AND q.dur > 0
), txns AS MATERIALIZED (
  SELECT z.draw_ts, z.draw_ns, z.ts AS queue_ts, z.dur AS queue_ns,
    b.binder_txn_id, b.binder_reply_id, b.client_ts, b.client_dur, b.server_pid, b.server_dur
  FROM buffers z LEFT JOIN android_binder_txns b
    ON b.client_utid = z.utid AND b.is_sync = 1 AND b.client_dur > 0
    AND b.client_ts >= z.ts AND b.client_ts + b.client_dur <= z.ts + z.dur
)
SELECT x.draw_ts, x.draw_ns, x.queue_ts, x.queue_ns, x.binder_txn_id,
  x.client_ts, x.client_dur, x.server_pid, x.server_dur,
  (SELECT SUM(s.dur) FROM descendant_slice(x.binder_reply_id) s
    WHERE s.name = 'waitForever' AND s.dur > 0) AS server_wait_ns
FROM txns x
ORDER BY x.draw_ts, x.queue_ts, x.client_ts;
