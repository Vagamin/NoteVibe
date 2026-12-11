param(
    [Parameter(Mandatory)][ValidatePattern('^[a-zA-Z0-9_.:-]+$')][string]$Serial,
    [string]$Adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe",
    [string]$Output = 'phone-profile-results.log',
    [switch]$TraceSystrace,
    [ValidateSet('Default', 'Impeller', 'Skia')][string]$Renderer = 'Default'
)
$ErrorActionPreference = 'Stop'
$package = 'com.notevibe.notevibe.profile'
# Only the isolated profile package is targeted. No install, clear, uninstall,
# global logcat clear, or interaction with the main NoteVibe package.
$installed = & $Adb -s $Serial shell pm path $package
if ($LASTEXITCODE -ne 0 -or -not ($installed -match '^package:')) {
    throw 'Install and verify the isolated profile APK first.'
}
$size = (& $Adb -s $Serial shell wm size | Select-Object -Last 1)
if ($size -notmatch '(\d+)x(\d+)') { throw "Cannot determine screen size: $size" }
$width = [int]$Matches[1]
$height = [int]$Matches[2]
function Assert-NoAccessibilityServices {
    $enabled = & $Adb -s $Serial shell settings get secure enabled_accessibility_services
    if ($LASTEXITCODE -ne 0 -or (($enabled -join '').Trim() -notin @('', 'null'))) {
        throw 'Automatic gestures require no enabled accessibility services. No settings were changed.'
    }
}
Assert-NoAccessibilityServices
$windows = & $Adb -s $Serial shell dumpsys window
if ($LASTEXITCODE -ne 0 -or ($windows -match 'isKeyguardShowing=true|mShowingLockscreen=true')) {
    throw 'Unlock the phone before starting the profile run. No gestures were sent.'
}
function Swipe([double]$x1, [double]$y1, [double]$x2, [double]$y2) {
    $focused = & $Adb -s $Serial shell dumpsys window
    if (-not ($focused | Where-Object { $_ -match 'mCurrentFocus=' -and $_ -match 'com\.notevibe\.notevibe\.profile/' })) {
        throw 'Profile app is not focused. No gesture sent; discard this run.'
    }
    & $Adb -s $Serial shell input swipe ([int]($width*$x1)) ([int]($height*$y1)) ([int]($width*$x2)) ([int]($height*$y2)) 300
    if ($LASTEXITCODE -ne 0) { throw 'Gesture failed; discard this run.' }
}
$logcat = $null
$results = [System.Collections.Generic.List[string]]::new()
$modes = @('smooth', 'economy', 'economy', 'smooth')
$started = 0
$finished = 0
try {
    & $Adb -s $Serial shell am force-stop $package
    if ($LASTEXITCODE -ne 0) { throw 'Could not stop the previous profile process.' }
    $launch = @('shell', 'am', 'start', '-W', '-n', "$package/com.notevibe.notevibe.MainActivity")
    if ($TraceSystrace) { $launch += @('--ez', 'trace-systrace', 'true') }
    if ($Renderer -ne 'Default') {
        $launch += @('--ez', 'enable-impeller', ($Renderer -eq 'Impeller').ToString().ToLowerInvariant())
    }
    $launchOutput = & $Adb -s $Serial @launch
    if ($LASTEXITCODE -ne 0 -or -not ($launchOutput -match '^Status:\s+ok\s*$')) {
        throw "Profile launch failed: $launchOutput"
    }
    $launchOutput | Write-Host
    $pidOutput = & $Adb -s $Serial shell pidof $package
    $appPid = ($pidOutput -join ' ').Trim()
    if ($LASTEXITCODE -ne 0 -or $appPid -notmatch '^\d+$') { throw 'Expected one profile process.' }
    $start = [System.Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $Adb
    # Include startup output even if launching the logcat reader was delayed.
    $start.Arguments = "-s $Serial logcat --pid=$appPid -v brief -T 500 flutter:I *:S"
    $start.UseShellExecute = $false
    $start.RedirectStandardOutput = $true
    $logcat = [System.Diagnostics.Process]::Start($start)
    $deadline = [DateTime]::UtcNow.AddSeconds(160)
    $pending = $logcat.StandardOutput.ReadLineAsync()
    while ([DateTime]::UtcNow -lt $deadline) {
        if (-not $pending.Wait(1000)) { continue }
        $line = $pending.Result
        if ($null -eq $line) { throw 'Logcat ended before results.' }
        $pending = $logcat.StandardOutput.ReadLineAsync()
        if ($line -notmatch 'NV_PROFILE_') { continue }
        if ($line -notmatch 'NV_PROFILE_FRAME ') { Write-Host $line }
        $results.Add($line)
        if ($line -match 'NV_PROFILE_START (\w+) phase=(\d+)$') {
            if ($started -ge $modes.Count -or $started -ne $finished -or
                [int]$Matches[2] -ne ($started + 1) -or $Matches[1] -ne $modes[$started]) {
                throw 'Unexpected phase start; no further gestures will be sent.'
            }
            $started++
            Assert-NoAccessibilityServices
            $gestureClock = [System.Diagnostics.Stopwatch]::StartNew()
            # Repeat exactly the same gesture sequence in both measurement
            # windows. Start near the card centre, avoiding navigation bars.
            for ($i = 0; $i -lt 3; $i++) {
                Swipe .5 .78 .5 .28
                Swipe .5 .28 .5 .78
                Swipe .85 .55 .15 .55
                Swipe .15 .55 .85 .55
            }
            $elapsed = $gestureClock.ElapsedMilliseconds
            $results.Add("NV_PROFILE_GESTURES elapsed_ms=$elapsed count=12")
            if ($elapsed -ge 24000) { throw 'Gestures exceeded safe measurement window; discard this run.' }
        }
        if ($line -match 'NV_PROFILE_RESULT ') {
            $data = ($line -replace '^.*NV_PROFILE_RESULT ', '') | ConvertFrom-Json
            if ($finished -ge $modes.Count -or $started -ne ($finished + 1) -or
                $data.phase -ne $started -or $data.mode -ne $modes[$finished] -or
                $data.folder_changes -ne 6 -or $data.frames -le 0) {
                throw 'Invalid phase result; discard this run.'
            }
            $finished++
        }
        if ($line -match 'NV_PROFILE_DONE') {
            if ($finished -ne $modes.Count) { throw 'Incomplete run: expected four phase results.' }
            $results | Set-Content -Encoding utf8 -LiteralPath $Output
            Write-Host "Results saved to $Output"
            return
        }
    }
    throw 'Profile timed out. Keep the phone unlocked and the profile app visible; discard this run.'
} finally {
    if ($null -ne $logcat) {
        if (-not $logcat.HasExited) { $logcat.Kill() }
        $logcat.Dispose()
    }
    & $Adb -s $Serial shell am force-stop $package
}
