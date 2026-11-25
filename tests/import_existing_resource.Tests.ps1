#Requires -Version 7.3
$ErrorActionPreference = 'Stop'
$scriptPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'import_existing_resource.ps1'
$testLog = Join-Path ([System.IO.Path]::GetTempPath()) "terraform-import-$([guid]::NewGuid()).log"
$testProject = Join-Path ([System.IO.Path]::GetTempPath()) "terraform-import-project-$([guid]::NewGuid())"
$address = 'module.management_groups[0].azapi_resource.role_definitions["alz/Network-Subnet-Contributor"]'
$id = '/providers/Microsoft.Management/managementGroups/alz/providers/Microsoft.Authorization/roleDefinitions/example'
$box = [char]0x2502
$end = [char]0x2575
$errorBlock = @"
$([char]0x2577)
$box Error: Resource already exists
$box
$box   with $address,
$box   on main.tf line 1:
$box
$box a resource with the ID
$box "$id" already
$box exists - to be managed via Terraform this resource needs to be imported
$end
"@

function terraform {
    $global:calls.Add(@($args))
    $global:LASTEXITCODE = 0
    switch ($args[1]) {
        'state' {
            if ($args[2] -eq 'pull') {
                if ($global:failPull) {
                    $global:LASTEXITCODE = 1
                    return
                }
                return $global:stateJson
            }
            return $global:stateAddresses
        }
        'import' {
            if ($global:failImport) { $global:LASTEXITCODE = 1 }
        }
    }
}

function Reset-Mock {
    $global:calls = [System.Collections.Generic.List[object]]::new()
    $global:stateJson = '{"resources":[]}'
    $global:stateAddresses = @()
    $global:failPull = $false
    $global:failImport = $false
}

function Assert-True([bool]$condition, [string]$message) {
    if (-not $condition) { throw $message }
}

function Assert-Fails([scriptblock]$action, [string]$expected) {
    $failure = $null
    try { & $action } catch { $failure = $_ }
    Assert-True ($null -ne $failure -and $failure.ToString().Contains($expected)) "Expected failure containing '$expected'; got '$failure'."
}

