[CmdletBinding()]
param(
    [ValidateSet('', 'x86_64-pc-windows-msvc', 'aarch64-pc-windows-msvc')]
    [string] $Target = ''
)
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
if ($env:OS -ne 'Windows_NT') { throw 'Run this script on Windows with the matching MSVC build tools.' }

function Invoke-Checked([string] $Program, [string[]] $Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program failed with exit code $LASTEXITCODE." }
}

Push-Location $projectRoot
try {
    if (-not $Target) {
        $rustInfo = & rustc -vV
        if ($LASTEXITCODE -ne 0) { throw 'Cannot read the installed Rust host target.' }
        $hostLine = $rustInfo | Where-Object { $_ -like 'host: *' } | Select-Object -First 1
        if (-not $hostLine) { throw 'rustc did not report a host target.' }
        $Target = $hostLine.Substring(6).Trim()
    }
    $architectures = @{
        'x86_64-pc-windows-msvc' = @{ Name = 'x64'; Machine = 0x8664; Sha256 = 'c77f05e64e9f096bf2f1259cb0223510463c895232e4aa4eca210a4f5c972341' }
        'aarch64-pc-windows-msvc' = @{ Name = 'arm64'; Machine = 0xaa64; Sha256 = '0f779e546b5675aa00044a43b8cbf96158f4f4e5d996a3ca0e73be64c9245567' }
    }
    if (-not $architectures.ContainsKey($Target)) { throw "Unsupported Windows MSVC target: $Target" }
    $architecture = $architectures[$Target]
    $pdfium = Join-Path $projectRoot "Resources/native/pdfium/chromium-8193/win-$($architecture.Name)/pdfium.dll"
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath $pdfium).Hash.ToLowerInvariant() -ne $architecture.Sha256) {
        throw 'The bundled PDFium binary does not match its pinned source digest.'
    }
    $stream = [System.IO.File]::OpenRead($pdfium)
    try {
        $reader = New-Object System.IO.BinaryReader($stream)
        $stream.Position = 0x3c
        $peOffset = $reader.ReadUInt32()
        $stream.Position = $peOffset
        if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne $architecture.Machine) {
            throw 'PDFium PE machine type does not match the requested application target.'
        }
    } finally { $stream.Dispose() }
    $tauri = Join-Path $projectRoot 'node_modules/.bin/tauri.cmd'
    if (-not (Test-Path -LiteralPath $tauri)) { throw 'Run npm ci in this repository before packaging.' }
    $extractDrawio = Join-Path $projectRoot 'scripts/extract-drawio-webapp.py'
    if (Get-Command 'py.exe' -ErrorAction SilentlyContinue) {
        Invoke-Checked 'py.exe' @('-3', $extractDrawio)
    } elseif (Get-Command 'python.exe' -ErrorAction SilentlyContinue) {
        Invoke-Checked 'python.exe' @($extractDrawio)
    } else {
        throw 'Install Python 3 to prepare the offline Pad engine before packaging.'
    }
    Invoke-Checked 'cargo' @('build', '--locked', '--release', '--target', $Target, '-p', 'aexus-note-cli')
    $config = Join-Path $projectRoot "src-tauri/tauri.windows-$($architecture.Name).conf.json"
    Invoke-Checked $tauri @('build', '--target', $Target, '--bundles', 'nsis', '--config', $config)
    Write-Output (Join-Path $projectRoot "target/$Target/release/bundle/nsis")
} finally { Pop-Location }
