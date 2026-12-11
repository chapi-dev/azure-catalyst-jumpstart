#Requires -RunAsAdministrator
# Helpers used by Build-Lab.ps1 on the nested Hyper-V host.
# Module functions do not inherit the caller's preference: fail fast so a step is never marked done after an error.
$ErrorActionPreference = 'Stop'

$script:LabStateDir = 'C:\CatalystLab\state'
$script:StatusFile  = 'C:\CatalystLab\status.json'

function Write-LabLog {
    param([string] $Message, [ValidateSet('INFO', 'WARN', 'ERROR')] [string] $Level = 'INFO')
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    Write-Host $line
}

function Set-LabStatus {
    param([string] $Step, [ValidateSet('running', 'done', 'failed', 'skipped')] [string] $State, [string] $Detail = '')
    $status = if (Test-Path $script:StatusFile) { Get-Content $script:StatusFile -Raw | ConvertFrom-Json } else { $null }
    if (-not $status) { $status = [pscustomobject]@{ overall = 'building'; updated = ''; steps = @() } }
    $steps = @($status.steps | Where-Object { $_.step -ne $Step })
    $steps += [pscustomobject]@{ step = $Step; state = $State; detail = $Detail; time = (Get-Date).ToString('s') }
    $status.steps = $steps
    $status.updated = (Get-Date).ToString('s')
    if ($State -eq 'failed') { $status.overall = 'failed' }
    $status | ConvertTo-Json -Depth 5 | Set-Content $script:StatusFile -Encoding utf8
}

function Set-LabOverall([string] $State) {
    $status = Get-Content $script:StatusFile -Raw | ConvertFrom-Json
    $status.overall = $State
    $status.updated = (Get-Date).ToString('s')
    $status | ConvertTo-Json -Depth 5 | Set-Content $script:StatusFile -Encoding utf8
}

function Invoke-LabStep {
    # Runs a step once. A marker file makes the whole build re-entrant after reboots or failures.
    param([string] $Name, [scriptblock] $Action)
    New-Item -ItemType Directory -Force -Path $script:LabStateDir | Out-Null
    $marker = Join-Path $script:LabStateDir "$Name.done"
    if (Test-Path $marker) { Write-LabLog "Step '$Name' already done - skipping"; return }
    Write-LabLog "=== Step '$Name' ==="
    Set-LabStatus -Step $Name -State running
    try {
        & $Action
        Set-Content -Path $marker -Value (Get-Date).ToString('s')
        Set-LabStatus -Step $Name -State done
    } catch {
        Set-LabStatus -Step $Name -State failed -Detail $_.Exception.Message
        Write-LabLog "Step '$Name' failed: $($_.Exception.Message)" ERROR
        throw
    }
}

function Get-LabSecret {
    # Reads a Key Vault secret with the host's system-assigned managed identity.
    param([string] $VaultName, [string] $Name)
    $tokenUri = 'http://169.254.169.254/metadata/identity/oauth2/token?api-version=2018-02-01&resource=https%3A%2F%2Fvault.azure.net'
    for ($i = 1; $i -le 30; $i++) {
        try {
            $token = (Invoke-RestMethod -Uri $tokenUri -Headers @{ Metadata = 'true' }).access_token
            $uri = "https://$VaultName.vault.azure.net/secrets/$Name`?api-version=7.4"
            return (Invoke-RestMethod -Uri $uri -Headers @{ Authorization = "Bearer $token" }).value
        } catch {
            Write-LabLog "Key Vault not reachable yet ($i/30): $($_.Exception.Message)" WARN
            Start-Sleep -Seconds 20
        }
    }
    throw "Could not read secret '$Name' from $VaultName"
}

function Save-LabMedia {
    param([string] $Url, [string] $Destination)
    if ((Test-Path $Destination) -and (Get-Item $Destination).Length -gt 0) {
        Write-LabLog "Media present: $(Split-Path $Destination -Leaf)"; return
    }
    $part = "$Destination.part"
    for ($i = 1; $i -le 5; $i++) {
        Write-LabLog "Downloading $(Split-Path $Destination -Leaf) (attempt $i)"
        & curl.exe -L --fail --silent --show-error --retry 5 --retry-delay 10 -C - -o $part $Url
        if ($LASTEXITCODE -eq 0) { Move-Item $part $Destination -Force; return }
        Start-Sleep -Seconds 15
    }
    throw "Download failed: $Url"
}

function Get-FreeDriveLetter {
    $used = (Get-PSDrive -PSProvider FileSystem).Name
    foreach ($l in [char[]]'PQRSTUWXYZ') { if ($used -notcontains [string]$l) { return [string]$l } }
    throw 'No free drive letter'
}

