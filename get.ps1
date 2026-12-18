# win-macnifier one-line installer (dev channel). Run in PowerShell:
#   irm https://raw.githubusercontent.com/igorinopb/win-macnifier/dev/get.ps1 | iex
# Downloads the newest dev release (a zip with Install.cmd), extracts it to a temp folder and starts Install.cmd.
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$base = Join-Path ([IO.Path]::GetTempPath()) ('win-macnifier-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $base | Out-Null
$zip = Join-Path $base 'Win-Macnifier.zip'
$url = 'https://github.com/igorinopb/win-macnifier/releases/download/dev-latest/Win-Macnifier.zip'
Write-Host 'Downloading win-macnifier...'
Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
Expand-Archive -Path $zip -DestinationPath $base -Force
Start-Process -FilePath (Join-Path $base 'Install.cmd') -WorkingDirectory $base
