# ---------------------------------------------
# MANIFEST VALIDATION (Strict)
# Validates roms_package.json against Trinity v1.1.0 schema requirements.
# HOW IT WORKS:
# 1. Reject deprecated 'installDir' field (Name-as-Folder standard).
# 2. Check all required fields: name, version, author, architecture, commandName, executable, files.
# 3. Verify files array is not empty.
# 4. Validate dependency syntax against regex: name:^1.0.0, name:~1.0.0, etc.
# Returns $true if valid, $false otherwise.
# ---------------------------------------------
function Test-Manifest {
    param($config)

    Write-Log "Validating roms_package.json..." "INFO"

    # installDir is explicitly forbidden (Standard Enforcement)
    if ($config.installDir) {
        Write-Log "Strict Validation Failed: 'installDir' is deprecated. Apps must use the 'Name-as-Folder' standard." "ERROR"
        return $false
    }
    Write-Log "Verified manifest is relocatable (No installDir)." "DEBUG"

    # Trinity v1.1.0 Required Fields
    $requiredFields = @("name", "version", "author", "architecture", "commandName", "executable", "files")
    $missing = @()

    foreach ($field in $requiredFields) {
        if (-not $config.$field) {
            $missing += $field
        }
    }

    if ($missing.Count -gt 0) {
        Write-Log "Strict Validation Failed. Missing fields: $($missing -join ', ')" "ERROR"
        return $false
    }
    Write-Log "Mandatory structural fields verified: $($requiredFields -join ', ')" "DEBUG"
    Write-Log "Architecture target identified as: $($config.architecture)" "DEBUG"

    # commandName must be a plain identifier token (mirrors the engine's Get-SafeName
    # allowlist) - this is the earliest point in the pipeline a
    # bad value can be caught, before it is ever zipped into a distributable package.
    $safeNamePattern = '^[A-Za-z0-9][A-Za-z0-9._-]*$'
    if ($config.commandName -notmatch $safeNamePattern) {
        Write-Log "Strict Validation Failed: 'commandName' ($($config.commandName)) must match $safeNamePattern (no spaces or path separators)." "ERROR"
        return $false
    }
    Write-Log "commandName format verified: $($config.commandName)" "DEBUG"

    # name/architecture feed $packageName / $targetPath in the bundler: plain tokens only.
    # Unvalidated, a crafted value escapes the output folder via ".." the same way an
    # unvalidated 'files' entry escapes the project root - and the bundler unconditionally
    # deletes whatever already exists at the output path before rebuilding it, so an escaped
    # output path becomes a delete of a file of the manifest author's choosing.
    foreach ($pathField in @("name", "architecture")) {
        if ($config.$pathField -notmatch $safeNamePattern) {
            Write-Log "Strict Validation Failed: '$pathField' ($($config.$pathField)) must match $safeNamePattern - it is used to build the output filename." "ERROR"
            return $false
        }
    }
    # version: the SemVer 2.0 grammar the manager parses. Only 0-9 A-Z a-z . + -
    # are allowed, so it cannot carry a path separator into the output filename.
    $semVerPattern = '^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$'
    if ("$($config.version)" -notmatch $semVerPattern) {
        Write-Log "Strict Validation Failed: 'version' ($($config.version)) must be SemVer 2.0, for example 1.2.3, 1.2.3-beta.1 or 1.2.3+build.5." "ERROR"
        return $false
    }

    # Verify Files Array
    if ($config.files.Count -eq 0) {
        Write-Log "Manifest 'files' array is empty. Nothing to pack." "ERROR"
        return $false
    }
    Write-Log "Found $($config.files.Count) physical assets in manifest." "DEBUG"

    # Validate Dependency Syntax (Trinity v1.1.0 Object Model)
    if ($config.dependencies) {
        # Support for new 'packages' list within dependencies object
        $packageDeps = @()
        if ($config.dependencies.packages) {
            $packageDeps = @($config.dependencies.packages)
        } elseif ($config.dependencies -is [System.Array] -or $config.dependencies -is [System.Collections.IEnumerable]) {
            # Backward compatibility for flat array (Warn but allow for now)
            Write-Log "Legacy dependency format detected. Transitioning to object model is recommended." "WARN"
            $packageDeps = @($config.dependencies)
        }

        # Name portion matches the engine's Get-SafeName allowlist
        $depRegex = "^[A-Za-z0-9][A-Za-z0-9._-]*(?::(\^|~|>=|>|<=|<|=)?\s*\d+(?:\.\d+)?(?:\.\d+)?(?:-.+)?)?$"
        foreach ($d in $packageDeps) {
            if ($d -notmatch $depRegex) {
                Write-Log "Invalid dependency syntax: '$d'. Use 'name' or 'name:^1.2.0'." "ERROR"
                return $false
            }
        }
    }

    return $true
}

# ---------------------------------------------
# FILE INTEGRITY CHECK
# Verifies all files listed in manifest actually exist on disk.
# HOW IT WORKS:
# 1. Iterate through all files in manifest's files array.
# 2. Check if each file exists relative to project root.
# 3. Count missing files and abort build if any are absent.
# Returns $true if all files found, $false if any missing.
# ---------------------------------------------
function Test-FileIntegrity {
    param($config, $projectRoot)

    Write-Log "Verifying file integrity..." "INFO"
    $missingCount = 0

    foreach ($file in $config.files) {
        $fullPath = Join-Path $projectRoot $file
        if (-not (Test-Path $fullPath)) {
            Write-Log "Missing required file: $file" "ERROR"
            $missingCount++
            continue
        }
        # Containment: the resolved path must stay inside $projectRoot. Join-Path
        # does not collapse ".." segments, so without this check a manifest "files"
        # entry such as "..\..\..\Users\me\.ssh\id_rsa" resolves and passes Test-Path,
        # then gets silently read and zipped by Invoke-Bundler under its own literal
        # absolute path as the entry name.
        $resolvedFull = [System.IO.Path]::GetFullPath($fullPath)
        # Trailing separator appended before the prefix check so "C:\build\myapp2\.."
        # can't false-positive-match a root of "C:\build\myapp" (classic prefix-check bug).
        $rootFull = [System.IO.Path]::GetFullPath($projectRoot).TrimEnd('\','/') + [System.IO.Path]::DirectorySeparatorChar
        if (-not $resolvedFull.StartsWith($rootFull, [System.StringComparison]::OrdinalIgnoreCase)) {
            Write-Log "Manifest 'files' entry escapes project root: '$file' -> '$resolvedFull'" "ERROR"
            $missingCount++
        }
    }

    if ($missingCount -gt 0) {
        Write-Log "$missingCount files missing. Build aborted." "ERROR"
        return $false
    }

    Write-Log "All listed files verified." "SUCCESS"
    return $true
}
