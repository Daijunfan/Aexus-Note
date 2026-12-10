$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$auditRoot = 'C:\AexusCrossAudit'
$sourceZip = '\\Mac\Home\develop\CS\Aexus-Note-cross\Discussion\status\windows-source.zip'
$statusPath = '\\Mac\Home\develop\CS\Aexus-Note-cross\Discussion\status\windows-warmup.json'
$worktree = "$auditRoot\worktree"
function Write-AuditStatus([string]$phase, [string]$detail) { @{phase=$phase;detail=$detail;time=(Get-Date).ToString('o')} | ConvertTo-Json | Set-Content -LiteralPath $statusPath -Encoding UTF8 }
try {
  if (-not (Test-Path "$auditRoot\cargo\bin\cargo.exe")) { throw 'Isolated Windows Rust toolchain is missing.' }
  if (Test-Path $worktree) { throw 'Initial Windows source snapshot already exists; refusing overwrite.' }
  Write-AuditStatus 'extracting' 'Extracting the isolated cross-only source snapshot.'
  Expand-Archive -LiteralPath $sourceZip -DestinationPath $worktree
  $env:CARGO_HOME = "$auditRoot\cargo"
  $env:RUSTUP_HOME = "$auditRoot\rustup"
  $env:npm_config_cache = "$auditRoot\npm-cache"
  $nodeRoot = "$auditRoot\node-v24.16.0-win-arm64"
  $env:Path = "$auditRoot\cargo\bin;$nodeRoot;$env:Path"
  Write-AuditStatus 'fetching' 'Installing locked npm dependencies and fetching locked Rust dependencies in the isolated Windows workspace.'
  $cargo = Start-Process -FilePath "$auditRoot\cargo\bin\cargo.exe" -ArgumentList @('fetch','--locked') -WorkingDirectory $worktree -WindowStyle Hidden -PassThru -RedirectStandardOutput "$auditRoot\cargo-fetch-stdout.log" -RedirectStandardError "$auditRoot\cargo-fetch-stderr.log"
  $node = Start-Process -FilePath "$nodeRoot\node.exe" -ArgumentList @("$nodeRoot\node_modules\npm\bin\npm-cli.js",'ci','--no-fund','--no-audit') -WorkingDirectory $worktree -WindowStyle Hidden -PassThru -RedirectStandardOutput "$auditRoot\npm-ci-stdout.log" -RedirectStandardError "$auditRoot\npm-ci-stderr.log"
  $cargo.WaitForExit(); $node.WaitForExit()
  $cargo.Refresh(); $node.Refresh()
  if ($cargo.ExitCode -ne 0 -or $node.ExitCode -ne 0) { throw "Dependency preparation failed: cargo=$($cargo.ExitCode), npm=$($node.ExitCode)." }
  Write-AuditStatus 'ready' 'Locked Rust and npm dependencies are ready. No application was launched; compilation gates remain pending.'
} catch { Write-AuditStatus 'failed' $_.Exception.Message; exit 1 }
