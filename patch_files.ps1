[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })]
    [string] $DestinationRoot
)

$ErrorActionPreference = 'Stop'

$patchedDirectory = Join-Path $PSScriptRoot 'patched'

if (-not (Test-Path -LiteralPath $patchedDirectory -PathType Container)) {
    throw "Patched directory not found: $patchedDirectory"
}

if (-not (Test-Path -LiteralPath $destinationRoot -PathType Container)) {
    throw "Destination root directory not found: $destinationRoot"
}

$sourceFiles = Get-ChildItem -LiteralPath $patchedDirectory -Recurse -File

if ($sourceFiles.Count -eq 0) {
    throw "No files found in patched directory: $patchedDirectory"
}

foreach ($sourceFile in $sourceFiles) {
    $relativePath = [System.IO.Path]::GetRelativePath($patchedDirectory, $sourceFile.FullName)
    $destinationFile = Join-Path $destinationRoot $relativePath
    $destinationDirectory = [System.IO.Path]::GetDirectoryName($destinationFile)

    if (-not (Test-Path -LiteralPath $destinationDirectory -PathType Container)) {
        [void][System.IO.Directory]::CreateDirectory($destinationDirectory)
    }

    Copy-Item -LiteralPath $sourceFile.FullName -Destination $destinationFile -Force
    Write-Host "Copied '$($sourceFile.FullName)' to '$destinationFile'"
}