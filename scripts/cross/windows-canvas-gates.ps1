$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$auditRoot = 'C:\AexusCrossAudit'
$share = '\\Mac\Home\develop\CS\Aexus-Note-cross'
$worktree = "$auditRoot\worktree"
$statusPath = "$share\Discussion\status\windows-canvas-gates.json"
function Status([string]$phase,[object]$detail) { @{phase=$phase;detail=$detail;time=(Get-Date).ToString('o')} | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $statusPath -Encoding UTF8 }
try {
  Status 'copying' 'Taking a current Canvas source snapshot for actual native MSVC execution.'
  & robocopy.exe "$share\crates\aexus-note-canvas" "$worktree\crates\aexus-note-canvas" /MIR /NFL /NDL /NJH /NJS /NP | Out-Null
  if ($LASTEXITCODE -gt 7) { throw "Canvas snapshot copy failed: $LASTEXITCODE" }
  $env:CARGO_HOME = "$auditRoot\cargo"; $env:RUSTUP_HOME = "$auditRoot\rustup"; $env:CARGO_NET_OFFLINE = 'true'
  $env:Path = "$auditRoot\cargo\bin;$auditRoot\node-v24.16.0-win-arm64;$env:Path"
  $results = @()
  foreach ($gate in @(@{name='canvas-test';args=@('test','--locked','--offline','-p','aexus-note-canvas')},@{name='canvas-clippy';args=@('clippy','--locked','--offline','-p','aexus-note-canvas','--all-targets','--','-D','warnings')})) {
    Status 'running' $gate.name
    $start = Get-Date
    $p = Start-Process -FilePath "$auditRoot\cargo\bin\cargo.exe" -ArgumentList $gate.args -WorkingDirectory $worktree -WindowStyle Hidden -PassThru -RedirectStandardOutput "$auditRoot\$($gate.name)-stdout.log" -RedirectStandardError "$auditRoot\$($gate.name)-stderr.log"
    $p.WaitForExit(); $p.Refresh()
    $results += @{gate=$gate.name;exit_code=$p.ExitCode;seconds=((Get-Date)-$start).TotalSeconds}
    Copy-Item -LiteralPath "$auditRoot\$($gate.name)-stdout.log" -Destination "$share\Discussion\status\windows-$($gate.name)-stdout.log" -Force
    Copy-Item -LiteralPath "$auditRoot\$($gate.name)-stderr.log" -Destination "$share\Discussion\status\windows-$($gate.name)-stderr.log" -Force
  }
  Status 'completed' $results
  if (($results | Where-Object {$_.exit_code -ne 0}).Count -gt 0) { exit 1 }
} catch { Status 'failed' $_.Exception.Message; exit 1 }
