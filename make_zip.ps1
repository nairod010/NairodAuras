# Old name, kept so habits keep working: forwards to build.ps1 (checks, --Build\, zip, -Install).
param([string]$OutDir = [Environment]::GetFolderPath('Desktop'), [string[]]$Install = @())
& (Join-Path $PSScriptRoot 'build.ps1') -OutDir $OutDir -Install $Install; exit $LASTEXITCODE
