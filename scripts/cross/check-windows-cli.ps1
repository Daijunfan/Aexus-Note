#Requires -Version 5.0
# Manager-owned Windows acceptance. Invoke with named -Cli, -WorkDir,
# -PdfFixture paths in C:\AexusCrossAudit. WorkDir must be new. Its parent
# must exist. All subprocesses are noninteractive public CLI calls.
# The source is ASCII so Windows PowerShell 5 can read it without a BOM.
[CmdletBinding(PositionalBinding = $false)]
param(
    [string]$Cli,
    [string]$WorkDir,
    [string]$PdfFixture
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$script:qaBase = 'C:\AexusCrossAudit'
$script:qaUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
$script:qaCjk = [string][char]0x4e2d + [char]0x6587
$script:qaMarkers = @('AEXUS_NATIVE_VECTOR_TEXT_7029', 'AEXUS_NATIVE_FOREIGN_OBJECT_7031')
$script:qaOwned = $false
$script:qaActive = $null
$script:qaFacts = @{}
$script:qaCases = [ordered]@{}
$script:qaPlan = @(
    'status', 'folder', 'note', 'tag', 'smart-folder', 'pages', 'template',
    'settings', 'canvas', 'trash', 'search', 'attachment', 'attachment-reindex',
    'attachment-text', 'search-pdf-vector', 'search-pdf-foreign-object',
    'workspace', 'link', 'backup', 'gui', 'doctor'
)
foreach ($caseName in $script:qaPlan) {
    $script:qaCases[$caseName] = [ordered]@{
        group = $caseName
        status = 'PENDING'
        commands = @()
        evidence = $null
        reason = $null
    }
}
$script:qaReport = [ordered]@{
    schemaVersion = 1
    startedUtc = [DateTime]::UtcNow.ToString('o')
    finishedUtc = $null
    platform = 'Windows'
    powerShell = $PSVersionTable.PSVersion.ToString()
    scope = 'Public CLI smoke and native PDF text extraction on one disposable database'
    complete = $false
    ok = $false
    setupError = $null
    inputs = [ordered]@{}
    cases = $script:qaCases
    commandCount = 0
    counts = $null
}

function Assert-Audit([bool]$Condition, [string]$Reason) {
    if (-not $Condition) { throw $Reason }
}

function Write-AuditJson([string]$Path, $Value) {
    $jsonText = ConvertTo-Json -InputObject $Value -Depth 22
    [System.IO.File]::WriteAllText($Path, $jsonText + [Environment]::NewLine, $script:qaUtf8)
}

function Get-AuditPath([string]$Path, [string]$Kind) {
    # Reject drive-relative, UNC, device, traversal, alternate-stream and
    # NTFS reparse paths before opening an input or allocating output.
    Assert-Audit (-not [string]::IsNullOrWhiteSpace($Path)) "Missing named path for $Kind"
    $full = $Path.Replace('/', '\').TrimEnd([char]'\')
    $prefix = $script:qaBase + '\'
    Assert-Audit ($full.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) "Path is outside the Manager root: $full"
    $parts = $full.Substring($prefix.Length).Split([char]'\')
    $cursor = $script:qaBase
    for ($i = 0; $i -le $parts.Length; $i++) {
        if ($i -gt 0) {
            $part = $parts[$i - 1]
            Assert-Audit ($part.Length -gt 0 -and $part -notmatch '[. ]$' -and
                $part.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -lt 0 -and
                $part -notmatch '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)') "Invalid path component: $part"
            $cursor = [IO.Path]::Combine($cursor, $part)
        }
        $isLeaf = $i -eq $parts.Length
        if ($isLeaf -and $Kind -eq 'new') {
            Assert-Audit (-not (Test-Path -LiteralPath $cursor)) "WorkDir already exists: $cursor"
            continue
        }
        $attrs = [IO.File]::GetAttributes($cursor)
        Assert-Audit (($attrs -band [IO.FileAttributes]::ReparsePoint) -eq 0) "Reparse path refused: $cursor"
        $wantDir = (-not $isLeaf) -or $Kind -eq 'directory'
        Assert-Audit ((($attrs -band [IO.FileAttributes]::Directory) -ne 0) -eq $wantDir) "Unexpected path type: $cursor"
    }
    Assert-Audit ([IO.Path]::GetFullPath($full) -ieq $cursor) "Noncanonical path: $full"
    return $cursor
}

function Get-AuditMachine([string]$Path) {
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Path))
    try {
        Assert-Audit ($reader.ReadUInt16() -eq 0x5a4d) "Missing MZ header: $Path"
        $reader.BaseStream.Position = 0x3c
        $offset = $reader.ReadUInt32()
        $reader.BaseStream.Position = $offset
        Assert-Audit ($reader.ReadUInt32() -eq 0x4550) "Missing PE signature: $Path"
        return ('0x{0:X4}' -f $reader.ReadUInt16())
    } finally { $reader.Dispose() }
}

function Get-AuditId([string]$Value) {
    Assert-Audit ($Value -match '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' -and
        $Value -ne [guid]::Empty.ToString()) "Malformed public UUID: $Value"
    return $Value
}

function ConvertTo-AuditArgument([string]$Value) {
    # ProcessStartInfo on .NET Framework has no ArgumentList. Apply Win32
    # quoting to every token, including backslashes before quotes and at EOF.
    $quoted = [regex]::Replace($Value, '(\\*)"', '$1$1\"')
    return '"' + [regex]::Replace($quoted, '(\\+)$', '$1$1') + '"'
}

function Save-AuditReport {
    Write-AuditJson -Path ([IO.Path]::Combine($script:qaDir, 'report.json')) -Value $script:qaReport
}

function Invoke-AuditCase([string]$Name, [string[]]$Needs, [scriptblock]$Action) {
    $entry = $script:qaCases[$Name]
    $script:qaActive = $entry
    $missing = @($Needs | Where-Object { $script:qaCases[$_].status -ne 'PASS' })
    if ($missing.Count -gt 0) {
        $entry.status = 'BLOCKED'
        $entry.reason = 'Prerequisite did not pass: ' + ($missing -join ', ')
    } else {
        try {
            $entry.evidence = & $Action
            Assert-Audit ($entry.commands.Count -gt 0) 'No real CLI command was recorded'
            $entry.status = 'PASS'
        } catch {
            $entry.status = 'FAIL'
            $entry.reason = $_.Exception.Message
        }
    }
    $script:qaActive = $null
    Save-AuditReport
}

function Invoke-AuditCli([string[]]$Tokens, [string]$Database = $script:qaDb, [string]$Attachments = $script:qaAttachments) {
    Assert-Audit ($Tokens.Count -gt 0 -and $Tokens[0] -in @(
        'status','doctor','note','folder','tag','smart-folder','pages','attachment',
        'trash','template','settings','search','canvas','workspace','link','backup','gui'
    )) 'Command is outside the public smoke allowlist'
    Assert-Audit ($Tokens[0] -ne 'gui' -or ($Tokens.Count -gt 1 -and $Tokens[1] -eq 'reload')) 'A visible GUI command is refused'
    $argv = @('--db', $Database, '--attachments', $Attachments, '--json') + $Tokens
    $script:qaReport.commandCount++
    $label = '{0:D3}-{1}' -f $script:qaReport.commandCount, $Tokens[0]
    $script:qaActive.commands += @($label)
    $logBase = [IO.Path]::Combine($script:qaLogs, $label)
    $record = [ordered]@{
        id = $label
        group = $script:qaActive.group
        argv = @($script:qaExe) + $argv
        cwd = $script:qaDir
        startedUtc = [DateTime]::UtcNow.ToString('o')
        durationMs = $null
        timeoutMs = 45000
        timedOut = $false
        processId = $null
        exitCode = $null
        stdout = $label + '.stdout'
        stderr = $label + '.stderr'
        stdoutBytes = 0
        stderrBytes = 0
        utf8Valid = $false
        jsonOk = $false
        failure = $null
    }
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $proc = [Diagnostics.Process]::new()
    $stdout = [IO.MemoryStream]::new()
    $stderr = [IO.MemoryStream]::new()
    $running = $false
    try {
        $start = $proc.StartInfo
        $start.FileName = $script:qaExe
        $start.WorkingDirectory = $script:qaDir
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $start.RedirectStandardInput = $true
        $start.Arguments = ($argv | ForEach-Object { ConvertTo-AuditArgument $_ }) -join ' '
        $envMap = $start.EnvironmentVariables
        foreach ($key in @($envMap.Keys)) {
            if ($key -like 'AEXUS_*') { $envMap.Remove($key) }
        }
        $envMap['AEXUS_DB_PATH'] = $Database
        $envMap['AEXUS_ATTACHMENTS_DIR'] = $Attachments
        $envMap['AEXUS_NO_ACTIVATE'] = '1'
        $envMap['AEXUS_SKIP_ONBOARDING'] = '1'
        $envMap['TEMP'] = $script:qaTemp
        $envMap['TMP'] = $script:qaTemp
        $running = $proc.Start()
        Assert-Audit $running "Could not start $label"
        $record.processId = $proc.Id
        $proc.StandardInput.Close()
        # Drain both pipes concurrently, preserving original bytes. PS5's
        # native-command pipeline can otherwise transcode or block the output.
        $outTask = $proc.StandardOutput.BaseStream.CopyToAsync($stdout)
        $errTask = $proc.StandardError.BaseStream.CopyToAsync($stderr)
        if (-not $proc.WaitForExit($record.timeoutMs)) {
            $record.timedOut = $true
            if (-not $proc.HasExited) { $proc.Kill() }
            Assert-Audit ($proc.WaitForExit(5000)) "Could not stop the timed-out child $label"
        }
        $running = $false
        $record.exitCode = $proc.ExitCode
        $drained = [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($outTask, $errTask), 5000)
        Assert-Audit $drained "Subprocess output did not finish draining: $label"
        $text = $script:qaUtf8.GetString($stdout.ToArray())
        [void]$script:qaUtf8.GetString($stderr.ToArray())
        $record.utf8Valid = $true
        Assert-Audit (-not $record.timedOut) "Timed out: $label"
        Assert-Audit ($record.exitCode -eq 0) "CLI exited $($record.exitCode), see logs\$label.stdout and .stderr"
        Assert-Audit ($text.Trim().StartsWith('{') -and $text.Trim().EndsWith('}')) "Expected one JSON object: $label"
        $response = ConvertFrom-Json -InputObject $text -ErrorAction Stop
        Assert-Audit ($response -is [pscustomobject] -and $response.ok -is [bool] -and $response.ok -and
            $null -ne $response.PSObject.Properties['data']) "Expected a successful public JSON envelope: $label"
        Assert-Audit ($null -eq $response.PSObject.Properties['error'] -or $null -eq $response.error) "Success carried an error: $label"
        $record.jsonOk = $true
        return $response
    } catch {
        $record.failure = $_.Exception.Message
        throw
    } finally {
        if ($running -and -not $proc.HasExited) { $proc.Kill() }
        $record.durationMs = $timer.ElapsedMilliseconds
        $record.stdoutBytes = $stdout.Length
        $record.stderrBytes = $stderr.Length
        [IO.File]::WriteAllBytes($logBase + '.stdout', $stdout.ToArray())
        [IO.File]::WriteAllBytes($logBase + '.stderr', $stderr.ToArray())
        $stdout.Dispose()
        $stderr.Dispose()
        $proc.Dispose()
        Write-AuditJson -Path ($logBase + '.json') -Value $record
    }
}

function Assert-AuditPathMatch([string]$Observed, [string]$Expected) {
    $observedPath = $Observed.Replace('/', '\')
    if ($observedPath.StartsWith('\\?\')) { $observedPath = $observedPath.Substring(4) }
    Assert-Audit ($observedPath -ieq $Expected) "CLI used an unexpected path: $Observed"
}

function Test-AuditPdfSearch([string]$Marker) {
    $result = Invoke-AuditCli -Tokens @('search', $Marker, '--scope', 'attachments', '--limit', '10')
    $hits = @($result.data)
    Assert-Audit ($hits.Count -eq 1) "Expected one matching attachment for $Marker"
    $hit = $hits[0]
    Assert-Audit ($hit.scope -ceq 'attachment' -and $hit.id -eq $script:qaFacts.attachment -and
        $hit.attachmentId -eq $script:qaFacts.attachment -and $hit.noteId -eq $script:qaFacts.note -and
        $hit.segmentId -eq $script:qaFacts.segment) 'PDF search did not return the inserted attachment and source segment'
    Assert-Audit (($hit.snippet -replace '</?mark>', '').Contains($Marker)) "Search snippet omitted $Marker"
    return @{ query = $Marker; hit = $hit }
}

try {
    Assert-Audit ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) 'Windows is required'
    $script:qaExe = Get-AuditPath -Path $Cli -Kind 'file'
    $fixturePath = Get-AuditPath -Path $PdfFixture -Kind 'file'
    $script:qaDir = Get-AuditPath -Path $WorkDir -Kind 'new'
    Assert-Audit ([IO.Path]::GetFileName($script:qaExe) -match '^aexus-cross(?:-[a-z0-9_-]+)?\.exe$') 'Expected an Aexus cross CLI executable'
    Assert-Audit ([IO.Path]::GetExtension($fixturePath) -ieq '.pdf') 'Expected the synthetic vector PDF fixture'
    $null = New-Item -ItemType Directory -Path $script:qaDir -ErrorAction Stop
    $script:qaDir = Get-AuditPath -Path $script:qaDir -Kind 'directory'
    $script:qaOwned = $true
    $script:qaLogs = [IO.Path]::Combine($script:qaDir, 'logs')
    $script:qaDb = [IO.Path]::Combine($script:qaDir, ('Smoke ' + $script:qaCjk + '.sqlite'))
    $script:qaAttachments = [IO.Path]::Combine($script:qaDir, ('Attachments ' + $script:qaCjk))
    $script:qaTemp = [IO.Path]::Combine($script:qaDir, 'tmp')
    foreach ($path in @($script:qaLogs, $script:qaAttachments, $script:qaTemp)) {
        [void][IO.Directory]::CreateDirectory($path)
    }
    $script:qaInput = [IO.Path]::Combine($script:qaDir, ('Vector ' + $script:qaCjk + '.pdf'))
    $script:qaReport.inputs = [ordered]@{
        cli = $script:qaExe
        workDir = $script:qaDir
        database = $script:qaDb
        attachments = $script:qaAttachments
        pdfFixture = $fixturePath
        pdfCopy = $script:qaInput
    }
    $resource = [IO.Path]::Combine([IO.Path]::GetDirectoryName($script:qaExe), 'pdfium\pdfium.dll')
    $dll = Get-AuditPath -Path $resource -Kind 'file'
    $script:qaReport.inputs['pdfium'] = $dll
    $script:qaReport.inputs['cliMachine'] = Get-AuditMachine $script:qaExe
    $script:qaReport.inputs['pdfiumMachine'] = Get-AuditMachine $dll
    $script:qaReport.inputs['cliSha256'] = (Get-FileHash -LiteralPath $script:qaExe -Algorithm SHA256).Hash
    $script:qaReport.inputs['pdfiumSha256'] = (Get-FileHash -LiteralPath $dll -Algorithm SHA256).Hash
    $machine = $script:qaReport.inputs.cliMachine
    Assert-Audit ($machine -in @('0x8664','0xAA64') -and $machine -eq $script:qaReport.inputs.pdfiumMachine) 'The CLI and neighboring pdfium.dll must be matching x64 or ARM64 PE files'
    $script:qaReport.platform = if ($machine -eq '0xAA64') { 'Windows ARM64' } else { 'Windows x64' }
    $script:qaReport.inputs['fixtureSha256'] = (Get-FileHash -LiteralPath $fixturePath -Algorithm SHA256).Hash
    [IO.File]::Copy($fixturePath, $script:qaInput, $false)
    $inputHash = (Get-FileHash -LiteralPath $script:qaInput -Algorithm SHA256).Hash
    Assert-Audit ($inputHash -eq $script:qaReport.inputs.fixtureSha256) 'Fixture changed while copying'
    $stream = [IO.File]::OpenRead($script:qaInput)
    try {
        $header = [byte[]]::new(5)
        Assert-Audit ($stream.Read($header, 0, 5) -eq 5 -and [Text.Encoding]::ASCII.GetString($header) -ceq '%PDF-') 'Missing PDF header'
        $script:qaReport.inputs['fixtureBytes'] = $stream.Length
    } finally { $stream.Dispose() }
    $script:qaFacts.tag = 'winqa/' + $script:qaCjk
    $script:qaFacts.title = 'Native Smoke ' + $script:qaCjk
    $script:qaFacts.needle = 'WinCliSmokeNeedle8291'
    Save-AuditReport

    Invoke-AuditCase -Name 'status' -Needs @() -Action {
        $status = (Invoke-AuditCli -Tokens @('status')).data
        Assert-AuditPathMatch $status.databasePath $script:qaDb
        Assert-AuditPathMatch $status.attachmentsPath $script:qaAttachments
        Assert-Audit ([IO.File]::Exists($script:qaDb) -and $status.schemaVersion -eq 7 -and $status.journalMode -eq 'wal') 'Missing isolated v7 WAL database'
        foreach ($type in @('notes','deletedNotes','attachments','blockPages','drawioDiagrams','mindMaps','tags','workspaceItems','workspaceDatabases')) {
            Assert-Audit ($status.counts.$type -eq 0) "Fresh database is not empty: $type"
        }
        return $status
    }
    Invoke-AuditCase -Name 'folder' -Needs @('status') -Action {
        $name = 'Windows QA ' + $script:qaCjk
        $folder = (Invoke-AuditCli -Tokens @('folder','create',$name)).data
        $script:qaFacts.folder = Get-AuditId $folder.id
        $listing = Invoke-AuditCli -Tokens @('folder','list')
        $found = @($listing.data | Where-Object { $_.id -eq $folder.id -and $_.name -ceq $name })
        Assert-Audit ($found.Count -eq 1) 'Folder ID or Unicode name did not persist'
        return @{ id = $folder.id; name = $folder.name }
    }
    Invoke-AuditCase -Name 'note' -Needs @('folder') -Action {
        $body = $script:qaFacts.needle + ' ' + $script:qaCjk
        $created = (Invoke-AuditCli -Tokens @('note','create','--folder',$script:qaFacts.folder,
            '--title',$script:qaFacts.title,'--body',$body,'--pin','--tag',$script:qaFacts.tag)).data
        $script:qaFacts.note = Get-AuditId $created.id
        $updated = (Invoke-AuditCli -Tokens @('note','update',$created.id,'--append','Appended from Windows')).data
        $note = (Invoke-AuditCli -Tokens @('note','get',$created.id)).data
        Assert-Audit ($updated.id -eq $created.id -and $note.id -eq $created.id -and $note.title -ceq $script:qaFacts.title -and
            $note.folderId -eq $script:qaFacts.folder -and $note.isPinned -eq $true -and $note.tags -ccontains $script:qaFacts.tag -and
            $note.plainText.Contains($body) -and $note.plainText.Contains('Appended from Windows')) 'Note content, identity or metadata mismatch'
        return @{ id = $note.id; title = $note.title; tags = $note.tags; folderId = $note.folderId }
    }
    Invoke-AuditCase -Name 'tag' -Needs @('note') -Action {
        $tags = Invoke-AuditCli -Tokens @('tag','list','--query','winqa')
        $tag = @($tags.data | Where-Object { $_.tag -ceq $script:qaFacts.tag })
        $owners = Invoke-AuditCli -Tokens @('tag','notes','winqa')
        Assert-Audit ($tag.Count -eq 1 -and $tag[0].count -eq 1 -and @($owners.data).Count -eq 1 -and
            $owners.data[0].id -eq $script:qaFacts.note) 'Nested Unicode tag or parent-tag match failed'
        return @{ tag = $tag[0].tag; noteId = $owners.data[0].id }
    }
    Invoke-AuditCase -Name 'smart-folder' -Needs @('note') -Action {
        $smart = (Invoke-AuditCli -Tokens @('smart-folder','create','--name','Pinned Windows QA','--mode','all',
            '--rule',('tag=' + $script:qaFacts.tag),'--rule','pinned=true')).data
        $smartId = Get-AuditId $smart.id
        $matched = Invoke-AuditCli -Tokens @('smart-folder','notes',$smartId)
        Assert-Audit ($smart.matchMode -ceq 'all' -and @($matched.data).Count -eq 1 -and
            $matched.data[0].id -eq $script:qaFacts.note) 'Smart folder did not match the pinned tagged note'
        return @{ id = $smartId; noteId = $matched.data[0].id; matchMode = $smart.matchMode }
    }
    Invoke-AuditCase -Name 'pages' -Needs @('folder') -Action {
        $page = (Invoke-AuditCli -Tokens @('pages','create','notion','--title','Windows Page',
            '--body','Page smoke body','--folder',$script:qaFacts.folder)).data
        $pageId = Get-AuditId $page.id
        $script:qaFacts.page = $pageId
        $tree = Invoke-AuditCli -Tokens @('pages','tree','--folder',$script:qaFacts.folder)
        $found = @($tree.data | Where-Object { $_.reference.id -eq $pageId -and $_.reference.kind -ceq 'notion' })
        Assert-Audit ($page.kind -ceq 'notion' -and $found.Count -eq 1) 'Created block page missing from the expected folder tree'
        return @{ reference = $found[0].reference; folderId = $script:qaFacts.folder }
    }
    Invoke-AuditCase -Name 'template' -Needs @('note') -Action {
        $saved = (Invoke-AuditCli -Tokens @('template','save',$script:qaFacts.note,'--name','Windows Template')).data
        $templateId = Get-AuditId $saved.id
        $preview = (Invoke-AuditCli -Tokens @('template','preview',$templateId)).data
        Assert-Audit ($saved.isBuiltIn -eq $false -and $preview.id -eq $templateId -and
            $preview.name -ceq 'Windows Template' -and @($preview.document.segments).Count -gt 0) 'Custom template or preview is missing'
        return @{ templateId = $templateId; name = $preview.name }
    }
    Invoke-AuditCase -Name 'settings' -Needs @('status') -Action {
        $updated = (Invoke-AuditCli -Tokens @('settings','set','appearance','dark')).data
        $reloaded = (Invoke-AuditCli -Tokens @('settings','get')).data
        Assert-Audit ($updated.appearance -ceq 'dark' -and $reloaded.appearance -ceq 'dark') 'Appearance did not persist across processes'
        return @{ appearance = $reloaded.appearance }
    }
    Invoke-AuditCase -Name 'canvas' -Needs @('status') -Action {
        $title = 'Windows Diagram ' + $script:qaCjk
        $item = (Invoke-AuditCli -Tokens @('canvas','create','--kind','diagram','--title',$title)).data
        $canvasId = Get-AuditId $item.id
        $doc = (Invoke-AuditCli -Tokens @('canvas','get',$canvasId)).data
        $list = Invoke-AuditCli -Tokens @('canvas','list','--kind','diagram')
        $matching = @($list.data | Where-Object { $_.id -eq $canvasId -and $_.title -ceq $title })
        Assert-Audit ($item.kind -ceq 'diagram' -and $doc.kind -ceq 'diagram' -and $doc.title -ceq $title -and
            @($doc.pages).Count -gt 0 -and $matching.Count -eq 1) 'Diagram identity, DSL or title did not persist'
        return @{ id = $canvasId; title = $doc.title; kind = $doc.kind; pages = @($doc.pages).Count }
    }
    Invoke-AuditCase -Name 'trash' -Needs @('folder') -Action {
        $item = (Invoke-AuditCli -Tokens @('note','create','--title','Disposable trash fixture','--folder',$script:qaFacts.folder)).data
        $victim = Get-AuditId $item.id
        $deletion = (Invoke-AuditCli -Tokens @('note','delete',$victim)).data
        $trash = Invoke-AuditCli -Tokens @('trash','list','--kind','notes')
        $deleted = @($trash.data | Where-Object { $_.reference.id -eq $victim -and $_.isDeleted -eq $true })
        Assert-Audit ($deletion.deletedId -eq $victim -and $deletion.permanent -eq $false -and $deleted.Count -eq 1) 'Soft deletion did not reach trash'
        $restored = (Invoke-AuditCli -Tokens @('trash','restore',('notes:' + $victim))).data
        $active = (Invoke-AuditCli -Tokens @('note','get',$victim)).data
        Assert-Audit ($restored.id -eq $victim -and $restored.kind -ceq 'notes' -and $active.id -eq $victim -and
            $active.isDeleted -eq $false) 'Trash restore did not restore the original identity'
        return @{ deletedId = $deletion.deletedId; restoredId = $active.id }
    }
    Invoke-AuditCase -Name 'search' -Needs @('note') -Action {
        $result = Invoke-AuditCli -Tokens @('search',$script:qaFacts.needle,'--scope','notes','--limit','10')
        $hits = @($result.data)
        Assert-Audit ($hits.Count -eq 1 -and $hits[0].scope -ceq 'note' -and $hits[0].id -eq $script:qaFacts.note -and
            $hits[0].title -ceq $script:qaFacts.title) 'Note body search returned the wrong owner'
        return @{ query = $script:qaFacts.needle; hit = $hits[0] }
    }
    Invoke-AuditCase -Name 'attachment' -Needs @('note') -Action {
        $pdf = (Invoke-AuditCli -Tokens @('attachment','add',$script:qaFacts.note,$script:qaInput,'--kind','pdf')).data
        $script:qaFacts.attachment = Get-AuditId $pdf.id
        $pdfName = [IO.Path]::GetFileName($script:qaInput)
        Assert-Audit ($pdf.noteId -eq $script:qaFacts.note -and $pdf.kind -ceq 'pdf' -and $pdf.filename -ceq $pdfName -and
            $pdf.mimeType -ceq 'application/pdf' -and $pdf.byteSize -eq $script:qaReport.inputs.fixtureBytes) 'Imported PDF metadata or note identity mismatch'
        $script:qaFacts.importedText = ''
        if ($null -ne $pdf.PSObject.Properties['ocrText']) { $script:qaFacts.importedText = [string]$pdf.ocrText }
        $anchor = (Invoke-AuditCli -Tokens @('attachment','source',$pdf.id,'--anchor')).data
        $script:qaFacts.segment = Get-AuditId $anchor.segmentId
        Assert-Audit ($anchor.noteId -eq $script:qaFacts.note -and $anchor.attachmentId -eq $pdf.id) 'Attachment source anchor does not point at its original note'
        $export = [IO.Path]::Combine($script:qaDir, 'roundtrip.pdf')
        $preview = (Invoke-AuditCli -Tokens @('attachment','preview',$pdf.id,'--out',$export)).data
        Assert-AuditPathMatch $preview.path $export
        $verified = Get-AuditPath -Path $export -Kind 'file'
        $hash = (Get-FileHash -LiteralPath $verified -Algorithm SHA256).Hash
        Assert-Audit ($hash -eq $script:qaReport.inputs.fixtureSha256) 'Exported attachment bytes differ from fixture'
        return @{ attachmentId = $pdf.id; noteId = $pdf.noteId; segmentId = $anchor.segmentId; sha256 = $hash }
    }
    Invoke-AuditCase -Name 'attachment-reindex' -Needs @('attachment') -Action {
        # A positional ID forces extraction again even when import already found text.
        $result = (Invoke-AuditCli -Tokens @('attachment','reindex',$script:qaFacts.attachment)).data
        Assert-Audit ($result.examined -eq 1 -and @($result.indexed).Count -eq 1 -and
            $result.indexed[0] -eq $script:qaFacts.attachment) 'Expected the exact imported attachment to be reindexed'
        return $result
    }
    Invoke-AuditCase -Name 'attachment-text' -Needs @('attachment-reindex') -Action {
        $listed = Invoke-AuditCli -Tokens @('attachment','list','--kind','pdf','--note',$script:qaFacts.note)
        $records = @($listed.data)
        Assert-Audit ($records.Count -eq 1 -and $records[0].id -eq $script:qaFacts.attachment -and
            $records[0].noteId -eq $script:qaFacts.note) 'Reloaded attachment does not match the import'
        foreach ($marker in $script:qaMarkers) {
            Assert-Audit ($script:qaFacts.importedText.Contains($marker)) "Automatic PDF extraction omitted $marker"
            Assert-Audit ($records[0].ocrText.Contains($marker)) "Persisted PDF text omitted $marker after reindex"
        }
        return @{ id = $records[0].id; verifiedMarkers = $script:qaMarkers; persistedText = $records[0].ocrText }
    }
    # Keep the two searches independent so a partial extraction remains visible.
    Invoke-AuditCase -Name 'search-pdf-vector' -Needs @('attachment') -Action {
        Test-AuditPdfSearch $script:qaMarkers[0]
    }
    Invoke-AuditCase -Name 'search-pdf-foreign-object' -Needs @('attachment') -Action {
        Test-AuditPdfSearch $script:qaMarkers[1]
    }
    Invoke-AuditCase -Name 'workspace' -Needs @('status') -Action {
        $db = (Invoke-AuditCli -Tokens @('workspace','db-create','--title','Windows work board','--view','board','--columns','Open,Done')).data
        $dbId = Get-AuditId $db.id
        $item = (Invoke-AuditCli -Tokens @('workspace','db-item-add',$dbId,'--title','Windows work item','--column','Open')).data
        $itemId = Get-AuditId $item.id
        $null = Invoke-AuditCli -Tokens @('workspace','db-item-move',$itemId,'--column','Done')
        $null = Invoke-AuditCli -Tokens @('workspace','db-item-update',$itemId,'--notes',$script:qaCjk,'--flagged','true')
        $rows = @((Invoke-AuditCli -Tokens @('workspace','db-items',$dbId)).data)
        Assert-Audit ($rows.Count -eq 1 -and $rows[0].id -eq $itemId -and $rows[0].isFlagged -and $rows[0].notes -ceq $script:qaCjk) 'Workspace item update did not persist'
        return @{ database = $dbId; item = $rows[0] }
    }
    Invoke-AuditCase -Name 'link' -Needs @('note','pages') -Action {
        $source = 'note:' + $script:qaFacts.note
        $target = 'aexus://blockPage/' + $script:qaFacts.page
        $link = (Invoke-AuditCli -Tokens @('link','add','--from',$source,'--to',$target,'--relation','embed')).data
        $linkId = Get-AuditId $link.id
        $rows = @((Invoke-AuditCli -Tokens @('link','list','--entity',$target)).data)
        Assert-Audit ($rows.Count -eq 1 -and $rows[0].id -eq $linkId -and $rows[0].relationType -ceq 'embed') 'Expected the cross-entity link to resolve'
        $graph = (Invoke-AuditCli -Tokens @('link','graph','--entity',$target)).data
        Assert-Audit (@($graph.crossLinks | Where-Object { $_.id -eq $linkId }).Count -eq 1) 'Expected the edge in the scoped graph'
        $removed = (Invoke-AuditCli -Tokens @('link','remove','--id',$linkId)).data
        Assert-Audit ($removed.removedId -eq $linkId) 'Cross-link removal reported the wrong ID'
        return @{ id = $linkId; entity = $target; graphEdges = @($graph.crossLinks).Count }
    }
    Invoke-AuditCase -Name 'backup' -Needs @('attachment','workspace') -Action {
        $bundle = [IO.Path]::Combine($script:qaDir, ('Backup ' + $script:qaCjk + '.aexusbackup'))
        for ($attempt = 0; $attempt -lt 2; $attempt++) {
            $created = (Invoke-AuditCli -Tokens @('backup','create',$bundle)).data
            Assert-AuditPathMatch $created.bundlePath $bundle
        }
        $inspection = (Invoke-AuditCli -Tokens @('backup','inspect',$bundle)).data
        Assert-Audit ($inspection.schemaVersion -eq 2 -and $inspection.counts.notes -gt 0 -and $inspection.counts.attachments -eq 1 -and $inspection.counts.workspaceItems -eq 1) 'Backup manifest omitted saved entities'
        $receiver = [IO.Path]::Combine($script:qaDir, 'restored.sqlite')
        $receiverFiles = [IO.Path]::Combine($script:qaDir, 'RestoredFiles')
        $restored = (Invoke-AuditCli -Tokens @('backup','restore',$bundle) -Database $receiver -Attachments $receiverFiles).data
        Assert-AuditPathMatch $restored.restoredFrom $bundle
        $note = (Invoke-AuditCli -Tokens @('note','get',$script:qaFacts.note) -Database $receiver -Attachments $receiverFiles).data
        Assert-Audit ($note.title -ceq $script:qaFacts.title -and $note.plainText.Contains($script:qaFacts.needle)) 'Restored note was missing original content'
        return @{ path = $bundle; counts = $inspection.counts; restoredNote = $note.id }
    }
    Invoke-AuditCase -Name 'gui' -Needs @('status') -Action {
        $result = (Invoke-AuditCli -Tokens @('gui','reload','--entity','windows_cli_smoke')).data
        Assert-AuditPathMatch $result.dbPath $script:qaDb
        Assert-Audit ($result.notified -eq $true -and $result.entity -ceq 'windows_cli_smoke') 'GUI reload did not acknowledge the requested entity'
        return $result
    }
    Invoke-AuditCase -Name 'doctor' -Needs @('status') -Action {
        $result = (Invoke-AuditCli -Tokens @('doctor')).data
        Assert-Audit ($result.healthy -eq $true -and $result.integrityCheck -ceq 'ok' -and $result.schemaVersion -eq 7 -and
            $result.journalMode -eq 'wal' -and @($result.missingAttachments).Count -eq 0 -and
            @($result.brokenCrossLinks).Count -eq 0 -and $result.prunedCrossLinks -eq 0) 'Doctor found a store or attachment problem'
        return $result
    }
} catch {
    $script:qaReport.setupError = $_.Exception.Message
}
$totals = [ordered]@{ PASS = 0; FAIL = 0; BLOCKED = 0 }
foreach ($entry in $script:qaCases.Values) {
    if ($entry.status -eq 'PENDING') {
        $entry.status = 'BLOCKED'
        $entry.reason = 'No invocation completed. See setupError or prior results.'
    }
    $totals[$entry.status]++
}
$script:qaReport.counts = $totals
$script:qaReport.finishedUtc = [DateTime]::UtcNow.ToString('o')
$script:qaReport.complete = $null -eq $script:qaReport.setupError -and $totals.BLOCKED -eq 0
$script:qaReport.ok = $script:qaReport.complete -and $totals.FAIL -eq 0 -and $totals.PASS -eq $script:qaPlan.Count
$reportPath = $null
if ($script:qaOwned) {
    Save-AuditReport
    $reportPath = [IO.Path]::Combine($script:qaDir, 'report.json')
}
$summary = [ordered]@{
    ok = $script:qaReport.ok
    complete = $script:qaReport.complete
    counts = $totals
    commands = $script:qaReport.commandCount
    report = $reportPath
    setupError = $script:qaReport.setupError
}
Write-Output (ConvertTo-Json -InputObject $summary -Compress -Depth 4)
if ($script:qaReport.ok) { exit 0 }
if ($totals.FAIL -gt 0) { exit 1 }
exit 2
