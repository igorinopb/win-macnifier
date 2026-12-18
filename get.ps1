# win-macnifier one-line installer (dev channel). Run in PowerShell:
#   irm https://raw.githubusercontent.com/igorinopb/win-macnifier/dev/get.ps1 | iex
# Downloads the newest dev release (a zip with Install.cmd), extracts it to a temp folder and starts Install.cmd.
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$base = Join-Path ([IO.Path]::GetTempPath()) ('win-macnifier-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $base | Out-Null
$zip = Join-Path $base 'files.zip'
$url = 'https://github.com/igorinopb/win-macnifier/archive/refs/tags/dev-latest.zip'
Write-Host 'Downloading win-macnifier...'
Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
Expand-Archive -Path $zip -DestinationPath $base -Force
$inst = Get-ChildItem $base -Recurse -Filter Install.cmd | Select-Object -First 1
Start-Process -FilePath $inst.FullName -WorkingDirectory $inst.DirectoryName
