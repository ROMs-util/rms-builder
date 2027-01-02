# Changelog - builder (Package Builder)

All notable changes to the `builder` tool will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [Unreleased] - 2026-06-11

## [v0.2.0] - 2027-01-02
### Security
- **Validate manifest field formats before building**: `lib/validator.ps1` - `commandName`, `name` and `architecture` must be plain identifier tokens and `version` must be SemVer 2.0 (the grammar the manager parses, so `1.0.0+build.42` stays valid). Unvalidated, a crafted value turned a build into a deletion or write outside the output folder.
- **Contain manifest `files` entries to the project root**: `lib/validator.ps1` - a `..` entry passed the existence test and was silently zipped into the package under its absolute path, exfiltrating any file the build process could read.
- **Sign packages with the author key**: `builder.ps1`, `lib/bundler.ps1` - `-sign <private.xml> -pubkey <public.xml>` signs the exact package bytes and publishes the canonical public key as `.rms.pub`; keys are validated before anything is built and a signing failure exits 1 with a do-not-publish message.

### Fixed
- **A failed build no longer leaves an incomplete package**: `lib/bundler.ps1` - the partially written `.rms` at the real output path is removed, so a failed build cannot look like a package.
- **`test` matches as a path segment, not a substring**: `lib/bundler.ps1` - `latest.txt`, `attestation.json` and similar files are packed again; `tests/` folders stay excluded, and a top-level file literally named `test.ps1` is packed when listed.
- **Dependency names follow the engine's allowlist**: `lib/validator.ps1` - dots and underscores are accepted and a leading hyphen is refused.
- **`-out` with no path warns instead of misbehaving**: `builder.ps1` - a missing next token or another flag no longer builds into a folder named like the flag.
- **Start pwsh 7 from the launcher**: `builder.bat` - no launch site uses Windows PowerShell 5.1.
- **Dead globals removed**: `builder.ps1`, `lib/core.ps1` - the never-read verbosity boolean, temp path and architecture detection.

### Added
- `tests/Test-Builder.ps1`: validator and bundler suite (15 checks) covering field formats, containment, segment exclusion, failed-build cleanup and dependency names.
- `Invoke-Bundler` returns the full path of the built package.

### Changed
- A top-level file named `test.ps1` is now packed if the manifest lists it (listing a file is an explicit request to ship it).


## [0.1.0] - 2026-05-31
### Added
- **Industrial Diagnostic Standardization**:
  - **Dual-Target Logging:** Ported the refactored `Write-Log` logic. Level 3 (RAW) now provides Pretty-Printed Magenta JSON in the console while maintaining Tight-Inline compressed JSON in log files.
  - **RAW Telemetry:** Implemented architectural visibility in the router for raw command-line arguments and raw manifest data.
  - **Logic Milestones (DEBUG):** Hardened the logic layer with descriptive DEBUG logs in the Bundler (Smart Exclusion justifications) and Validator (Verification steps and target identification).
  - **File-by-File Physical Truth (TRACE):** Implemented a "Hybrid Visual" standard for compression tracing: a standard TRACE header followed by a clean, vertical property dump for the console, and a JSON audit entry for the log file.
  - **Variable Purity:** Standardized all global variables to use the **`$global:ROMs_`** hierarchy and purged legacy/double-underscore variants.
  - **Anti-Ghost Mandate:** All diagnostic logs are now physically verified via `Test-Path` before emission to ensure honesty.
- **Robustness**:
  - Hardened argument parsing and router logic using array sub-expressions `@($args | ...)` to prevent null-indexing crashes.
  - Explicitly loaded `System.IO.Compression` assemblies to ensure consistent behavior across PowerShell versions.

## [5cc1118] - 2026-05-23
### Added
- **Trinity v1.1.0 Logic Sync**:
  - Hardened validator to enforce mandatory `author` and `architecture` fields.
  - Implemented explicit blocking of deprecated `installDir` field.
  - Upgraded dependency validation to support object-based manifest structures.

---

## [8b6062a] - 2026-05-16
### Added
- **Modular Refactor:** Fully stabilized the multi-file architecture (`core`, `help`, `validator`, `bundler`) for cleaner maintenance.
- **Documentation Overhaul:** Finalized Persona-Driven guides (Creator/Maintainer) and OS Hook specifications.

### Changed
- **Router Logic:** Hardened `builder.ps1` to ensure reliable library sourcing across different execution contexts.

---

## [ff4a877] - 2026-05-15
### Added
- **Wildcard Support:** Manifest-listed files now support standard wildcards (e.g., `lib/*.ps1`).
- **Industrial Strength Bundling:** Upgraded the compression engine to native .NET `[System.IO.Compression.ZipFile]` for performance and reliability.

### Changed
- **Metadata Keying:** Switched to package-name-based identification for consistency with the manager and engine.

### Fixed
- **Duplicate Path Error:** Implemented unique path filtering during file collection to prevent build failures on redundant manifest entries.
- **Assembly Loading:** Explicitly load `System.IO.Compression` to ensure `ZipArchiveMode` availability across all PowerShell versions.
