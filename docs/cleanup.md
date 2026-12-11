# Cleanup

The full cleanup, costs and how to pause the lab are in [chapter 16 of the guide](guide/16-cleanup-and-costs.md).

```powershell
./scripts/Remove-MigrationTargets.ps1                                     # lists what would be deleted
./scripts/Remove-MigrationTargets.ps1 -IncludeCatalystProject -IncludeLab -Execute
./scripts/Remove-Lab.ps1                                                  # only the jumpstart datacenter
```
