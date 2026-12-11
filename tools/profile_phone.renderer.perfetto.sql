-- Identify the active rendering path in the process that owns the phase marks.
-- Android Impeller/Vulkan acquires frames through SurfaceContextVK::AcquireNextSurface.
WITH process_slices AS (
  SELECT s.id, s.ts, s.dur, s.name, t.upid
  FROM slice s JOIN thread_track tt ON tt.id = s.track_id JOIN thread t USING (utid)
  WHERE t.upid IS NOT NULL
), phase AS (
  SELECT upid, MIN(CASE WHEN name GLOB 'NVStart:1:smooth:*' THEN ts END) AS begin,
         MAX(CASE WHEN name GLOB 'NVEnd:1:*' THEN ts END) AS end,
         SUM(name GLOB 'NVStart:1:smooth:*') AS starts,
         SUM(name GLOB 'NVEnd:1:*') AS ends
  FROM process_slices WHERE name GLOB 'NVStart:1:smooth:*' OR name GLOB 'NVEnd:1:*'
  GROUP BY upid
), evidence AS (
  SELECT p.upid,
    SUM(CASE WHEN c.name = 'RenderPassGLES::EncodeCommandsInReactor' THEN 1 ELSE 0 END) AS gles,
    SUM(CASE WHEN c.name = 'AcquireNextSurface' THEN 1 ELSE 0 END) AS vulkan,
    SUM(CASE WHEN c.name = 'GrDirectContext::flushAndSubmit' THEN 1 ELSE 0 END) AS skia
  FROM phase p JOIN process_slices d USING (upid)
  JOIN descendant_slice(d.id) c
  WHERE d.name = 'GPURasterizer::Draw' AND d.dur >= 0
    AND d.ts >= p.begin AND d.ts + d.dur <= p.end AND c.dur >= 0
    AND c.name IN ('RenderPassGLES::EncodeCommandsInReactor', 'AcquireNextSurface',
                  'GrDirectContext::flushAndSubmit')
  GROUP BY p.upid
)
SELECT IFNULL(p.starts = 1 AND p.ends = 1 AND p.end > p.begin, 0) AS complete,
  (SELECT COUNT(*) FROM process_slices f WHERE f.upid = p.upid
   AND f.ts BETWEEN p.begin AND p.end AND f.name GLOB 'NVFolder:1:*') AS folders,
  CASE
    WHEN e.skia > 0 AND e.gles = 0 AND e.vulkan = 0 THEN 'Skia'
    WHEN e.skia = 0 AND ((e.gles > 0) != (e.vulkan > 0)) THEN 'Impeller'
    ELSE 'Unknown'
  END AS renderer,
  CASE
    WHEN e.skia > 0 AND e.gles = 0 AND e.vulkan = 0 THEN 'OpenGL'
    WHEN e.gles > 0 AND e.vulkan = 0 AND e.skia = 0 THEN 'OpenGLES'
    WHEN e.vulkan > 0 AND e.gles = 0 AND e.skia = 0 THEN 'Vulkan'
    ELSE 'Unknown'
  END AS backend,
  (SELECT COUNT(*) FROM stats WHERE value > 0 AND (severity IN ('error', 'data_loss')
    OR name GLOB '*overrun*' OR name GLOB '*discard*')) AS trace_health_flags
FROM phase p LEFT JOIN evidence e USING (upid);
