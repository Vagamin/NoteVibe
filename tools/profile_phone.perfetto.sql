-- Run locally with trace_processor_shell. Do not publish system traces.
-- Reject a capture with reported loss or missing markers before comparing slices.
SELECT name, idx, value FROM stats
WHERE severity IN ('error', 'data_loss') AND value > 0;

-- Minimal gfx captures may omit process and thread names. Identify the PID
-- by the harness's own markers, and the raster track by its engine slices.
SELECT s.ts, s.name, p.pid AS pid
FROM slice s
JOIN thread_track tt ON tt.id = s.track_id
JOIN thread t USING (utid)
JOIN process p USING (upid)
WHERE s.name GLOB 'NVStart:*' OR s.name GLOB 'NVFolder:*' OR s.name GLOB 'NVEnd:*'
ORDER BY s.ts;

-- List draw intervals on the app's own raster thread within 250 ms of
-- a first-phase folder change. EXISTS avoids double-counting a draw.
WITH process_slices AS (
  SELECT s.ts, s.dur, s.name, p.upid, t.tid
  FROM slice s
  JOIN thread_track tt ON tt.id = s.track_id
  JOIN thread t USING (utid)
  JOIN process p USING (upid)
  WHERE s.dur >= 0
) , window AS (
  SELECT a.upid, a.ts AS start_ts, b.ts AS end_ts
  FROM process_slices a JOIN process_slices b USING (upid)
  WHERE a.name GLOB 'NVStart:1:*' AND b.name GLOB 'NVEnd:1:*' AND b.ts > a.ts
)
SELECT d.ts, d.tid, ROUND(d.dur / 1e6, 3) AS draw_ms,
  EXISTS (SELECT 1 FROM process_slices f WHERE f.upid = d.upid
    AND f.name GLOB 'NVFolder:1:*' AND ABS(f.ts - d.ts) <= 250000000) AS near_folder
FROM process_slices d JOIN window w USING (upid)
WHERE d.name = 'GPURasterizer::Draw' AND d.ts >= w.start_ts AND d.ts + d.dur <= w.end_ts
ORDER BY d.ts;
