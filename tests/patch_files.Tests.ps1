#Requires -Version 7.3
$ErrorActionPreference = 'Stop'
$scriptPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'patch_files.ps1'
$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) "patch-files-$([guid]::NewGuid())"
$patched = Join-Path $testRoot 'patched'
$destination = Join-Path $testRoot 'demo_alz\pwsh_gen_tf'

function Assert-True([bool]$condition, [string]$message) {
    if (-not $condition) { throw $message }
}

try {
    [void][System.IO.Directory]::CreateDirectory($patched)
    Copy-Item -LiteralPath $scriptPath -Destination $testRoot
    $testScript = Join-Path $testRoot 'patch_files.ps1'

    $failure = $null
    try { & $testScript } catch { $failure = $_ }
    Assert-True ($null -ne $failure -and $failure.ToString().Contains('Destination root directory not found')) 'A missing destination root must fail.'

    [void][System.IO.Directory]::CreateDirectory($destination)
    $nestedSource = Join-Path $patched 'local-output\modules\config-[test]'
    [void][System.IO.Directory]::CreateDirectory($nestedSource)
    Set-Content -LiteralPath (Join-Path $patched 'local-output\main.config.tf') -Value 'new root content'
    Set-Content -LiteralPath (Join-Path $nestedSource 'variables.tf') -Value 'nested content'

    & $testScript
    $rootFile = Join-Path $destination 'local-output\main.config.tf'
    $nestedFile = Join-Path $destination 'local-output\modules\config-[test]\variables.tf'
    Assert-True ((Get-Content -LiteralPath $rootFile -Raw).Trim() -ceq 'new root content') 'Missing destination directories must be created.'
    Assert-True ((Get-Content -LiteralPath $nestedFile -Raw).Trim() -ceq 'nested content') 'Nested paths containing wildcard characters must be copied literally.'

    Set-Content -LiteralPath $rootFile -Value 'old content'
    & $testScript
    Assert-True ((Get-Content -LiteralPath $rootFile -Raw).Trim() -ceq 'new root content') 'Existing destination files must be overwritten.'
    Write-Host 'patch_files tests passed.'
}
finally {
    if (Test-Path -LiteralPath $testRoot) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force
    }
}
