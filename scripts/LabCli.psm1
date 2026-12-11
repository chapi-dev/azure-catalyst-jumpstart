# Client-side helpers shared by the scripts in this folder.
# Everything goes through the Azure control plane (az vm run-command), so the lab works in tenants
# where policy disables public network access to Key Vault and Storage.

$ErrorActionPreference = 'Stop'

function Invoke-HostScript {
    <# Runs a PowerShell script on the Hyper-V host as SYSTEM and returns its stdout. #>
    param(
        [Parameter(Mandatory)] [string] $ResourceGroupName,
        [Parameter(Mandatory)] [string] $VmName,
        [Parameter(Mandatory)] [string] $Script
    )
    # Pass the script through a file: inline arguments hit the Windows command-line length limit.
    $file = Join-Path ([IO.Path]::GetTempPath()) "catjs-rc-$(Get-Random).ps1"
    Set-Content -Path $file -Value $Script -Encoding utf8
    try {
        $raw = & az vm run-command invoke -g $ResourceGroupName -n $VmName --command-id RunPowerShellScript `
            --scripts "@$file" -o json 2>&1
        if ($LASTEXITCODE -ne 0) { throw "run-command failed on ${VmName}: $raw" }
        $result = ($raw | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n" | ConvertFrom-Json
        $stdout = ($result.value | Where-Object code -like '*StdOut*').message
        $stderr = ($result.value | Where-Object code -like '*StdErr*').message
        if ($stderr) { throw "Script error on ${VmName}: $stderr" }
        return $stdout
    } finally {
        Remove-Item $file -Force -ErrorAction SilentlyContinue
    }
}

function Get-HostSecret {
    <# Reads a Key Vault secret from inside the VNet with the host's managed identity (private endpoint). #>
    param(
        [Parameter(Mandatory)] [string] $ResourceGroupName,
        [Parameter(Mandatory)] [string] $VmName,
        [Parameter(Mandatory)] [string] $VaultName,
        [Parameter(Mandatory)] [string] $Name
    )
    $script = @"
`$ErrorActionPreference = 'Stop'
`$t = (Invoke-RestMethod -Headers @{Metadata='true'} -Uri 'http://169.254.169.254/metadata/identity/oauth2/token?api-version=2018-02-01&resource=https%3A%2F%2Fvault.azure.net').access_token
(Invoke-RestMethod -Headers @{Authorization="Bearer `$t"} -Uri 'https://$VaultName.vault.azure.net/secrets/$Name`?api-version=7.4').value
"@
    return (Invoke-HostScript -ResourceGroupName $ResourceGroupName -VmName $VmName -Script $script).Trim()
}

function Send-HostFile {
    <# Copies a local file to the host in base64 chunks through run-command. #>
    param(
        [Parameter(Mandatory)] [string] $ResourceGroupName,
        [Parameter(Mandatory)] [string] $VmName,
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [string] $Destination,
        [int] $ChunkSize = 60000
    )
    $b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Resolve-Path $Path)))
    $parts = [Math]::Ceiling($b64.Length / $ChunkSize)
    for ($i = 0; $i -lt $parts; $i++) {
        $chunk = $b64.Substring($i * $ChunkSize, [Math]::Min($ChunkSize, $b64.Length - $i * $ChunkSize))
        $mode = if ($i -eq 0) { 'Set-Content' } else { 'Add-Content' }
        $script = @"
`$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force -Path (Split-Path '$Destination') | Out-Null
$mode -Path '$Destination.b64' -Value '$chunk' -NoNewline
"@
        if ($i -eq $parts - 1) {
            $script += "`n[IO.File]::WriteAllBytes('$Destination', [Convert]::FromBase64String((Get-Content '$Destination.b64' -Raw)))`nRemove-Item '$Destination.b64'`n(Get-Item '$Destination').Length"
        }
        $out = Invoke-HostScript -ResourceGroupName $ResourceGroupName -VmName $VmName -Script $script
        Write-Host "  sent chunk $($i + 1)/$parts"
    }
    $size = (Get-Item $Path).Length
    if ([int64]($out.Trim()) -ne $size) { throw "Transfer of $Path failed: host has $out bytes, expected $size" }
}

function Invoke-GuestBash {
    <# Runs a bash script as root on a Linux guest (ORA01, JAVA01) over SSH from the Hyper-V host.
       Password authentication through SSH_ASKPASS; the lab password comes from the local deployment state. #>
    param(
        [Parameter(Mandatory)] [string] $ResourceGroupName,
        [Parameter(Mandatory)] [string] $VmName,
        [Parameter(Mandatory)] [string] $GuestIp,
        [Parameter(Mandatory)] [string] $Bash,
        [string] $User = 'labadmin'
    )
    $labPwd = (Get-Content (Join-Path $HOME ".azure-catalyst-jumpstart/$ResourceGroupName.json") -Raw | ConvertFrom-Json).labGuestPassword
    # The script travels as base64 on the command line and runs with stdin on /dev/null: piping it through stdin
    # breaks as soon as a command (systemctl, su) reads stdin and swallows the rest of the script.
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($Bash -replace "`r", '')))
    if ($b64.Length -gt 7000) { throw 'Invoke-GuestBash: script too long for the command line' }
    $script = @"
`$ap = Join-Path `$env:TEMP 'catjs-askpass.cmd'
Set-Content -Path `$ap -Value ("@echo off``r``necho " + '$($labPwd.Replace("'","''"))') -Encoding ASCII
`$env:SSH_ASKPASS = `$ap; `$env:SSH_ASKPASS_REQUIRE = 'force'; `$env:DISPLAY = 'x'
try { cmd /c "ssh -n -o StrictHostKeyChecking=no -o PreferredAuthentications=password -o NumberOfPasswordPrompts=1 $User@$GuestIp ""echo $b64 | base64 -d > /tmp/catjs-guest.sh && sudo bash /tmp/catjs-guest.sh < /dev/null; rm -f /tmp/catjs-guest.sh"" 2>&1" }
finally { Remove-Item `$ap -Force }
"@
    return Invoke-HostScript -ResourceGroupName $ResourceGroupName -VmName $VmName -Script $script
}

Export-ModuleMember -Function Invoke-HostScript, Get-HostSecret, Send-HostFile, Invoke-GuestBash
