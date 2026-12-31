# ---------------------------------------------
# PACKAGE BUNDLING
# Creates an .rms package by zipping validated project files.
# HOW IT WORKS:
# 1. Build output filename: name-version.rms or name_arch-version.rms.
# 2. Collect files: always include roms_package.json, then add files from manifest.
# 3. Smart exclusion: skip .git, .vscode, builder.ps1, builder.bat, test folders.
# 4. Deduplicate file paths.
# 5. Create ZIP using native .NET ZipFile.
# 6. Log compression details at TRACE level.
# Throws on failure, returns nothing on success.
# ---------------------------------------------
function Invoke-Bundler {
    param($config, $projectRoot, $outputPath)

    $name = $config.name
    $version = $config.version
    $packageName = "$name-$version.rms"
    if ($config.architecture -and $config.architecture -ne "all") {
        $packageName = "${name}_$($config.architecture)-$version.rms"
    }

    $targetPath = Join-Path $outputPath $packageName

    Write-Log "Bundling package: $packageName" "INFO"

    # 1. Collect Files
    $pathsToPack = @()
    
    # Always include manifest
    $manifestPath = Join-Path $projectRoot "roms_package.json"
    if (Test-Path $manifestPath) {
        $pathsToPack += $manifestPath
    }

    # Add listed files with SMART EXCLUSION
    $ignoredPatterns = @(".git", ".vscode", "builder.ps1", "builder.bat")

    Write-Log "Initializing smart file collection..." "DEBUG"
    foreach ($file in $config.files) {
        $skip = $false
        foreach ($pattern in $ignoredPatterns) {
            if ($file -like "*$pattern*") {
                $skip = $true
                Write-Log "Smart Exclusion: Skipping prohibited pattern [$pattern] found in '$file'" "DEBUG"
                break
            }
        }

        # "test"/"tests" are checked separately from the four exact-name patterns above,
        # as a path SEGMENT rather than a bare substring - the old
        # combined check silently dropped any file whose path contained "test" anywhere,
        # e.g. "latest.txt", "attestation.json", "contest-rules.md".
        if (-not $skip) {
            $normalized = "/$($file.Replace('\','/'))/"
            if ($normalized -like "*/test/*" -or $normalized -like "*/tests/*") {
                $skip = $true
                Write-Log "Smart Exclusion: Skipping 'test'/'tests' path segment found in '$file'" "DEBUG"
            }
        }

        if (-not $skip) {
            # Resolve wildcards
            $resolved = Get-ChildItem -Path (Join-Path $projectRoot $file) -File -ErrorAction SilentlyContinue
            if ($resolved) {
                $pathsToPack += $resolved.FullName
            }
        }
    }

    # Deduplicate paths
    $uniquePaths = $pathsToPack | Select-Object -Unique

    # 2. Build the Zip (native .NET)
    if (Test-Path $targetPath) { 
        Write-Log "Overwriting existing package: $packageName" "TRACE"
        Remove-Item $targetPath -Force 
    }

    try {
        Add-Type -AssemblyName System.IO.Compression
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [System.IO.Compression.ZipFile]::Open($targetPath, [System.IO.Compression.ZipArchiveMode]::Create)
        
        foreach ($p in $uniquePaths) {
            $entryName = $p.Replace($projectRoot, "").TrimStart("\").TrimStart("/")
            
            # Capture the physical entry
            $entry = [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $p, $entryName)

            # 1. Standard TRACE Header (Prefixed)
            Write-Log "Tracing compression: $entryName" "TRACE"

            # 2. Detailed Properties (Clean Passthrough for Console)
            if ($global:VerboseLevel -ge 2) {
                $props = $entry | Select-Object Archive, CompressedLength, ExternalAttributes, FullName, LastWriteTime, Length, Name
                $propString = $props | Out-String
                
                # ON-SCREEN: Clean Look (No Prefix)
                Write-Host $propString -ForegroundColor Cyan
                
                # LOG FILE: Tight-Inline Audit (One Line, One Event)
                $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
                $jsonProps = $props | ConvertTo-Json -Compress
                "[$timestamp] [TRACE] [Builder] Details ($entryName): $jsonProps" | Out-File -FilePath $global:ROMs_MASTER_LOG -Append -Encoding utf8
            }
        }
        $zip.Dispose()
        Write-Log "Successfully built: $targetPath" "SUCCESS"
    } catch {
        if ($zip) { $zip.Dispose() }
        Write-Log "Failed to build package: $_" "ERROR"
        # Dispose() still finalizes whatever entries were already written - delete
        # the incomplete file so a failed build can't look like a real package.
        if (Test-Path $targetPath) {
            Write-Log "Removing incomplete package artifact: $targetPath" "WARN"
            Remove-Item $targetPath -Force -ErrorAction SilentlyContinue
        }
        throw $_
    }
}
