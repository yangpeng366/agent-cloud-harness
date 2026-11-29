# Phase 2.5 isolated smoke: directly exercise wiring without harness.
# Verifies: stub fallback when no baseline, stub fallback when baseline without
# current, real comparison when both baseline and current exist.

$ErrorActionPreference = 'Stop'

# Helper: replicate the Invoke-ScreenshotDiffAssertion body in isolation.
$libDir = Join-Path (Get-Location) 'scripts\lib'
. (Join-Path $libDir 'BaselineScreenshotStub.ps1')
. (Join-Path $libDir 'ScreenshotCompare.ps1')
. (Join-Path $libDir 'BaselinePng.ps1')

$tmpDir = Join-Path $env:TEMP 'phase25-smoke2'
if (Test-Path $tmpDir) { Remove-Item -Recurse -Force $tmpDir }
New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null
$baselineDir = Join-Path $tmpDir 'baseline'
$currentDir = Join-Path $tmpDir 'current'
New-Item -ItemType Directory -Force -Path $baselineDir | Out-Null
New-Item -ItemType Directory -Force -Path $currentDir | Out-Null

# Compare-ScreenshotSimilarity went pixel-based (System.Drawing LockBits) on 2026-11-27;
# this smoke still wrote 1000 arbitrary bytes to a *.png and compared them, so it died with
# "An object could not be created ... most likely due to invalid input" in Image.FromFile.
# Emit real PNGs so the smoke exercises the decoder the production path actually uses.
Add-Type -AssemblyName System.Drawing
function New-SolidTestPng {
    param([string]$Path, [System.Drawing.Color]$Color, [int]$Width = 40, [int]$Height = 30)
    $bitmap = New-Object System.Drawing.Bitmap($Width, $Height)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    try { $graphics.Clear($Color) } finally { $graphics.Dispose() }
    try { $bitmap.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png) } finally { $bitmap.Dispose() }
}

$pass = 0; $fail = 0
function Assert-True { param([bool]$Condition, [string]$Label)
    if ($Condition) { Write-Host "[OK]  $Label"; $script:pass++ }
    else { Write-Host "[FAIL] $Label"; $script:fail++ }
}
function Assert-Eq { param($Expected, $Actual, [string]$Label)
    if ($Expected -eq $Actual) { Write-Host "[OK]  $Label"; $script:pass++ }
    else { Write-Host "[FAIL] $Label expected='$Expected' actual='$Actual'"; $script:fail++ }
}
function Assert-True { param([bool]$Condition, [string]$Label)
    if ($Condition) { Write-Host "[OK]  $Label"; $script:pass++ }
    else { Write-Host "[FAIL] $Label"; $script:fail++ }
}

# Case 1: no baseline, no current -> phase_1_stub
$baseline1 = Resolve-BaselinePngPath -BaselineDirectory $baselineDir -TaskId 'task_a'
$stub1 = New-ScreenshotDiffStubReport -TaskId 'task_a' -BaselineDirectory $baselineDir -BaselinePath $baseline1
Assert-Eq 'phase_1_stub' $stub1.phase 'case1: phase_1_stub when no baseline'

# Case 2: baseline present, no current -> phase_2_with_baseline with Phase 2.5 note
$baselinePath = Join-Path $baselineDir 'task_b.png'
New-SolidTestPng -Path $baselinePath -Color ([System.Drawing.Color]::FromArgb(255, 128, 128, 128))
$baseline2 = Resolve-BaselinePngPath -BaselineDirectory $baselineDir -TaskId 'task_b'
$current2 = Join-Path $currentDir 'task_b.png'
$stub2 = if ($baseline2 -and -not (Test-Path -LiteralPath $current2)) {
    $stub = New-ScreenshotDiffStubReport -TaskId 'task_b' -BaselineDirectory $baselineDir -BaselinePath $baseline2
    $stub.note = 'Phase 2.5 pending: baseline PNG present but current PNG not captured yet'
    $stub
} else {
    New-ScreenshotDiffStubReport -TaskId 'task_b' -BaselineDirectory $baselineDir -BaselinePath $baseline2
}
Assert-Eq 'phase_2_with_baseline' $stub2.phase 'case2: phase_2_with_baseline when baseline present'
Assert-True ($stub2.note -match 'Phase 2.5 pending') 'case2: note updated to Phase 2.5 pending'

# Case 3: baseline + current (identical pixels) -> phase_2_5 similarity=1.0 PASS
New-SolidTestPng -Path $current2 -Color ([System.Drawing.Color]::FromArgb(255, 128, 128, 128))
$baseline3 = Resolve-BaselinePngPath -BaselineDirectory $baselineDir -TaskId 'task_b'
$compare3 = Compare-ScreenshotSimilarity -BaselinePath $baseline3 -CurrentPath $current2
$comp3 = New-ScreenshotDiffComparisonReport -TaskId 'task_b' -BaselinePath $baseline3 -CurrentPath $current2 -Similarity $compare3.similarity -Matched $compare3.matched
Assert-Eq 'phase_2_5_real_comparison' $comp3.phase 'case3: phase_2_5 when both present'
Assert-Eq 'PASS' $comp3.status 'case3: PASS for identical pixels'
Assert-Eq 1.0 $comp3.similarity 'case3: similarity=1.0'

# Case 4: baseline + current (fully different pixels) -> WARN
New-SolidTestPng -Path $current2 -Color ([System.Drawing.Color]::FromArgb(255, 0, 0, 0))
$compare4 = Compare-ScreenshotSimilarity -BaselinePath $baseline3 -CurrentPath $current2
$comp4 = New-ScreenshotDiffComparisonReport -TaskId 'task_b' -BaselinePath $baseline3 -CurrentPath $current2 -Similarity $compare4.similarity -Matched $compare4.matched
Assert-Eq 'WARN' $comp4.status 'case4: WARN for different pixels'
Assert-Eq $false $comp4.matched 'case4: matched=false for different pixels'
Assert-True ($comp4.similarity -lt 0.5) 'case4: low similarity'

Write-Host ''
Write-Host "=== Phase 2.5 wiring smoke: pass=$pass fail=$fail ==="
if ($fail -gt 0) { exit 1 } else { exit 0 }