try {
    Set-Content -LiteralPath $testLog -Value $errorBlock -Encoding utf8
    Reset-Mock
    $output = @(& $scriptPath -LogPath $testLog -ProjectPath $PSScriptRoot 6>&1)
    Assert-True ($global:calls.Count -eq 0) 'Preview must not call Terraform.'
    Assert-True (@($output | Where-Object { "$_" -ceq 'Resources to import: 1' }).Count -eq 1) 'Preview must show the candidate count.'

    Reset-Mock
    $output = @(& {
        $ConfirmPreference = 'Low'
        & $scriptPath -LogPath $testLog -ProjectPath $PSScriptRoot -Execute 6>&1
    })
    Assert-True ($global:calls.Count -eq 3) 'Expected state pull, state list, and one import.'
    Assert-True (@($output | Where-Object { "$_" -ceq 'Resources to import: 1' }).Count -eq 1) 'Execution must show the candidate count.'
    $import = $global:calls[2]
    Assert-True ($import[4] -ceq $address -and $import[5] -ceq $id) 'Import arguments must preserve the indexed address and ID.'
    $escapedProject = $PSScriptRoot.Replace("'", "''")
    $expectedCommand = "Running: terraform '-chdir=$escapedProject' 'import' '-input=false' '-no-color' '$address' '$id'"
    Assert-True (@($output | Where-Object { "$_" -ceq $expectedCommand }).Count -eq 1) 'The actual import command must be logged with copyable PowerShell quoting.'
    $commandRecord = @($output | Where-Object { "$_" -ceq $expectedCommand })[0]
    Assert-True ($commandRecord -is [System.Management.Automation.InformationRecord] -and $commandRecord.Tags -notcontains 'PSHOST') 'The import command must be emitted as information, not host output.'

    Reset-Mock
    $quotedAddress = $address.Replace('Network-Subnet-Contributor', "O'Brien")
    $quotedId = "$id-O'Brien"
    Set-Content -LiteralPath $testLog -Value $errorBlock.Replace($address, $quotedAddress).Replace($id, $quotedId) -Encoding utf8
    $output = @(& $scriptPath -LogPath $testLog -ProjectPath $PSScriptRoot -Execute -Confirm:$false 6>&1)
    $command = @($output | Where-Object { "$_" -clike 'Running: terraform *' })
    Assert-True ($command.Count -eq 1 -and "$($command[0])".Contains("O''Brien")) 'Logged arguments must escape PowerShell single quotes.'
    Assert-True ($global:calls[2][4] -ceq $quotedAddress -and $global:calls[2][5] -ceq $quotedId) 'Quoting the log must not change actual arguments.'

    Reset-Mock
    Set-Content -LiteralPath $testLog -Value "$errorBlock`n$errorBlock" -Encoding utf8
    $output = @(& $scriptPath -LogPath $testLog -ProjectPath $PSScriptRoot -Execute -Confirm:$false 6>&1)
    Assert-True ($global:calls.Count -eq 3) 'Duplicate error blocks should be imported only once.'
    Assert-True (@($output | Where-Object { "$_" -ceq 'Resources to import: 1' }).Count -eq 1) 'Duplicate error blocks must not inflate the count.'

    Reset-Mock
    $secondAddress = $address.Replace('Network-Subnet-Contributor', 'Another-Role')
    $secondId = "$id-second"
    $secondBlock = $errorBlock.Replace($address, $secondAddress).Replace($id, $secondId)
    Set-Content -LiteralPath $testLog -Value "$([char]27)[31m$errorBlock$([char]27)[0m`n$secondBlock" -Encoding utf8
    $output = @(& $scriptPath -LogPath $testLog -ProjectPath $PSScriptRoot -Execute -Confirm:$false 6>&1)
    Assert-True ($global:calls.Count -eq 4 -and $global:calls[3][4] -ceq $secondAddress -and $global:calls[3][5] -ceq $secondId) 'Multiple ANSI-colored errors must import their own addresses and IDs.'
    Assert-True (@($output | Where-Object { "$_" -ceq 'Resources to import: 2' }).Count -eq 1) 'Multiple unique candidates must be counted.'

    Reset-Mock
    Set-Content -LiteralPath $testLog -Value "$errorBlock`n$($errorBlock.Replace($id, "$id-conflict"))" -Encoding utf8
    Assert-Fails { & $scriptPath -LogPath $testLog -ProjectPath $PSScriptRoot -Execute -Confirm:$false } 'Conflicting'
    Assert-True ($global:calls.Count -eq 0) 'Conflicts must fail before invoking Terraform.'

    Reset-Mock
    Set-Content -LiteralPath $testLog -Value "$errorBlock`n$($errorBlock.Replace($id, ''))" -Encoding utf8
    Assert-Fails { & $scriptPath -LogPath $testLog -ProjectPath $PSScriptRoot -Execute -Confirm:$false } 'exactly one'
    Assert-True ($global:calls.Count -eq 0) 'Malformed blocks must fail before invoking Terraform.'

    Reset-Mock
    Set-Content -LiteralPath $testLog -Value $errorBlock -Encoding utf8
    $global:stateAddresses = @($address)
    Assert-Fails { & $scriptPath -LogPath $testLog -ProjectPath $PSScriptRoot -Execute -Confirm:$false } 'Address already exists'
    Assert-True ($global:calls.Count -eq 2) 'An existing address must not be imported.'

    Reset-Mock
    $global:stateAddresses = @($address)
    $global:stateJson = @{
        resources = @(@{
            mode = 'managed'
            module = 'module.management_groups[0]'
            type = 'azapi_resource'
            name = 'role_definitions'
            instances = @(@{ index_key = 'alz/Network-Subnet-Contributor'; attributes = @{ id = $id } })
        })
    } | ConvertTo-Json -Depth 10 -Compress
    $output = @(& $scriptPath -LogPath $testLog -ProjectPath $PSScriptRoot -Execute -Confirm:$false 6>&1)
    Assert-True ($global:calls.Count -eq 2) 'A matching state binding must be skipped on reruns.'
    Assert-True (@($output | Where-Object { "$_" -ceq 'Resources remaining to import: 0' }).Count -eq 1) 'Reruns must report the remaining count.'
    $global:stateJson = $global:stateJson.Replace($id, "$id-other")
    Assert-Fails { & $scriptPath -LogPath $testLog -ProjectPath $PSScriptRoot -Execute -Confirm:$false } 'Address already exists'

    Reset-Mock
    $global:stateJson = @{ resources = @(@{ mode = 'managed'; instances = @(@{ attributes = @{ id = $id } }) }) } | ConvertTo-Json -Depth 10 -Compress
    Assert-Fails { & $scriptPath -LogPath $testLog -ProjectPath $PSScriptRoot -Execute -Confirm:$false } 'Resource ID already exists'
    Assert-True ($global:calls.Count -eq 2) 'An existing ID must not be imported.'

    Reset-Mock
    $global:stateJson = @{ resources = @(@{ mode = 'data'; instances = @(@{ attributes = @{ id = $id } }) }) } | ConvertTo-Json -Depth 10 -Compress
    & $scriptPath -LogPath $testLog -ProjectPath $PSScriptRoot -Execute -Confirm:$false
    Assert-True ($global:calls.Count -eq 3) 'A data source referencing the ID must not block import.'

    Reset-Mock
    $global:failPull = $true
    Assert-Fails { & $scriptPath -LogPath $testLog -ProjectPath $PSScriptRoot -Execute -Confirm:$false } 'state pull failed'
    Assert-True ($global:calls.Count -eq 1) 'A state pull failure must stop processing.'

    Reset-Mock
    $global:failImport = $true
    Assert-Fails { & $scriptPath -LogPath $testLog -ProjectPath $PSScriptRoot -Execute -Confirm:$false } 'Import failed'

    Reset-Mock
    & $scriptPath -LogPath $testLog -ProjectPath $PSScriptRoot -Execute -WhatIf
    Assert-True ($global:calls.Count -eq 0) '-WhatIf must not call Terraform.'

    $moduleFile = Join-Path $testProject '.terraform\modules\hub_and_spoke_vnet.dns_resolver\main.tf'
    New-Item -ItemType Directory -Path (Split-Path -Parent $moduleFile) -Force | Out-Null
    $brokenExpression = 'for_each = { for key, ruleset in azurerm_private_dns_resolver_dns_forwarding_ruleset.this : key => ruleset if var.lock != null }'
    $fixedExpression = 'for_each = var.lock != null ? azurerm_private_dns_resolver_dns_forwarding_ruleset.this : {}'
    Set-Content -LiteralPath $moduleFile -Value $brokenExpression -Encoding utf8
    Reset-Mock
    & $scriptPath -LogPath $testLog -ProjectPath $testProject -Execute -WhatIf
    Assert-True ((Get-Content -LiteralPath $moduleFile -Raw).Contains($brokenExpression)) 'WhatIf must not patch the module cache.'

    $output = @(& $scriptPath -LogPath $testLog -ProjectPath $testProject -Execute -Confirm:$false 6>&1)
    Assert-True ((Get-Content -LiteralPath $moduleFile -Raw).Contains($fixedExpression)) 'Execution must repair the known module expression before import.'
    Assert-True (@($output | Where-Object { "$_" -clike 'Patched DNS resolver*' }).Count -eq 1) 'The module repair must be logged.'
    Reset-Mock
    $output = @(& $scriptPath -LogPath $testLog -ProjectPath $testProject -Execute -Confirm:$false 6>&1)
    Assert-True (@($output | Where-Object { "$_" -clike 'Patched DNS resolver*' }).Count -eq 0) 'The repair must be idempotent.'

    Write-Host 'All import automation tests passed.'
} finally {
    Remove-Item -LiteralPath $testLog -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $testProject) {
        Remove-Item -LiteralPath $testProject -Recurse -Force
    }
}
