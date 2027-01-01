# ---------------------------------------------
# PACKAGE SIGNING
# Signs a built .rms package with the author's private key and writes the matching public key
# next to it, so roms can later check that the package really comes from this author.
# HOW IT WORKS:
# 1. Read the private and the public key (both are RSA keys in XML form). Refuse a "public"
#    key file that still contains private key parts, and a key shorter than 2048 bits.
# 2. Sign the exact bytes of the package with RSA + SHA-256 -> <FilePath>.sig (base64, one line).
# 3. Check the new signature with the public key (catches a private and a public key that do not belong together).
# 4. Write the public key, in canonical form, to <FilePath>.pub.
# Throws on any failure. Upload all three files with the release: name.rms, name.rms.sig, name.rms.pub.
# Example: Add-RomsFileSignature -FilePath .\dist\tool-1.0.0.rms -PrivateKeyPath .\me_PRIVATE.xml -PublicKeyPath .\me_public.xml
# ---------------------------------------------
function Add-RomsFileSignature {
    param([string]$FilePath, [string]$PrivateKeyPath, [string]$PublicKeyPath)

    foreach ($p in @($FilePath, $PrivateKeyPath, $PublicKeyPath)) {
        if (-not $p -or -not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "File not found: $p" }
    }
    # The .NET file calls below need a full path (PowerShell's current folder is not always .NET's).
    $target = (Resolve-Path -LiteralPath $FilePath).ProviderPath

    $signer  = [System.Security.Cryptography.RSACryptoServiceProvider]::new()
    $checker = [System.Security.Cryptography.RSACryptoServiceProvider]::new()
    try {
        $signer.FromXmlString((Get-Content -LiteralPath $PrivateKeyPath -Raw))
        # (RSACryptoServiceProvider.PublicOnly is not reliable outside Windows, so ask for the private part itself.)
        try { [void]$signer.ExportParameters($true) } catch { throw "$PrivateKeyPath holds a PUBLIC key. -sign needs the PRIVATE key file." }
        $checker.FromXmlString((Get-Content -LiteralPath $PublicKeyPath -Raw))
        $hasPrivatePart = $true
        try { [void]$checker.ExportParameters($true) } catch { $hasPrivatePart = $false }
        if ($hasPrivatePart) { throw "$PublicKeyPath contains PRIVATE key parts. -pubkey needs the PUBLIC key file; never publish the private one." }
        if ($checker.KeySize -lt 2048) { throw "The key is only $($checker.KeySize) bits. Use at least 2048 (3072 is recommended)." }

        $bytes = [System.IO.File]::ReadAllBytes($target)
        $sig = $signer.SignData($bytes, "SHA256")
        if (-not $checker.VerifyData($bytes, "SHA256", $sig)) { throw "The -sign key and the -pubkey key are not a pair." }

        [System.IO.File]::WriteAllText("$target.sig", [Convert]::ToBase64String($sig))
        [System.IO.File]::WriteAllText("$target.pub", $checker.ToXmlString($false))
        Write-Log "Signed $target (wrote .sig and .pub next to it)." "SUCCESS"
    } finally {
        $signer.Dispose()
        $checker.Dispose()
    }
}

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
# Throws on failure, returns the full path of the built package on success.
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
        return $targetPath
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
