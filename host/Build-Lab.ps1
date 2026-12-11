<#
.SYNOPSIS
  Phase 2 of the host build (startup scheduled task, runs as SYSTEM).
  Builds the nested Contoso General Hospital "on-prem datacenter" that Azure Catalyst will discover,
  assess and migrate. Every step is idempotent: if anything fails, fix it and reboot
  the host (or run Start-ScheduledTask CatalystLab-Build) to resume.
#>
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$root = 'C:\CatalystLab'
Start-Transcript -Path "$root\logs\build-lab.log" -Append | Out-Null
Import-Module "$root\host\LabCommon.psm1" -Force
if (Test-Path "$root\status.json") { Set-LabOverall 'building' }

$cfg = Import-PowerShellDataFile "$root\host\LabConfig.psd1"
$settings = Get-Content "$root\settings.json" -Raw | ConvertFrom-Json
$net = $cfg.Network
$guests = "$root\host\guests"
$apps = "$root\apps"
$media = $cfg.MediaPath
$vmRoot = $cfg.VmPath
New-Item -ItemType Directory -Force -Path $media, $vmRoot, "$vmRoot\_base", "$root\seed" | Out-Null

try {
    $labPassword = Get-LabSecret -VaultName $settings.KeyVaultName -Name 'lab-guest-password'
    $guestCred = New-Object PSCredential('Administrator', (ConvertTo-SecureString $labPassword -AsPlainText -Force))
    $vmByName = @{}; $cfg.VMs | ForEach-Object { $vmByName[$_.Name] = $_ }

    $hostsLines = @('# catalyst-lab', "$($net.Gateway) hvhost01 hvhost01.$($net.Domain)")
    $hostsLines += $cfg.VMs | ForEach-Object { '{0} {1} {1}.{2}' -f $_.Ip, $_.Name.ToLower(), $net.Domain }
    $hostsBlock = $hostsLines -join "`r`n"

    function Get-MediaPath([string] $key) { Join-Path $media $cfg.Media[$key].File }

    function New-LabVm {
        param([hashtable] $Vm, [string] $VhdPath, [int] $Generation = 2)
        if (Get-VM -Name $Vm.Name -ErrorAction SilentlyContinue) { return Get-VM -Name $Vm.Name }
        $v = New-VM -Name $Vm.Name -Generation $Generation -MemoryStartupBytes ([int64]$Vm.MemoryGB * 1GB) `
            -VHDPath $VhdPath -SwitchName $net.SwitchName -Path $vmRoot
        Set-VMProcessor -VM $v -Count $Vm.Cpu
        Set-VMMemory -VM $v -DynamicMemoryEnabled $false
        Set-VM -VM $v -AutomaticCheckpointsEnabled $false -AutomaticStartAction Start -AutomaticStartDelay 30 `
            -AutomaticStopAction ShutDown -Notes $Vm.Description
        Enable-VMIntegrationService -VM $v -Name 'Guest Service Interface'
        return $v
    }

    # ------------------------------------------------------------- 1. Host networking
    Invoke-LabStep 'host-network' {
        if (-not (Get-VMSwitch -Name $net.SwitchName -ErrorAction SilentlyContinue)) {
            New-VMSwitch -Name $net.SwitchName -SwitchType Internal | Out-Null
        }
        $alias = "vEthernet ($($net.SwitchName))"
        if (-not (Get-NetIPAddress -InterfaceAlias $alias -IPAddress $net.Gateway -ErrorAction SilentlyContinue)) {
            New-NetIPAddress -InterfaceAlias $alias -IPAddress $net.Gateway -PrefixLength $net.PrefixLen | Out-Null
        }
        if (-not (Get-NetNat -Name $net.NatName -ErrorAction SilentlyContinue)) {
            New-NetNat -Name $net.NatName -InternalIPInterfaceAddressPrefix $net.Prefix | Out-Null
        }
        Start-Sleep -Seconds 10
        Get-NetConnectionProfile -InterfaceAlias $alias -ErrorAction SilentlyContinue | Set-NetConnectionProfile -NetworkCategory Private
        # The Catalyst appliance discovers this host over WinRM.
        Enable-PSRemoting -Force -SkipNetworkProfileCheck | Out-Null
        Set-NetFirewallRule -Name 'WINRM-HTTP-In-TCP*' -RemoteAddress Any -ErrorAction SilentlyContinue
        Set-VMHost -VirtualHardDiskPath $vmRoot -VirtualMachinePath $vmRoot -EnableEnhancedSessionMode $true
        $hostsFile = "$env:windir\System32\drivers\etc\hosts"
        if (-not (Select-String -Path $hostsFile -Pattern 'catalyst-lab' -Quiet)) { Add-Content $hostsFile $hostsBlock }
    }

    # ------------------------------------------------------------- 2. Linux media (small, first)
    Invoke-LabStep 'media-linux' {
        foreach ($k in 'OL8BootIso', 'UbuntuBionic', 'QemuImg') { Save-LabMedia -Url $cfg.Media[$k].Url -Destination (Get-MediaPath $k) }
        Expand-Archive -Path (Get-MediaPath 'QemuImg') -DestinationPath "$media\qemu-img" -Force
    }

    # ------------------------------------------------------------- 3. ORA01 (kickstart, installs itself)
    Invoke-LabStep 'vm-ORA01' {
        $vm = $vmByName['ORA01']
        # A previous unfinished attempt leaves a half-built VM: start clean.
        if (Get-VM -Name 'ORA01' -ErrorAction SilentlyContinue) {
            Stop-VM -Name 'ORA01' -TurnOff -Force -ErrorAction SilentlyContinue
            Remove-VM -Name 'ORA01' -Force
            Remove-Item (Join-Path $vmRoot 'ORA01') -Recurse -Force -ErrorAction SilentlyContinue
        }
        $seed = "$root\seed\ORA01"
        Remove-Item $seed -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -ItemType Directory -Force -Path "$seed\oracle" | Out-Null
        $tokens = @{
            IP = $vm.Ip; GATEWAY = $net.Gateway; DNS = ($net.Dns -join ','); PASSWORD = $labPassword
            INSTALL_REPO = $cfg.Oracle.InstallRepo; APPSTREAM_REPO = $cfg.Oracle.AppStreamRepo
            PREINSTALL_PKG = $cfg.Oracle.PreinstallPkg
        }
        Write-LfFile "$seed\ks.cfg" (Expand-LabTemplate (Get-Content "$guests\ora01\ks.cfg" -Raw) $tokens)
        Write-LfFile "$seed\setup-ora01.sh" (Get-Content "$guests\ora01\setup-ora01.sh" -Raw)
        Write-LfFile "$seed\hosts.lab" ($hostsBlock + "`n")
        Write-LfFile "$seed\ora.env" ("ORACLE_RPM_URL='{0}'`nLAB_PASSWORD='{1}'`nPDB='{2}'`n" -f $cfg.Oracle.RpmUrl, $labPassword, $cfg.Oracle.Pdb)
        Get-ChildItem "$apps\database\oracle\*.sql" | ForEach-Object { Write-LfFile "$seed\oracle\$($_.Name)" (Get-Content $_.FullName -Raw) }

        $dir = Join-Path $vmRoot 'ORA01'
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $osDisk = Join-Path $dir 'ORA01-os.vhdx'
        if (-not (Test-Path $osDisk)) { New-VHD -Path $osDisk -SizeBytes ([int64]$vm.DiskGB * 1GB) -Dynamic | Out-Null }
        New-FatSeedDisk -VhdxPath (Join-Path $dir 'ORA01-oemdrv.vhdx') -Label 'OEMDRV' -SourceFolder $seed

        $v = New-LabVm -Vm $vm -VhdPath $osDisk -Generation 2
        Set-VMFirmware -VM $v -SecureBootTemplate 'MicrosoftUEFICertificateAuthority'
        Add-VMHardDiskDrive -VM $v -Path (Join-Path $dir 'ORA01-oemdrv.vhdx')
        Add-VMDvdDrive -VM $v -Path (Get-MediaPath 'OL8BootIso')
        # Empty OS disk first: firmware falls through to the DVD for the install, then boots the disk.
        $fw = Get-VMFirmware -VM $v
        $os = $fw.BootOrder | Where-Object { $_.Device.Path -eq $osDisk }
        $dvd = $fw.BootOrder | Where-Object { $_.Device -is [Microsoft.HyperV.PowerShell.DvdDrive] }
        $rest = $fw.BootOrder | Where-Object { $_ -ne $os -and $_ -ne $dvd }
        Set-VMFirmware -VM $v -BootOrder (@($os, $dvd) + @($rest))
        Start-KickstartInstall -VmName 'ORA01' -OsDisk $osDisk
    }

    # ------------------------------------------------------------- 4. JAVA01 (cloud image + cloud-init)
    Invoke-LabStep 'vm-JAVA01' {
        $vm = $vmByName['JAVA01']
        $dir = Join-Path $vmRoot 'JAVA01'
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $osDisk = Join-Path $dir 'JAVA01-os.vhdx'
        if (-not (Test-Path $osDisk)) {
            # Convert into temp names and publish only a validated, resized disk (a retry never trusts a partial file).
            $qemu = Get-ChildItem "$media\qemu-img" -Recurse -Filter 'qemu-img.exe' | Select-Object -First 1
            $tmpVhdx = Join-Path $dir 'JAVA01-os.tmp.vhdx'
            $tmpVhd = Join-Path $dir 'JAVA01-os.tmp.vhd'
            Remove-Item $tmpVhdx, $tmpVhd -Force -ErrorAction SilentlyContinue
            & $qemu.FullName convert -f qcow2 -O vhdx -o subformat=dynamic (Get-MediaPath 'UbuntuBionic') $tmpVhdx
            $ok = ($LASTEXITCODE -eq 0) -and (Test-Path $tmpVhdx)
            if ($ok) { try { Test-VHD -Path $tmpVhdx -ErrorAction Stop | Out-Null } catch { $ok = $false } }
            if (-not $ok) {
                Write-LabLog 'qemu-img vhdx output failed, falling back to VHD + Convert-VHD' WARN
                Remove-Item $tmpVhdx -Force -ErrorAction SilentlyContinue
                & $qemu.FullName convert -f qcow2 -O vpc -o subformat=fixed (Get-MediaPath 'UbuntuBionic') $tmpVhd
                if ($LASTEXITCODE -ne 0 -or -not (Test-Path $tmpVhd)) { throw 'qemu-img could not convert the Ubuntu image' }
                Convert-VHD -Path $tmpVhd -DestinationPath $tmpVhdx -VHDType Dynamic
                Remove-Item $tmpVhd -Force
            }
            Resize-VHD -Path $tmpVhdx -SizeBytes ([int64]$vm.DiskGB * 1GB)
            Move-Item $tmpVhdx $osDisk
        }

        $seed = "$root\seed\JAVA01"
        Remove-Item $seed -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -ItemType Directory -Force -Path $seed | Out-Null
        $tokens = @{ IP = $vm.Ip; PREFIXLEN = $net.PrefixLen; GATEWAY = $net.Gateway; DNS = ($net.Dns -join ', '); PASSWORD = $labPassword }
        Write-LfFile "$seed\meta-data" "instance-id: java01-catalyst-lab`nlocal-hostname: java01`n"
        Write-LfFile "$seed\user-data" (Expand-LabTemplate (Get-Content "$guests\java01\user-data" -Raw) $tokens)
        Write-LfFile "$seed\network-config" (Expand-LabTemplate (Get-Content "$guests\java01\network-config" -Raw) $tokens)
        Write-LfFile "$seed\setup-java01.sh" (Get-Content "$guests\java01\setup-java01.sh" -Raw)
        Write-LfFile "$seed\hosts.lab" ($hostsBlock + "`n")
        Write-LfFile "$seed\timeclock.properties" (Expand-LabTemplate (Get-Content "$apps\contoso-timeclock-java\timeclock.properties.template" -Raw) $tokens)
        Copy-Item "$apps\contoso-timeclock-java" "$seed\app" -Recurse
        New-FatSeedDisk -VhdxPath (Join-Path $dir 'JAVA01-cidata.vhdx') -Label 'CIDATA' -SourceFolder $seed

        $v = New-LabVm -Vm $vm -VhdPath $osDisk -Generation 1
        Add-VMHardDiskDrive -VM $v -ControllerType IDE -ControllerNumber 0 -ControllerLocation 1 -Path (Join-Path $dir 'JAVA01-cidata.vhdx')
        Start-VM -VM $v
    }

    # ------------------------------------------------------------- 5. Windows media + base images
    Invoke-LabStep 'media-windows' {
        foreach ($k in 'WS2016Iso', 'WS2022Iso', 'Sql2016Express', 'CatalystApplianceInstaller', 'NewtonsoftJson') {
            Save-LabMedia -Url $cfg.Media[$k].Url -Destination (Get-MediaPath $k)
        }
    }
    Invoke-LabStep 'base-WS2016' { New-WindowsBaseVhdx -IsoPath (Get-MediaPath 'WS2016Iso') -VhdxPath "$vmRoot\_base\WS2016.vhdx" }
    Invoke-LabStep 'base-WS2022' { New-WindowsBaseVhdx -IsoPath (Get-MediaPath 'WS2022Iso') -VhdxPath "$vmRoot\_base\WS2022.vhdx" }

    $unattendTemplate = Get-Content "$guests\windows\unattend.xml" -Raw

    function Copy-ToGuest([string] $VmName, [string] $Source, [string] $Destination) {
        $s = New-PSSession -VMName $VmName -Credential $guestCred
        try {
            Invoke-Command -Session $s -ScriptBlock { param($d) New-Item -ItemType Directory -Force -Path $d | Out-Null } -ArgumentList $Destination
            Copy-Item -ToSession $s -Path $Source -Destination $Destination -Recurse -Force
        } finally { Remove-PSSession $s }
    }

    function New-WindowsGuest([hashtable] $Vm) {
        $dir = Join-Path $vmRoot $Vm.Name
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $osDisk = Join-Path $dir "$($Vm.Name)-os.vhdx"
        if (-not (Get-VM -Name $Vm.Name -ErrorAction SilentlyContinue)) {
            Copy-Item "$vmRoot\_base\$($Vm.Os).vhdx" $osDisk -Force
            Set-VhdxUnattend -VhdxPath $osDisk -UnattendXml (Expand-LabTemplate $unattendTemplate @{ COMPUTERNAME = $Vm.Name; PASSWORD = $labPassword })
            $v = New-LabVm -Vm $Vm -VhdPath $osDisk -Generation 2
            Start-VM -VM $v
        }
        Wait-PsDirect -VmName $Vm.Name -Credential $guestCred
        Invoke-Command -VMName $Vm.Name -Credential $guestCred -FilePath "$guests\windows\Initialize-Guest.ps1" `
            -ArgumentList $Vm.Ip, $net.PrefixLen, $net.Gateway, $net.Dns, $hostsBlock | ForEach-Object { Write-LabLog $_ }
    }

    # ------------------------------------------------------------- 6. SQL01
    Invoke-LabStep 'vm-SQL01' {
        New-WindowsGuest $vmByName['SQL01']
        Copy-ToGuest 'SQL01' (Get-MediaPath 'Sql2016Express') 'C:\Setup'
        Copy-ToGuest 'SQL01' "$apps\database\sqlserver\*" 'C:\Setup\sql'
        Invoke-Command -VMName 'SQL01' -Credential $guestCred -FilePath "$guests\sql01\Configure-Sql01.ps1" `
            -ArgumentList $labPassword | ForEach-Object { Write-LabLog $_ }
    }

    # ------------------------------------------------------------- 7. WEB01
    Invoke-LabStep 'vm-WEB01' {
        New-WindowsGuest $vmByName['WEB01']
        $stage = "$root\seed\WEB01"
        Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue
        Copy-Item "$apps\contoso-roster-web" $stage -Recurse
        # Legacy dependency with a published CVE (CVE-2024-21907) for the security chapter.
        $nupkg = "$root\seed\newtonsoft"
        Copy-Item (Get-MediaPath 'NewtonsoftJson') "$root\seed\newtonsoft.zip" -Force
        Expand-Archive -Path "$root\seed\newtonsoft.zip" -DestinationPath $nupkg -Force
        New-Item -ItemType Directory -Force -Path "$stage\bin" | Out-Null
        Copy-Item "$nupkg\lib\net45\Newtonsoft.Json.dll" "$stage\bin\" -Force
        Copy-ToGuest 'WEB01' "$stage\*" 'C:\Setup\web'
        Copy-ToGuest 'WEB01' "$guests\web01\Rostering-Notifier.ps1" 'C:\Setup'
        Invoke-Command -VMName 'WEB01' -Credential $guestCred -FilePath "$guests\web01\Configure-Web01.ps1" `
            -ArgumentList $labPassword, "sql01.$($net.Domain)", "http://java01.$($net.Domain):8080/timeclock" | ForEach-Object { Write-LabLog $_ }
    }

    # ------------------------------------------------------------- 8. Catalyst appliances
    foreach ($pair in @(@('APPL01', 'Hyper-V'), @('APPL02', 'Physical or other (AWS, GCP, Xen, etc.)'))) {
        $name = $pair[0]; $scenario = $pair[1]
        Invoke-LabStep "vm-$name" {
            New-WindowsGuest $vmByName[$name]
            Copy-ToGuest $name (Get-MediaPath 'CatalystApplianceInstaller') 'C:\Setup'
            Invoke-Command -VMName $name -Credential $guestCred -FilePath "$guests\appliance\Prepare-Appliance.ps1" `
                -ArgumentList $scenario | ForEach-Object { Write-LabLog $_ }
            if (-not $vmByName[$name].Start) { Stop-VM -Name $name -Force; Set-VM -Name $name -AutomaticStartAction Nothing }
        }
    }

    # ------------------------------------------------------------- 9. End-to-end checks
    Invoke-LabStep 'verify-apps' {
        $web = Wait-HttpOk -Url "http://$($vmByName['WEB01'].Ip)/Default.aspx" -TimeoutMinutes 30
        $java = Wait-HttpOk -Url "http://$($vmByName['JAVA01'].Ip):8080/timeclock/api/health" -TimeoutMinutes 120
        Set-LabStatus -Step 'check-contoso-rostering-web' -State ($(if ($web) { 'done' } else { 'failed' })) -Detail "http://$($vmByName['WEB01'].Ip)/"
        Set-LabStatus -Step 'check-contoso-timeclock-java' -State ($(if ($java) { 'done' } else { 'failed' })) -Detail "http://$($vmByName['JAVA01'].Ip):8080/timeclock/"
        if (-not ($web -and $java)) { throw 'One or more legacy apps did not answer. See docs/troubleshooting.md.' }
    }

    # ------------------------------------------------------------- 10. Hand-off
    $table = ($cfg.VMs | ForEach-Object { '{0,-7} {1,-15} {2}' -f $_.Name, $_.Ip, $_.Description }) -join "`r`n"
    Set-Content -Path 'C:\Users\Public\Desktop\README-Catalyst-Lab.txt' -Encoding utf8 -Value @"
Azure Catalyst Jumpstart - Contoso General Hospital "on-prem" datacenter
=========================================================================
Hyper-V host : HVHOST01  (192.168.100.1 on the CatalystLab internal switch, NAT to internet)

$table

Apps
  Contoso Rostering (ASP.NET 4.x + SQL Server 2016) : http://192.168.100.21/
  Contoso TimeClock (Java 8 + Oracle)               : http://192.168.100.31:8080/timeclock/

Credentials: Key Vault secrets host-admin-password / lab-guest-password
  Windows guests: Administrator | Linux guests: labadmin | SQL: sa, contoso_app, catalyst_discovery | Oracle: system, timeclock, C##CATALYST
Logs: C:\CatalystLab\logs   Status: C:\CatalystLab\status.json
Next: docs/guide/01-create-catalyst-project.md
"@
    Disable-ScheduledTask -TaskName 'CatalystLab-Build' | Out-Null
    Set-LabOverall 'ready'
    Write-LabLog 'Lab ready.'
} catch {
    Write-LabLog "Build stopped: $($_.Exception.Message)" ERROR
    Set-LabOverall 'failed'
    $buildFailed = $true
} finally {
    Stop-Transcript | Out-Null
}
if ($buildFailed) { exit 1 }
