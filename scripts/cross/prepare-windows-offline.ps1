$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$auditRoot = 'C:\AexusCrossAudit'
$share = '\\Mac\Home\develop\CS\Aexus-Note-cross'
$statusPath = "$share\Discussion\status\windows-offline.json"
function Status([string]$phase,[string]$detail) { @{phase=$phase;detail=$detail;time=(Get-Date).ToString('o')} | ConvertTo-Json | Set-Content -LiteralPath $statusPath -Encoding UTF8 }
try {
  Status 'preparing' 'Importing only locked public crate archives/index metadata; no user credentials or configuration.'
  Get-CimInstance Win32_Process | Where-Object { $_.Name -eq 'cargo.exe' -and $_.ExecutablePath.StartsWith('C:\AexusCrossAudit\') -and $_.CommandLine -match '\sfetch\s+--locked' -and $_.CommandLine -notmatch '--offline' } | ForEach-Object { Stop-Process -Id $_.ProcessId -ErrorAction Stop }
  Expand-Archive -LiteralPath "$share\Discussion\status\windows-cargo-cache.zip" -DestinationPath "$auditRoot\cargo" -Force
  foreach ($relative in @('Cargo.toml','Cargo.lock','crates\aexus-note-core\Cargo.toml','crates\aexus-note-canvas\Cargo.toml','crates\aexus-note-cli\Cargo.toml','src-tauri\Cargo.toml')) { Copy-Item -LiteralPath "$share\$relative" -Destination "$auditRoot\worktree\$relative" -Force }
  $env:CARGO_HOME = "$auditRoot\cargo"; $env:RUSTUP_HOME = "$auditRoot\rustup"
  $env:Path = "$auditRoot\cargo\bin;$auditRoot\node-v24.16.0-win-arm64;$env:Path"
  $cargo = Start-Process -FilePath "$auditRoot\cargo\bin\cargo.exe" -ArgumentList @('fetch','--locked','--offline') -WorkingDirectory "$auditRoot\worktree" -WindowStyle Hidden -PassThru -Wait -RedirectStandardOutput "$auditRoot\cargo-offline-stdout.log" -RedirectStandardError "$auditRoot\cargo-offline-stderr.log"
  if ($cargo.ExitCode -ne 0) { throw "Offline dependency resolution failed with $($cargo.ExitCode)." }
  Status 'ready' 'Locked Rust dependencies resolve offline; npm dependencies previously installed. Native gates remain pending.'
} catch { Status 'failed' $_.Exception.Message; exit 1 }
