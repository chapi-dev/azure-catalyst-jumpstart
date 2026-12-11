@{
    # Internal "datacenter" network behind the Hyper-V host (NAT to the internet).
    Network = @{
        SwitchName = 'CatalystLab'
        NatName    = 'CatalystLabNat'
        Prefix     = '192.168.100.0/24'
        PrefixLen  = 24
        Gateway    = '192.168.100.1'
        # Azure DNS (wire server) is reachable from nested VMs through the host NAT and resolves the
        # private DNS zones linked to the VNet (private endpoints of Key Vault and the Catalyst project).
        Dns        = @('168.63.129.16')
        Domain     = 'contoso.local'
    }

    LabRoot   = 'V:\CatalystLab'
    MediaPath = 'V:\CatalystLab\Media'
    VmPath    = 'V:\CatalystLab\VMs'

    # Installation media. All URLs verified 2026-12-01; override here if they move.
    Media = @{
        WS2016Iso      = @{ File = 'WS2016_EVAL.iso';  Url = 'https://go.microsoft.com/fwlink/p/?LinkID=2195174&clcid=0x409&culture=en-us&country=US' }
        WS2022Iso      = @{ File = 'WS2022_EVAL.iso';  Url = 'https://go.microsoft.com/fwlink/p/?LinkID=2195280&clcid=0x409&culture=en-us&country=US' }
        Sql2016Express = @{ File = 'SQLEXPR_x64_ENU.exe'; Url = 'https://download.microsoft.com/download/f/9/8/f982347c-fee3-4b3e-a8dc-c95383aa3020/sql16_sp3_dlc/en-us/SQLEXPR_x64_ENU.exe' }
        UbuntuBionic   = @{ File = 'bionic-server-cloudimg-amd64.img'; Url = 'https://cloud-images.ubuntu.com/bionic/current/bionic-server-cloudimg-amd64.img' }
        QemuImg        = @{ File = 'qemu-img-win-x64.zip'; Url = 'https://cloudbase.it/downloads/qemu-img-win-x64-2_3_0.zip' }
        OL8BootIso     = @{ File = 'OracleLinux-R8-U10-x86_64-boot.iso'; Url = 'https://yum.oracle.com/ISOS/OracleLinux/OL8/u10/x86_64/OracleLinux-R8-U10-x86_64-boot.iso' }
        CatalystApplianceInstaller = @{ File = 'AzureMigrateInstaller.zip'; Url = 'https://go.microsoft.com/fwlink/?linkid=2191847' }
        NewtonsoftJson = @{ File = 'newtonsoft.json.9.0.1.nupkg'; Url = 'https://www.nuget.org/api/v2/package/Newtonsoft.Json/9.0.1' }
    }

    # Oracle Database Free is downloaded directly by the ORA01 guest during kickstart %post.
    Oracle = @{
        RpmUrl          = 'https://download.oracle.com/otn-pub/otn_software/db-free/oracle-ai-database-free-26ai-23.26.4-1.el8.x86_64.rpm'
        PreinstallPkg   = 'oracle-ai-database-preinstall-26ai'
        InstallRepo     = 'https://yum.oracle.com/repo/OracleLinux/OL8/baseos/latest/x86_64'
        AppStreamRepo   = 'https://yum.oracle.com/repo/OracleLinux/OL8/appstream/x86_64/'
        Pdb             = 'FREEPDB1'
        AppSchema       = 'TIMECLOCK'
    }

    # The "on-prem" estate. Order matters: databases come up before their apps.
    VMs = @(
        @{ Name = 'SQL01';  Role = 'sql';       Os = 'WS2016'; Ip = '192.168.100.22'; MemoryGB = 6;  Cpu = 2; DiskGB = 80;  Start = $true
           Description = 'Windows Server 2016 + SQL Server 2016 SP3 (ContosoRoster DB - staff rostering)' }
        @{ Name = 'WEB01';  Role = 'web';       Os = 'WS2016'; Ip = '192.168.100.21'; MemoryGB = 4;  Cpu = 2; DiskGB = 60;  Start = $true
           Description = 'Windows Server 2016 + IIS + ASP.NET 4.x (Contoso Rostering web app)' }
        @{ Name = 'ORA01';  Role = 'oracle';    Os = 'OL8';    Ip = '192.168.100.32'; MemoryGB = 8;  Cpu = 4; DiskGB = 80;  Start = $true
           Description = 'Oracle Linux 8 + Oracle AI Database 26ai Free (TIMECLOCK schema - time and attendance)' }
        @{ Name = 'JAVA01'; Role = 'java';      Os = 'Ubuntu1804'; Ip = '192.168.100.31'; MemoryGB = 3; Cpu = 2; DiskGB = 40; Start = $true
           Description = 'Ubuntu 18.04 + Tomcat 8 + Java 8 (Contoso TimeClock app)' }
        @{ Name = 'APPL01'; Role = 'appliance'; Os = 'WS2022'; Ip = '192.168.100.10'; MemoryGB = 16; Cpu = 8; DiskGB = 160; Start = $true
           Description = 'Azure Catalyst appliance - Hyper-V scenario (servers, SQL, web apps, dependencies)' }
        @{ Name = 'APPL02'; Role = 'appliance'; Os = 'WS2022'; Ip = '192.168.100.11'; MemoryGB = 16; Cpu = 8; DiskGB = 160; Start = $false
           Description = 'Azure Catalyst appliance - Physical scenario (Oracle discovery). Powered off until the Oracle chapter.' }
    )
}