function New-WindowsBaseVhdx {
    # Applies the Datacenter (Desktop Experience) image from an evaluation ISO to a
    # bootable Gen2 VHDX. The result is a generalized image ready for unattend.
    param([string] $IsoPath, [string] $VhdxPath, [string] $EditionLike = '*Datacenter*Desktop*')
    if (Test-Path $VhdxPath) { Write-LabLog "Base image exists: $VhdxPath"; return }
    $iso = Mount-DiskImage -ImagePath $IsoPath -PassThru
    try {
        $isoDrive = ($iso | Get-Volume).DriveLetter
        $wim = "${isoDrive}:\sources\install.wim"
        $image = Get-WindowsImage -ImagePath $wim | Where-Object { $_.ImageName -like $EditionLike } | Select-Object -First 1
        if (-not $image) { throw "No image matching '$EditionLike' in $wim" }
        Write-LabLog "Applying '$($image.ImageName)' to $VhdxPath"

        $tmp = $VhdxPath -replace '\.vhdx$', '.tmp.vhdx'
        Remove-Item $tmp -Force -ErrorAction SilentlyContinue
        New-VHD -Path $tmp -SizeBytes 200GB -Dynamic | Out-Null
        $disk = Mount-VHD -Path $tmp -Passthru | Get-Disk
        try {
            Initialize-Disk -Number $disk.Number -PartitionStyle GPT
            $msrType = '{e3c9e316-0b5c-4db8-817d-f92df00215ae}'
            $sysLetter = Get-FreeDriveLetter
            $esp = New-Partition -DiskNumber $disk.Number -Size 260MB -DriveLetter $sysLetter
            Format-Volume -Partition $esp -FileSystem FAT32 -NewFileSystemLabel System -Confirm:$false | Out-Null
            # Initialize-Disk usually creates the MSR already; add one only if it did not.
            if (-not (Get-Partition -DiskNumber $disk.Number | Where-Object GptType -eq $msrType)) {
                New-Partition -DiskNumber $disk.Number -Size 16MB -GptType $msrType | Out-Null
            }
            $winLetter = Get-FreeDriveLetter
            $win = New-Partition -DiskNumber $disk.Number -UseMaximumSize -DriveLetter $winLetter
            Format-Volume -Partition $win -FileSystem NTFS -NewFileSystemLabel Windows -Confirm:$false | Out-Null

            Expand-WindowsImage -ImagePath $wim -Index $image.ImageIndex -ApplyPath "${winLetter}:\" | Out-Null
            # Use the image's own bcdboot: the host (WS2022) bcdboot cannot service older boot files (0x7b / c000003a).
            $bcdOut = & "${winLetter}:\Windows\System32\bcdboot.exe" "${winLetter}:\Windows" /s "${sysLetter}:" /f UEFI 2>&1
            if ($LASTEXITCODE -ne 0) { throw "bcdboot failed ($LASTEXITCODE): $bcdOut" }

            Remove-PartitionAccessPath -DiskNumber $disk.Number -PartitionNumber $esp.PartitionNumber -AccessPath "${sysLetter}:\"
            Set-Partition -DiskNumber $disk.Number -PartitionNumber $esp.PartitionNumber -GptType '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
        } finally {
            Dismount-VHD -Path $tmp
        }
        Move-Item $tmp $VhdxPath
    } finally {
        Dismount-DiskImage -ImagePath $IsoPath | Out-Null
    }
}

function Set-VhdxUnattend {
    # Writes Windows\Panther\unattend.xml inside a (copied) generalized VHDX.
    param([string] $VhdxPath, [string] $UnattendXml)
    $disk = Mount-VHD -Path $VhdxPath -Passthru | Get-Disk
    try {
        $part = Get-Partition -DiskNumber $disk.Number | Where-Object { $_.Type -eq 'Basic' -and $_.Size -gt 10GB }
        if (-not $part.DriveLetter -or $part.DriveLetter -eq [char]0) {
            $letter = Get-FreeDriveLetter
            $part | Set-Partition -NewDriveLetter $letter
        } else { $letter = $part.DriveLetter }
        $panther = "${letter}:\Windows\Panther"
        New-Item -ItemType Directory -Force -Path $panther | Out-Null
        Set-Content -Path (Join-Path $panther 'unattend.xml') -Value $UnattendXml -Encoding utf8
    } finally {
        Dismount-VHD -Path $VhdxPath
    }
}

function New-FatSeedDisk {
    # Small FAT32 VHDX with a volume label (CIDATA for cloud-init, OEMDRV for kickstart).
    param([string] $VhdxPath, [string] $Label, [string] $SourceFolder, [int] $SizeMB = 512)
    Remove-Item $VhdxPath -Force -ErrorAction SilentlyContinue
    New-VHD -Path $VhdxPath -SizeBytes ($SizeMB * 1MB) -Dynamic | Out-Null
    $disk = Mount-VHD -Path $VhdxPath -Passthru | Get-Disk
    try {
        Initialize-Disk -Number $disk.Number -PartitionStyle MBR
        $letter = Get-FreeDriveLetter
        $p = New-Partition -DiskNumber $disk.Number -UseMaximumSize -DriveLetter $letter
        Format-Volume -Partition $p -FileSystem FAT32 -NewFileSystemLabel $Label -Confirm:$false | Out-Null
        Copy-Item -Path (Join-Path $SourceFolder '*') -Destination "${letter}:\" -Recurse -Force
    } finally {
        Dismount-VHD -Path $VhdxPath
    }
}

