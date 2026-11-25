#Requires -Version 7.3
<#
.SYNOPSIS
Previews or imports resources reported by Terraform as already existing.
.EXAMPLE
.\import_existing_resource.ps1 -LogPath .\apply-errors.log
.EXAMPLE
.\import_existing_resource.ps1 -LogPath .\apply-errors.log -Execute
.EXAMPLE
.\import_existing_resource.ps1 -LogPath .\apply-errors.log -Execute *>&1 | Tee-Object -FilePath .\import.log -Encoding utf8
.DESCRIPTION
Capture complete Terraform error blocks in a UTF-8 log. Initialize the intended
backend and select the intended workspace before running this script. Review the
preview and confirm ownership before importing; importing changes Terraform
state, and a subsequent plan may propose changes to the existing resources.
Use -ProjectPath to override the default generated Terraform directory.
The candidate count excludes duplicate error blocks and is shown before imports.
Execution repairs the known DNS resolver ruleset-lock expression in the module
cache when present, reapplying the workaround if init has overwritten it.
On reruns, matching address/ID bindings already in state are skipped. Conflicting
bindings still stop execution before any imports.
-Execute runs without confirmation prompts unless -Confirm is explicitly supplied.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory)]
    [string]$LogPath,

    [string]$ProjectPath = (Join-Path $PSScriptRoot 'demo_alz\pwsh_gen_tf\local-output'),

    [switch]$Execute
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
if (-not $PSBoundParameters.ContainsKey('Confirm')) {
    $ConfirmPreference = 'None'
}

$project = (Resolve-Path -LiteralPath $ProjectPath).Path
if (-not (Test-Path -LiteralPath $project -PathType Container)) {
    throw "Terraform project path is not a directory: $project"
}

$log = Get-Content -LiteralPath $LogPath -Raw
$log = $log -replace '\x1b\[[0-?]*[ -/]*[@-~]', ''
$lines = $log -split '\r?\n' | ForEach-Object {
    $_ -replace "^\s*$([char]0x2502)\s?", ''
}

$blocks = [System.Collections.Generic.List[string]]::new()
$current = $null
foreach ($line in $lines) {
    if ($line -match '^\s*Error:\s*') {
        if ($null -ne $current) {
            $blocks.Add(($current -join "`n"))
        }
        if ($line -match '^\s*Error:\s*Resource already exists\s*$') {
            $current = [System.Collections.Generic.List[string]]::new()
        } else {
            $current = $null
        }
    } elseif ($null -ne $current -and $line.Trim() -eq [string][char]0x2575) {
        $blocks.Add(($current -join "`n"))
        $current = $null
    } elseif ($null -ne $current) {
        $current.Add($line)
    }
}
if ($null -ne $current) {
    $blocks.Add(($current -join "`n"))
}
if ($blocks.Count -eq 0) {
    throw "No 'Error: Resource already exists' blocks found in $LogPath."
}

