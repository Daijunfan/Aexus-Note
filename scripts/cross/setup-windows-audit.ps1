$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$auditRoot = 'C:\AexusCrossAudit'
$statusPath = '\\Mac\Home\develop\CS\Aexus-Note-cross\Discussion\status\windows-setup.json'
function Write-AuditStatus([string]$phase, [string]$detail) {
    @{phase=$phase; detail=$detail; time=(Get-Date).ToString('o')} | ConvertTo-Json | Set-Content -LiteralPath $statusPath -Encoding UTF8
}
try {
    if ((Get-PSDrive C).Free -lt 15GB) { throw 'Windows guest has less than 15 GB free for isolated native validation.' }
    New-Item -ItemType Directory -Force -Path $auditRoot | Out-Null
    Set-Location -LiteralPath $auditRoot
    Write-AuditStatus 'installing' 'Downloading official native MSVC build prerequisites into the isolated audit directory.'
    Invoke-WebRequest -UseBasicParsing -Uri 'https://aka.ms/vs/17/release/vs_buildtools.exe' -OutFile "$auditRoot\vs_buildtools.exe"
    $signature = Get-AuthenticodeSignature -FilePath "$auditRoot\vs_buildtools.exe"
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'Microsoft') { throw 'Visual Studio bootstrapper signature verification failed.' }
    $vsArgs = @('--quiet','--wait','--norestart','--nocache','--installPath',"$auditRoot\BuildTools",'--add','Microsoft.VisualStudio.Workload.VCTools','--includeRecommended','--add','Microsoft.VisualStudio.Component.VC.Tools.ARM64')
    $installer = Start-Process -FilePath "$auditRoot\vs_buildtools.exe" -ArgumentList $vsArgs -WindowStyle Hidden -PassThru -Wait
    if ($installer.ExitCode -notin @(0,3010)) { throw "MSVC setup failed with exit code $($installer.ExitCode)." }
    Write-AuditStatus 'installing' 'MSVC installed; installing the isolated Rust MSVC toolchain.'
    $env:CARGO_HOME = "$auditRoot\cargo"
    $env:RUSTUP_HOME = "$auditRoot\rustup"
    Invoke-WebRequest -UseBasicParsing -Uri 'https://static.rust-lang.org/rustup/dist/aarch64-pc-windows-msvc/rustup-init.exe' -OutFile "$auditRoot\rustup-init.exe"
    $rustArgs = @('-y','--no-modify-path','--default-host','aarch64-pc-windows-msvc','--default-toolchain','stable','--profile','minimal','--component','clippy')
    $rustInstaller = Start-Process -FilePath "$auditRoot\rustup-init.exe" -ArgumentList $rustArgs -WindowStyle Hidden -PassThru -Wait -RedirectStandardOutput "$auditRoot\rustup-stdout.log" -RedirectStandardError "$auditRoot\rustup-stderr.log"
    if ($rustInstaller.ExitCode -ne 0) { throw "Rust installation failed with exit code $($rustInstaller.ExitCode)." }
    Write-AuditStatus 'installing' 'Rust installed; unpacking the portable Node.js runtime.'
    Invoke-WebRequest -UseBasicParsing -Uri 'https://nodejs.org/dist/v24.16.0/node-v24.16.0-win-arm64.zip' -OutFile "$auditRoot\node.zip"
    Expand-Archive -LiteralPath "$auditRoot\node.zip" -DestinationPath $auditRoot -Force
    & "$auditRoot\cargo\bin\rustc.exe" --version
    & "$auditRoot\node-v24.16.0-win-arm64\node.exe" --version
    Write-AuditStatus 'ready' 'Native ARM64 Windows MSVC, Rust and Node.js are ready for isolated workspace compilation.'
} catch {
    Write-AuditStatus 'failed' $_.Exception.Message
    Write-Error $_
    exit 1
}
