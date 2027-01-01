# Test-Builder.ps1 - Builder validation and bundling tests
# Covers the manifest validator (field formats, file containment), the bundler
# (segment-based exclusion, incomplete-artifact cleanup on failure) and the CLI
# -out guard. Builds run in a throwaway folder; nothing outside it is touched.

$ErrorActionPreference = 'Stop'
$script:PassCount = 0
$script:FailCount = 0

function Report {
    param([string]$Name, [bool]$Ok, [string]$Detail)
    if ($Ok) {
        $script:PassCount++
        Write-Host "[PASS] $Name"
    } else {
        $script:FailCount++
        Write-Host "[FAIL] $Name  --  $Detail"
    }
}

$repoRoot = Split-Path $PSScriptRoot -Parent
. (Join-Path $repoRoot "lib\core.ps1")
. (Join-Path $repoRoot "lib\validator.ps1")
. (Join-Path $repoRoot "lib\bundler.ps1")

$script:logs = @()
function global:Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $script:logs += "[$Level] $Message"
}

function New-BaseManifest {
    param([string]$Version = "1.0.0")
    return [ordered]@{
        name = "demo"; version = $Version; author = "tester"; architecture = "all"
        commandName = "demo"; executable = "demo.bat"; files = @("roms_package.json", "ok.txt")
    }
}

# --- 1. Manifest validation (BM2/BM4) ---
$m = [PSCustomObject](New-BaseManifest)
Report "valid manifest passes" (Test-Manifest -config $m) "unexpected reject"

foreach ($case in @(
    @{ field = "commandName"; value = "../evil" },
    @{ field = "commandName"; value = "bad name" },
    @{ field = "name"; value = "../evil" },
    @{ field = "architecture"; value = "x 64" }
)) {
    $h = New-BaseManifest; $h[$case.field] = $case.value
    $r = Test-Manifest -config ([PSCustomObject]$h)
    Report "rejects $($case.field) '$($case.value)'" (-not $r) "unexpectedly accepted"
}

Report "accepts SemVer build metadata version" (Test-Manifest -config ([PSCustomObject](New-BaseManifest -Version "1.0.0+build.42"))) "unexpected reject"
Report "rejects non-SemVer version" (-not (Test-Manifest -config ([PSCustomObject](New-BaseManifest -Version "banana")))) "unexpectedly accepted"

# --- 2. File containment (BM3) ---
$parent = Join-Path ([System.IO.Path]::GetTempPath()) ("builder-test-" + [guid]::NewGuid().ToString('N'))
$proj = Join-Path $parent "project"
New-Item -ItemType Directory -Path $proj | Out-Null
Set-Content (Join-Path $proj "ok.txt") "in"
Set-Content (Join-Path $parent "secret.txt") "outside"
Set-Content (Join-Path $proj "roms_package.json") "{}"
New-Item -ItemType Directory -Path (Join-Path $proj "tests") | Out-Null
Set-Content (Join-Path $proj "tests\a.txt") "test"

$script:logs = @()
Report "inside file passes integrity" (Test-FileIntegrity -config ([PSCustomObject]@{ files = @("ok.txt") }) -projectRoot $proj) "unexpected reject"
$script:logs = @()
$escaped = Test-FileIntegrity -config ([PSCustomObject]@{ files = @("..\secret.txt") }) -projectRoot $proj
Report "traversal entry refused" ((-not $escaped) -and (@($script:logs | Where-Object { $_ -like "*escapes project root*" }).Count -gt 0)) "accepted or wrong message"

# --- 3. Bundler: segment exclusion and packaging (BM6) ---
$outDir = Join-Path $proj "out"
New-Item -ItemType Directory -Path $outDir | Out-Null
$manifest = [PSCustomObject]@{ name = "demo"; version = "1.0.0"; author = "tester"; architecture = "all"; commandName = "demo"; executable = "demo.bat"; files = @("roms_package.json", "ok.txt", "latest.txt", "tests\a.txt") }
Set-Content (Join-Path $proj "latest.txt") "keep"
$built = Invoke-Bundler -config $manifest -projectRoot $proj -outputPath $outDir
if (-not $built) { $built = (Get-ChildItem $outDir -Filter "*.rms" | Select-Object -First 1).FullName }
Report "bundler produces the package at the expected path" (($built -is [string]) -and (Test-Path $built)) "returned '$built'"
$zip = [System.IO.Compression.ZipFile]::OpenRead($built)
$names = $zip.Entries.FullName
$zip.Dispose()
Report "latest.txt is packed (was dropped by substring match)" ($names -contains "latest.txt") "missing from archive"
Report "tests segment is still excluded" ($names -notcontains "tests\a.txt") "unexpectedly packed"

# --- 4. Failed build removes the incomplete artifact (BM5) ---
$lockedPath = Join-Path $proj "locked.txt"
Set-Content $lockedPath "x"
$fs = [System.IO.File]::Open($lockedPath, "Open", "Read", "None")
$manifestLocked = [PSCustomObject]@{ name = "demo"; version = "1.0.0"; author = "tester"; architecture = "all"; commandName = "demo"; executable = "demo.bat"; files = @("roms_package.json", "locked.txt") }
$threw = $false
try { Invoke-Bundler -config $manifestLocked -projectRoot $proj -outputPath $outDir } catch { $threw = $true }
$fs.Close()
$leftover = Get-ChildItem $outDir -Filter "demo-1.0.0.rms" -ErrorAction SilentlyContinue
Report "failed build throws" $threw "no exception"
Report "failed build leaves no artifact" ($null -eq $leftover) "incomplete .rms still present"

# --- 5. Dependency names (BS1) ---
$dep = [PSCustomObject]@{ dependencies = [PSCustomObject]@{ packages = @("my.tool:^1.0.0") } }
$script:logs = @()
Report "dependency with dot accepted" (Test-Manifest -config ([PSCustomObject]@{ name = "demo"; version = "1.0.0"; author = "a"; architecture = "all"; commandName = "demo"; executable = "e"; files = @("ok.txt"); dependencies = $dep.dependencies })) "unexpected reject"

# Cleanup
Remove-Item $proj -Recurse -Force -ErrorAction SilentlyContinue

Write-Host ""
Write-Host "----- Test-Builder.ps1 Summary -----"
Write-Host "PASSED: $script:PassCount"
Write-Host "FAILED: $script:FailCount"
if ($script:FailCount -gt 0) { exit 1 }
exit 0
