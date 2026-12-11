<#
.SYNOPSIS
    Prepares the Hyper-V host as the Oracle-to-PostgreSQL conversion workstation (chapter 13).

.DESCRIPTION
    Idempotent. ORA01 only exists inside the nested lab network, so the conversion tool runs on the host:
      - Visual Studio Code (system install) + the PostgreSQL extension (ms-ossdata.vscode-pgsql) in a shared
        extensions folder, with a "VS Code - Oracle conversion" shortcut on the public desktop;
      - the psql client (PostgreSQL 17 binaries + Visual C++ runtime) on the machine PATH - the generated
        setup.ps1 that deploys the converted schema requires it;
      - the working folder C:\Lab\oracle-conversion.
    Sign in to GitHub Copilot and Azure inside VS Code yourself (Bastion session).
#>
[CmdletBinding()]
param(
    [string] $LabResourceGroup = 'rg-app-catalyst-jumpstart',
    [string] $HostVm = 'vm-catjs-hvhost',
    [string] $PostgresBinariesVersion = '17.9-1'
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'LabCli.psm1') -Force

$script = @"
`$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'
`$ProgressPreference = 'SilentlyContinue'
New-Item -ItemType Directory C:\Lab\oracle-conversion -Force | Out-Null

`$code = 'C:\Program Files\Microsoft VS Code\Code.exe'
if (-not (Test-Path `$code)) {
    Invoke-WebRequest 'https://update.code.visualstudio.com/latest/win32-x64/stable' -OutFile C:\Lab\vscode.exe -UseBasicParsing
    Start-Process C:\Lab\vscode.exe -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/MERGETASKS=!runcode' -Wait
}
'VS Code: ' + (Get-Item `$code).VersionInfo.ProductVersion

`$ext = 'C:\Users\Public\vscode-extensions'
New-Item -ItemType Directory `$ext -Force | Out-Null
if (-not (Get-ChildItem `$ext -Directory -Filter 'ms-ossdata.vscode-pgsql-*' -ErrorAction SilentlyContinue)) {
    & 'C:\Program Files\Microsoft VS Code\bin\code.cmd' --extensions-dir `$ext --install-extension ms-ossdata.vscode-pgsql 2>&1 | Out-Null
}
'Extension: ' + (Get-ChildItem `$ext -Directory -Filter 'ms-ossdata.vscode-pgsql-*' | Select-Object -Last 1).Name
icacls `$ext /grant 'Users:(OI)(CI)M' /T /Q | Out-Null

`$lnk = 'C:\Users\Public\Desktop\VS Code - Oracle conversion.lnk'
`$sh = (New-Object -ComObject WScript.Shell).CreateShortcut(`$lnk)
`$sh.TargetPath = `$code; `$sh.Arguments = "--extensions-dir `$ext"; `$sh.WorkingDirectory = 'C:\Lab\oracle-conversion'; `$sh.Save()

# The PostgreSQL binaries need the Visual C++ runtime (missing on Windows Server: exit code 0xC0000135).
if (-not (Test-Path C:\Windows\System32\vcruntime140_1.dll)) {
    Invoke-WebRequest 'https://aka.ms/vs/17/release/vc_redist.x64.exe' -OutFile C:\Lab\vc_redist.x64.exe -UseBasicParsing
    Start-Process C:\Lab\vc_redist.x64.exe -ArgumentList '/install','/quiet','/norestart' -Wait
    Remove-Item C:\Lab\vc_redist.x64.exe -Force
}

`$pgBin = 'C:\Tools\pgsql\bin'
if (-not (Test-Path "`$pgBin\psql.exe")) {
    `$zip = 'C:\Lab\pgsql-binaries.zip'
    Invoke-WebRequest 'https://get.enterprisedb.com/postgresql/postgresql-$PostgresBinariesVersion-windows-x64-binaries.zip' -OutFile `$zip -UseBasicParsing
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    `$z = [IO.Compression.ZipFile]::OpenRead(`$zip)
    try {
        foreach (`$e in `$z.Entries | Where-Object { `$_.FullName -like 'pgsql/bin/*' -and `$_.Name }) {
            `$dest = Join-Path 'C:\Tools' (`$e.FullName -replace '/', '\')
            New-Item -ItemType Directory (Split-Path `$dest) -Force | Out-Null
            [IO.Compression.ZipFileExtensions]::ExtractToFile(`$e, `$dest, `$true)
        }
    } finally { `$z.Dispose() }
    Remove-Item `$zip -Force
}
`$path = [Environment]::GetEnvironmentVariable('Path', 'Machine')
if (`$path -notlike "*`$pgBin*") { [Environment]::SetEnvironmentVariable('Path', "`$path;`$pgBin", 'Machine') }
`$v = & "`$pgBin\psql.exe" --version
if (`$LASTEXITCODE) { throw "psql failed with exit code `$LASTEXITCODE" }
`$v
"@
Invoke-HostScript -ResourceGroupName $LabResourceGroup -VmName $HostVm -Script $script
