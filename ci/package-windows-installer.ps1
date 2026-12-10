param(
    [string]$ReleaseDirectory = 'build/windows/x64/runner/Release',
    [string]$OutputDirectory = 'dist',
    [string]$Version = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$release = (Resolve-Path -LiteralPath $ReleaseDirectory).Path
foreach ($required in @('lazer_nextgen.exe', 'flutter_windows.dll', 'data')) {
    if (-not (Test-Path -LiteralPath (Join-Path $release $required))) {
        throw "Missing Windows bundle component: $required"
    }
}

# The installer needs a numeric x.y.z for the Windows version resource. Tag
# builds hand in something like v2.1.300 and pre-release tags carry suffixes the
# resource cannot hold, so both paths are reduced to the numeric core; when
# nothing is passed, pubspec.yaml is the source of truth.
function Resolve-NumericVersion([string]$value) {
    $trimmed = $value.Trim()
    if ($trimmed.StartsWith('v') -or $trimmed.StartsWith('V')) {
        $trimmed = $trimmed.Substring(1)
    }
    $match = [regex]::Match($trimmed, '^\d+(\.\d+){0,2}')
    if (-not $match.Success) { return $null }
    $parts = $match.Value.Split('.')
    while ($parts.Count -lt 3) { $parts += '0' }
    return ($parts -join '.')
}

$numericVersion = $null
if ($Version) { $numericVersion = Resolve-NumericVersion $Version }
if (-not $numericVersion) {
    $pubspec = Join-Path $repositoryRoot 'pubspec.yaml'
    $line = Select-String -LiteralPath $pubspec -Pattern '^version:\s*(\S+)' | Select-Object -First 1
    if ($line) {
        $numericVersion = Resolve-NumericVersion $line.Matches[0].Groups[1].Value
    }
}
if (-not $numericVersion) {
    throw 'Could not determine a numeric x.y.z version from -Version or pubspec.yaml'
}

# Inno Setup 6 is installed by the workflow (choco install innosetup). Look where
# both the per-machine and the per-user installer put ISCC.exe before giving up.
$candidates = @(
    (Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe'),
    (Join-Path $env:ProgramFiles 'Inno Setup 6\ISCC.exe'),
    (Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe')
)
$iscc = $candidates |
    Where-Object { $_ -and (Test-Path -LiteralPath $_) } |
    Select-Object -First 1
if (-not $iscc) {
    $command = Get-Command 'ISCC.exe' -ErrorAction SilentlyContinue
    if ($command) { $iscc = $command.Source }
}
if (-not $iscc) {
    throw 'ISCC.exe not found; install Inno Setup 6 first (choco install innosetup)'
}

$output = if ([System.IO.Path]::IsPathRooted($OutputDirectory)) {
    $OutputDirectory
} else {
    Join-Path $repositoryRoot $OutputDirectory
}
New-Item -ItemType Directory -Path $output -Force | Out-Null

Push-Location $repositoryRoot
try {
    # Inno resolves relative source paths against the script's own directory, so
    # the icon is handed over as an absolute path instead of guessing at SourceDir.
    $isccArguments = @(
        "/DVersion=$numericVersion"
        "/DSourceDir=$release"
        "/O$output"
    )
    $icon = Join-Path $repositoryRoot 'windows\runner\resources\app_icon.ico'
    if (Test-Path -LiteralPath $icon) { $isccArguments += "/DIconFile=$icon" }
    $isccArguments += 'packaging\windows\Lazer.iss'

    Write-Host "Building the Windows installer for version $numericVersion"
    & $iscc @isccArguments
    if ($LASTEXITCODE -ne 0) {
        throw "Inno Setup failed with exit code $LASTEXITCODE"
    }
} finally {
    Pop-Location
}

$installer = Join-Path $output 'Lazer-Windows-x86_64-Setup.exe'
if (-not (Test-Path -LiteralPath $installer)) {
    throw 'Inno Setup produced no Lazer-Windows-x86_64-Setup.exe'
}
$size = (Get-Item -LiteralPath $installer).Length
if ($size -lt 1MB) {
    throw "The installer is suspiciously small ($size bytes); the payload is probably missing"
}

# The release job renames and re-hashes every asset; this sibling file makes the
# branch artifact self-checking the same way the ZIP already is.
$hash = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLowerInvariant()
"$hash  Lazer-Windows-x86_64-Setup.exe" | Set-Content -LiteralPath "$installer.sha256" -Encoding ascii

Get-Item -LiteralPath $installer | Format-Table Name, Length
