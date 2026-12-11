# Compares Impeller (OpenGLES or Vulkan) and Skia/OpenGL. Unknown or mixed
# rendering paths are rejected. System traces are local diagnostics, not artifacts.
param(
    [Parameter(Mandatory)][ValidatePattern('^[a-zA-Z0-9_.:-]+$')][string]$Serial,
    [Parameter(Mandatory)][string]$TraceProcessor,
    [string]$Adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe",
    [string]$OutputRoot = "$env:LOCALAPPDATA\Temp\opencode"
)
$ErrorActionPreference = 'Stop'
$package = 'com.notevibe.notevibe.profile'
$TraceProcessor = (Resolve-Path -LiteralPath $TraceProcessor).Path
$installed = & $Adb -s $Serial shell pm path $package
if ($LASTEXITCODE -ne 0 -or -not ($installed -match '^package:')) {
    throw 'Install and verify the isolated profile APK first.'
}
$accessibility = & $Adb -s $Serial shell settings get secure enabled_accessibility_services
if ($LASTEXITCODE -ne 0 -or (($accessibility -join '').Trim() -notin @('', 'null'))) {
    throw 'Automatic gestures require a run without active accessibility services. No settings were changed.'
}
$id = 'nv-render-' + [guid]::NewGuid().ToString('N').Substring(0, 12)
$dir = (New-Item -ItemType Directory -Path (Join-Path $OutputRoot $id)).FullName
Write-Host "Local logs and traces: $dir"
$sql = Join-Path $PSScriptRoot 'profile_phone.renderer.perfetto.sql'

$rows = @()
try {
    $run = 0
    foreach ($renderer in 'Impeller', 'Skia', 'Skia', 'Impeller') {
        $run++
        $name = "$run-$renderer"
        $trace = Join-Path $dir "$name.perfetto-trace"
        $log = Join-Path $dir "$name.log"
        $remote = "/data/misc/perfetto-traces/$id-$name.perfetto-trace"
        Get-Content "$PSScriptRoot\profile_phone.scheduler.perfetto.txt" -Raw |
            & $Adb -s $Serial shell perfetto --background --txt -c - -o $remote
        if ($LASTEXITCODE -ne 0) { throw 'Perfetto start failed.' }
        & "$PSScriptRoot\profile_phone.ps1" -Serial $Serial -Adb $Adb -Output $log -TraceSystrace -Renderer $renderer
        & $Adb -s $Serial pull $remote $trace
        if ($LASTEXITCODE -ne 0) { throw 'Trace pull failed.' }
        & $Adb -s $Serial shell rm -f $remote
        if ($LASTEXITCODE -ne 0) { Write-Warning "Could not remove the copied trace from the phone: $remote" }
        $check = @(& $TraceProcessor -q $sql $trace | ConvertFrom-Csv)
        if ($LASTEXITCODE -ne 0 -or $check.Count -ne 1 -or $check[0].complete -ne '1' -or
            $check[0].folders -ne '6' -or $check[0].renderer -ne $renderer) {
            throw "Could not verify the renderer and first-phase markers: $name"
        }
        $evidence = $check[0]
        $lines = Get-Content -LiteralPath $log
        $slowFrames = @($lines | Where-Object { $_ -match 'NV_PROFILE_FRAME ' } |
            ForEach-Object { ($_ -replace '^.*NV_PROFILE_FRAME ', '') | ConvertFrom-Json })
        foreach ($line in $lines | Where-Object { $_ -match 'NV_PROFILE_RESULT ' }) {
            $phase = ($line -replace '^.*NV_PROFILE_RESULT ', '') | ConvertFrom-Json
            $slow = @($slowFrames | Where-Object { $_.phase -eq $phase.phase -and $_.raster_us -gt 16667 }).Count
            $rows += [pscustomobject]@{
                run = $run; renderer = $renderer; backend = $evidence.backend
                phase = $phase.phase; mode = $phase.mode
                frames = $phase.frames; raster_p95_ms = $phase.raster_p95_ms
                slow_raster_frames = $slow; slow_raster_percent = [Math]::Round(100 * $slow / $phase.frames, 2)
                trace_health_flags = [int]$evidence.trace_health_flags
            }
        }
    }
    if (@($rows | Where-Object { $_.renderer -eq 'Impeller' } |
            Select-Object -ExpandProperty backend -Unique).Count -ne 1) {
        Write-Warning 'Impeller changed backend between runs; compare those runs separately.'
    }
    $rows | Export-Csv -LiteralPath (Join-Path $dir 'summary.csv') -NoTypeInformation
    $rows | Format-Table -AutoSize
} finally {
    & $Adb -s $Serial shell am force-stop $package
}