$candidates = [System.Collections.Generic.List[object]]::new()
$addresses = [System.Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
$ids = [System.Collections.Generic.Dictionary[string,string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($block in $blocks) {
    $addressMatches = [regex]::Matches($block, '(?m)^\s*with\s+([^\r\n]+),\s*$')
    $idMatches = [regex]::Matches($block, '(?is)\ba resource with the ID\s+"([^"\r\n]+)"\s+already\s+exists\b')
    if ($addressMatches.Count -ne 1 -or $idMatches.Count -ne 1) {
        throw 'An existing-resource error did not contain exactly one Terraform address and quoted resource ID. No imports were attempted.'
    }
    $address = $addressMatches[0].Groups[1].Value.Trim()
    $id = $idMatches[0].Groups[1].Value
    if ($addresses.ContainsKey($address) -or $ids.ContainsKey($id)) {
        if ($addresses.ContainsKey($address) -and $ids.ContainsKey($id) -and
            $addresses[$address] -ieq $id -and $ids[$id] -ceq $address) {
            continue
        }
        throw "Conflicting Terraform addresses or resource IDs in the log. No imports were attempted."
    }
    $addresses[$address] = $id
    $ids[$id] = $address
    $candidates.Add([pscustomobject]@{ Address = $address; Id = $id })
}

Write-Host "Terraform project: $project"
Write-Host "Resources to import: $($candidates.Count)"
foreach ($candidate in $candidates) {
    Write-Host "Address: $($candidate.Address)`nID:      $($candidate.Id)"
}
if (-not $Execute -or $WhatIfPreference) {
    Write-Host 'Preview only. Review the candidates and rerun with -Execute to import.'
    return
}

$stateLines = & terraform "-chdir=$project" state pull
if ($LASTEXITCODE -ne 0) {
    throw "terraform state pull failed (exit $LASTEXITCODE); no imports were attempted."
}
$state = ($stateLines -join "`n") | ConvertFrom-Json
$stateAddresses = @(& terraform "-chdir=$project" state list)
if ($LASTEXITCODE -ne 0) {
    throw "terraform state list failed (exit $LASTEXITCODE); no imports were attempted."
}

$bindings = [System.Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
foreach ($resource in $state.resources) {
    if ($resource.mode -ne 'managed') {
        continue
    }
    $resourceAddress = "$($resource.type).$($resource.name)"
    if ($resource.module) {
        $resourceAddress = "$($resource.module).$resourceAddress"
    }
    foreach ($instance in $resource.instances) {
        $instanceAddress = $resourceAddress
        if ($null -ne $instance.index_key) {
            $instanceAddress += "[$(ConvertTo-Json -InputObject $instance.index_key -Compress)]"
        }
        if ($instance.attributes.id) {
            $bindings[$instanceAddress] = [string]$instance.attributes.id
        }
    }
}
$pending = [System.Collections.Generic.List[object]]::new()
foreach ($candidate in $candidates) {
    if ($stateAddresses -ccontains $candidate.Address) {
        if ($bindings.ContainsKey($candidate.Address) -and $bindings[$candidate.Address] -ieq $candidate.Id) {
            Write-Information "Already imported, skipping: $($candidate.Address)" -InformationAction Continue
            continue
        }
        throw "Address already exists in the selected Terraform state: $($candidate.Address). No imports were attempted."
    }
    foreach ($resource in $state.resources) {
        if ($resource.mode -ne 'managed') {
            continue
        }
        foreach ($instance in $resource.instances) {
            if ($instance.attributes.id -and $instance.attributes.id -eq $candidate.Id) {
                throw "Resource ID already exists in the selected Terraform state: $($candidate.Id). No imports were attempted."
            }
        }
    }
    $pending.Add($candidate)
}
$candidates = $pending
Write-Information "Resources remaining to import: $($candidates.Count)" -InformationAction Continue
if ($candidates.Count -eq 0) {
    return
}

$dnsResolverFile = Join-Path $project '.terraform\modules\hub_and_spoke_vnet.dns_resolver\main.tf'
if (Test-Path -LiteralPath $dnsResolverFile -PathType Leaf) {
    $moduleText = [System.IO.File]::ReadAllText($dnsResolverFile)
    $brokenExpression = 'for_each = { for key, ruleset in azurerm_private_dns_resolver_dns_forwarding_ruleset.this : key => ruleset if var.lock != null }'
    $fixedExpression = 'for_each = var.lock != null ? azurerm_private_dns_resolver_dns_forwarding_ruleset.this : {}'
    if ($moduleText.Contains($brokenExpression)) {
        if (-not $PSCmdlet.ShouldProcess($dnsResolverFile, 'Repair known DNS resolver ruleset-lock for_each expression')) {
            throw 'DNS resolver repair was declined; no imports were attempted.'
        }
        [System.IO.File]::WriteAllText($dnsResolverFile, $moduleText.Replace($brokenExpression, $fixedExpression))
        Write-Information "Patched DNS resolver ruleset-lock expression: $dnsResolverFile" -InformationAction Continue
    }
}

foreach ($candidate in $candidates) {
    if ($PSCmdlet.ShouldProcess("$($candidate.Address) <- $($candidate.Id)", 'Import into Terraform state')) {
        $importArguments = @("-chdir=$project", 'import', '-input=false', '-no-color', $candidate.Address, $candidate.Id)
        $quotedArguments = $importArguments | ForEach-Object { "'$($_.Replace("'", "''"))'" }
        Write-Information "Running: terraform $($quotedArguments -join ' ')" -InformationAction Continue
        & terraform @importArguments
        if ($LASTEXITCODE -ne 0) {
            throw "Import failed for $($candidate.Address) (exit $LASTEXITCODE). Earlier imports, if any, remain in state."
        }
    }
}
Write-Host 'Import processing complete. Run terraform plan and review all proposed changes before applying.'