function Write-LfFile {
    # Linux guests need LF line endings and no BOM.
    param([string] $Path, [string] $Content)
    New-Item -ItemType Directory -Force -Path (Split-Path $Path) | Out-Null
    [IO.File]::WriteAllText($Path, $Content.Replace("`r`n", "`n"), (New-Object Text.UTF8Encoding $false))
}

function Expand-LabTemplate {
    param([string] $Text, [hashtable] $Tokens)
    foreach ($k in $Tokens.Keys) { $Text = $Text.Replace("{{$k}}", [string]$Tokens[$k]) }
    return $Text
}

function Wait-PsDirect {
    param([string] $VmName, [pscredential] $Credential, [int] $TimeoutMinutes = 40)
    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    while ((Get-Date) -lt $deadline) {
        try {
            $r = Invoke-Command -VMName $VmName -Credential $Credential -ScriptBlock { $env:COMPUTERNAME } -ErrorAction Stop
            if ($r) { Write-LabLog "$VmName answers PowerShell Direct ($r)"; return }
        } catch { Start-Sleep -Seconds 20 }
    }
    throw "$VmName did not become reachable over PowerShell Direct in $TimeoutMinutes min"
}

function Wait-TcpPort {
    param([string] $HostName, [int] $Port, [int] $TimeoutMinutes = 60)
    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    while ((Get-Date) -lt $deadline) {
        $c = New-Object Net.Sockets.TcpClient
        try { $c.Connect($HostName, $Port); return $true } catch { Start-Sleep -Seconds 20 } finally { $c.Dispose() }
    }
    return $false
}

function Wait-HttpOk {
    param([string] $Url, [int] $TimeoutMinutes = 60)
    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    while ((Get-Date) -lt $deadline) {
        try {
            $r = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 30
            if ($r.StatusCode -eq 200) { return $true }
        } catch { }
        Start-Sleep -Seconds 30
    }
    return $false
}

function Send-VMKeys {
    <# Types into a VM console (Msvm_Keyboard). Items: [int] virtual-key code or [string] text. #>
    param([string] $VmName, [object[]] $Keys, [int] $DelayMs = 400)
    $vm = Get-WmiObject -Namespace root\virtualization\v2 -Class Msvm_ComputerSystem -Filter "ElementName='$VmName'"
    $kbd = $vm.GetRelated('Msvm_Keyboard') | Select-Object -First 1
    foreach ($k in $Keys) {
        if ($k -is [string]) { [void]$kbd.TypeText($k) } else { [void]$kbd.TypeKey([int]$k) }
        Start-Sleep -Milliseconds $DelayMs
    }
}

function Start-KickstartInstall {
    <#
      Boots an EL8 ISO VM and edits the GRUB entry to force our kickstart (Packer-style boot command).
      Retries until the OS disk starts growing, i.e. the unattended install is really running.
    #>
    param([string] $VmName, [string] $OsDisk, [int] $Attempts = 3)
    $VK_UP = 0x26; $VK_DOWN = 0x28; $VK_END = 0x23; $VK_F10 = 0x79
    for ($a = 1; $a -le $Attempts; $a++) {
        Write-LabLog "Kickstart boot of $VmName (attempt $a)"
        if ((Get-VM $VmName).State -ne 'Off') { Stop-VM -Name $VmName -TurnOff -Force }
        Start-VM -Name $VmName
        Start-Sleep -Seconds 15
        # GRUB menu: select "Install", edit it, append to the linuxefi line, boot.
        Send-VMKeys -VmName $VmName -Keys @($VK_UP, 'e')
        Start-Sleep -Seconds 2
        Send-VMKeys -VmName $VmName -Keys @($VK_DOWN, $VK_DOWN, $VK_END, ' inst.ks=hd:LABEL=OEMDRV:/ks.cfg inst.text', $VK_F10)
        $deadline = (Get-Date).AddMinutes(15)
        while ((Get-Date) -lt $deadline) {
            Start-Sleep -Seconds 30
            if ((Get-VHD $OsDisk).FileSize -gt 1GB) { Write-LabLog "$VmName unattended install is running"; return }
        }
        Write-LabLog "$VmName install did not start, retrying" WARN
    }
    throw "$VmName kickstart install did not start after $Attempts attempts"
}

Export-ModuleMember -Function *
