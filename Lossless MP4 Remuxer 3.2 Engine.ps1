#Requires -Version 5.1
param(
    [string]$InputMP4,
    [string]$InputMKV,
    [string]$MP4BoxExe,
    [string]$FFmpegExe,
    [string]$FFprobeExe,
    [string]$MKVMergeExe,
    [int]$TrueHDIndex = -1,
    [string]$KeepMKVAudioIndices = '',
    [string]$KeepMP4AudioIds = '',
    [string]$KeepMP4SubtitleIds = '',
    [switch]$Confirmed
)

# Lossless MP4 Remuxer 3.2 - Windows PowerShell 5.1
# Preserves source files and copies media without re-encoding.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Remuxer Sync Analysis.ps1')
Add-Type -AssemblyName System.Windows.Forms
[System.Windows.Forms.Application]::EnableVisualStyles()
$script:watch = [System.Diagnostics.Stopwatch]::New()
$script:log = $null
$script:step = 0
$script:steps = 1
$script:roughStepSeconds = 60.0
$script:tempDir = $null
$script:success = $false
$script:stageFraction = 0.0
$script:timestampWarnings = 0
$script:timestampSamples = New-Object 'System.Collections.Generic.List[string]' 

function Say([string]$message) {
    $stamp = (Get-Date).ToString('HH:mm:ss')
    $line = "[$stamp] $message"
    Write-Host $line
    if ($script:log) { Add-Content -LiteralPath $script:log -Value $line -Encoding UTF8 }
}
function Pick([string]$title,[string]$filter) {
    $d = New-Object System.Windows.Forms.OpenFileDialog
    $d.Title = $title
    $d.Filter = $filter
    $d.CheckFileExists = $true
    $d.Multiselect = $false
    if ($d.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { throw "Selection cancelled: $title" }
    return $d.FileName
}
function Find-Tool([string]$name) {
    # Search portable/common installation paths and PATH without requiring a specific C: layout.
    $candidates = New-Object 'System.Collections.Generic.List[string]'
    $cmd = Get-Command $name -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source) { $candidates.Add($cmd.Source) }
    $roots = New-Object 'System.Collections.Generic.List[string]'
    foreach($r in @($PSScriptRoot, 'C:\ffmpeg\bin', 'C:\ffmpeg', 'C:\Tools\FFmpeg\bin', 'C:\Tools\FFmpeg', 'C:\Tools\GPAC', 'C:\Tools\MkvToolNix', 'C:\Program Files\GPAC', 'C:\Program Files\MKVToolNix', 'C:\Program Files (x86)\GPAC', 'C:\Program Files (x86)\MKVToolNix', 'C:\ProgramData\chocolatey\bin', 'C:\ProgramData\chocolatey\lib\ffmpeg\tools\ffmpeg\bin', "$env:LOCALAPPDATA\Microsoft\WinGet\Links", "$env:USERPROFILE\scoop\shims", "$env:USERPROFILE\scoop\apps\ffmpeg\current\bin", "$env:USERPROFILE\scoop\apps\mkvtoolnix\current", "$env:USERPROFILE\scoop\apps\gpac\current")) {
        if ($r -and -not $roots.Contains($r)) { $roots.Add($r) }
    }
    foreach($envRoot in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA, $env:USERPROFILE)) {
        if($envRoot){
            foreach($sub in @('GPAC','MKVToolNix','ffmpeg','ffmpeg\bin','Tools\FFmpeg\bin','Tools\GPAC','Tools\MKVToolNix')) {
                $roots.Add((Join-Path $envRoot $sub))
            }
        }
    }
    foreach($r in $roots) {
        $candidates.Add((Join-Path $r $name))
        $candidates.Add((Join-Path (Join-Path $r 'bin') $name))
    }
    # Installed applications sometimes expose their installation path in the registry.
    foreach($app in @('GPAC','MKVToolNix','FFmpeg')) {
        foreach($base in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall')) {
            if(Test-Path $base) {
                foreach($entry in @(Get-ItemProperty "$base\*" -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match $app })) {
                    if($entry.InstallLocation){
                        $candidates.Add((Join-Path $entry.InstallLocation $name))
                        $candidates.Add((Join-Path (Join-Path $entry.InstallLocation 'bin') $name))
                    }
                }
            }
        }
    }
    foreach($path in $candidates) {
        if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        if ([System.IO.Path]::GetFileName($path) -ine $name) { continue }
        $stdoutPath=[System.IO.Path]::GetTempFileName()
        $stderrPath=[System.IO.Path]::GetTempFileName()
        try {
            # Check that the executable launches; avoid accepting a broken placeholder.
            $arguments=if ($name -ieq 'mkvmerge.exe'){'--version'}else{'-version'}
            $process=Start-Process -FilePath $path -ArgumentList $arguments -NoNewWindow -PassThru -Wait -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath -ErrorAction Stop
            if($process.ExitCode -eq 0){return $path}
        } catch { continue }
        finally {
            Remove-Item -LiteralPath $stdoutPath,$stderrPath -Force -ErrorAction SilentlyContinue
        }
    }
    return $null
}
function Check-Dependencies {
    Write-Host 'Checking required software...' -ForegroundColor Cyan
    $wanted=@(
        @{ Name='MP4Box.exe'; Title='GPAC / MP4Box'; Url='https://github.com/gpac/gpac/releases' },
        @{ Name='ffmpeg.exe'; Title='FFmpeg'; Url='https://www.gyan.dev/ffmpeg/builds/' },
        @{ Name='ffprobe.exe'; Title='FFprobe (included with FFmpeg)'; Url='https://www.gyan.dev/ffmpeg/builds/' },
        @{ Name='mkvmerge.exe'; Title='MKVToolNix'; Url='https://mkvtoolnix.download/downloads.html#windows' }
    )
    $found=@{}; $missing=@()
    foreach($item in $wanted){
        $path=Find-Tool $item.Name
        if($path){$found[$item.Name]=$path; Write-Host "[OK] $($item.Title): $path" -ForegroundColor Green}
        else {$missing+= $item; Write-Host "[MISSING] $($item.Title)" -ForegroundColor Yellow}
    }
    if($missing.Count -gt 0){
        Write-Host ''
        foreach($item in $missing){Write-Host "  $($item.Title): $($item.Url)" -ForegroundColor Cyan}
        Write-Host ''
        Write-Host 'Please download and install the missing apps, then re-try Lossless MP4 Remuxer' -ForegroundColor Yellow
        return $null
    }
    return $found
}
function DurationText([double]$seconds) {
    if ($seconds -lt 0) { $seconds = 0 }
    $ts = [TimeSpan]::FromSeconds([Math]::Floor($seconds))
    if ($ts.TotalHours -ge 1) { return $ts.ToString('h\:mm\:ss') }
    return $ts.ToString('mm\:ss')
}
function Progress([string]$stage,[double]$fraction) {
    $fraction = [Math]::Min(1.0,[Math]::Max(0.0,$fraction))
    $overall = [Math]::Min(99.0,(($script:step + $fraction) / $script:steps) * 100)
    $elapsed = $script:watch.Elapsed.TotalSeconds
    $eta = 'calculating'
    if ($script:step + $fraction -gt 0.07 -and $elapsed -gt 2) {
        $remaining = ($elapsed / ($script:step + $fraction)) * ($script:steps - ($script:step + $fraction))
        $eta = '~' + (DurationText $remaining) + ' (rough)'
    }
    $text = "Elapsed $(DurationText $elapsed) | Remaining $eta | Stage $($script:step+1)/$($script:steps)"
    Write-Progress -Activity 'Lossless MP4 Remuxer 3.2' -Status "$stage - $text" -PercentComplete ([int]$overall)
    # Machine-readable progress for the Windows GUI log monitor.
    $now=[DateTime]::UtcNow
    if(-not $script:lastGuiProgress -or ($now-$script:lastGuiProgress).TotalSeconds -ge 2 -or [int]$overall -ge 99){
      $script:lastGuiProgress=$now
      Write-Host ("GUI_PROGRESS|{0}|{1}|{2}" -f ([int]$overall),$stage,$eta)
    }
}
function NextStep([string]$caption) {
    Say "Finished: $caption"
    $script:step++
    Progress 'Next operation' 0
}
function ReadOutputNew([string]$file,[ref]$offset,[string]$tag) {
    if (-not (Test-Path -LiteralPath $file)) { return }
    $fs = New-Object System.IO.FileStream($file,[System.IO.FileMode]::Open,[System.IO.FileAccess]::Read,[System.IO.FileShare]::ReadWrite)
    try {
        if ($fs.Length -le $offset.Value) { return }
        $fs.Position = [long]$offset.Value
        $reader = New-Object System.IO.StreamReader($fs)
        $body = $reader.ReadToEnd()
        $offset.Value = $fs.Length
        $reader.Dispose()
        # MP4Box prints ISO writing progress on stderr with carriage returns.
        foreach ($line in ($body -split '[\r\n]+')) {
            $line = $line.Trim()
            if (-not $line -or $line.Length -ge 500) { continue }
            if ($line -match 'non.monotonically increasing dts|Non-monotonous DTS|invalid, non monotonically increasing dts') {
                $script:timestampWarnings++
                if ($script:timestampSamples.Count -lt 5) { $script:timestampSamples.Add($line) }
                if ($script:timestampWarnings -le 3) { Say "TIMESTAMP WARNING: $line" }
                elseif ($script:timestampWarnings -eq 4) { Say 'Further duplicate timestamp messages suppressed; count tracked.' }
                continue
            }
            if ($line -match 'ISO File Writing:.*\((\d{1,3})/100\)') {
                $pct = [int]$matches[1]
                $script:stageFraction = [Math]::Max($script:stageFraction, ($pct / 100.0))
                # Reduce duplicate log lines; retain 10% milestones and 100%.
                if ($pct -eq 100 -or ($pct % 10 -eq 0)) { Say "PROGRESS: ISO file writing $pct%" }
            } elseif ($line -match '^(\[iso file\] Unknown box type|Removing track ID|Saving .+ Interleaving)') {
                Say "INFO: $line"
            } else {
                Say "$tag $line"
            }
        }
    } finally { $fs.Dispose() }
}
function QuoteArg([string]$s) {
    # Proper Windows command-line quoting; handles paths with spaces and trailing backslashes.
    if ($s -notmatch '[\s"]' -and $s.Length -gt 0) { return $s }
    $result = '"'; $slashes = 0
    foreach ($ch in $s.ToCharArray()) {
        if ($ch -eq '\') { $slashes++; continue }
        if ($ch -eq '"') {
            $result += ('\' * ($slashes * 2 + 1)) + '"'
            $slashes=0; continue
        }
        $result += ('\' * $slashes) + $ch
        $slashes=0
    }
    return $result + ('\' * ($slashes * 2)) + '"'
}
function Execute([string]$exe,[string[]]$arguments,[string]$caption) {
    Say "START: $caption"
    $quoted = (($arguments | ForEach-Object { QuoteArg ([string]$_) }) -join ' ')
    Say ('Command: ' + (QuoteArg $exe) + ' ' + $quoted)
    $out = Join-Path $script:tempDir ([Guid]::NewGuid().ToString('N') + '.stdout.txt')
    $err = Join-Path $script:tempDir ([Guid]::NewGuid().ToString('N') + '.stderr.txt')
    $start = [DateTime]::UtcNow
    $script:stageFraction = 0.0
    $script:timestampWarnings = 0
    $script:timestampSamples.Clear()
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = $quoted
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    $outStream = $null; $errStream = $null
    try {
        $outStream = [System.IO.FileStream]::new($out,[System.IO.FileMode]::Create,[System.IO.FileAccess]::Write,[System.IO.FileShare]::ReadWrite,65536,$true)
        $errStream = [System.IO.FileStream]::new($err,[System.IO.FileMode]::Create,[System.IO.FileAccess]::Write,[System.IO.FileShare]::ReadWrite,65536,$true)
        if (-not $p.Start()) { throw "Unable to start $exe" }
        $stdoutTask = $p.StandardOutput.BaseStream.CopyToAsync($outStream)
        $stderrTask = $p.StandardError.BaseStream.CopyToAsync($errStream)
        $a=[long]0; $b=[long]0
        while (-not $p.WaitForExit(600)) {
            ReadOutputNew $out ([ref]$a) 'OUT:'
            ReadOutputNew $err ([ref]$b) 'DIAGNOSTIC:'
            $stageSeconds=([DateTime]::UtcNow - $start).TotalSeconds
            $timed=[Math]::Min(0.9,($stageSeconds / [Math]::Max(20.0,$script:roughStepSeconds)))
            Progress $caption ([Math]::Max($timed,$script:stageFraction))
        }
        $p.WaitForExit()
        # Ensure output has been fully copied and the process has finalized.
        [System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]@($stdoutTask,$stderrTask))
        $outStream.Flush(); $errStream.Flush()
        ReadOutputNew $out ([ref]$a) 'OUT:'
        ReadOutputNew $err ([ref]$b) 'DIAGNOSTIC:'
        $p.Refresh()
        $exitCode=[int]$p.ExitCode
        Say "Process exit code: $exitCode"
        if ($script:timestampWarnings -gt 0) {
            Say "WARNING: $($script:timestampWarnings) non-monotonic timestamp diagnostics occurred during: $caption"
            foreach ($sample in $script:timestampSamples) { Say "TIMESTAMP SAMPLE: $sample" }
            if ($caption -match '^Package MKV audio track ') {
                throw "STOPPED: $($script:timestampWarnings) non-monotonic DTS warnings during selected MKV audio MP4 packaging. Output is not trusted; working files retained for inspection."
            }
        }
        if ($exitCode -ne 0) { throw "$caption failed (exit $exitCode). Review detailed log." }
        Say "Completed in $(DurationText (([DateTime]::UtcNow - $start).TotalSeconds))"
        NextStep $caption
    } finally {
        if ($outStream) { $outStream.Dispose() }
        if ($errStream) { $errStream.Dispose() }
        $p.Dispose()
    }
}
function Mp4Info([string]$p,[string]$exe) {
    # Avoid PowerShell 5.1 turning benign native stderr warnings into terminating errors.
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { $lines = & $exe -info $p 2>&1 | ForEach-Object { $_.ToString() }; $info = $lines -join "`n" }
    finally { $ErrorActionPreference = $old }
    if ($info -notmatch '(?m)^# Track\s+\d+\s+Info\s+-\s+ID\s+\d+') { throw 'MP4Box could not report recognizable MP4 tracks.' }
    return $info
}
function Tracks([string]$text) {
    $pat = '(?ms)^# Track\s+\d+\s+Info\s+-\s+ID\s+(\d+)(.*?)(?=^# Track\s+\d+\s+Info\s+-\s+ID\s+\d+|\z)'
    $list = New-Object 'System.Collections.Generic.List[object]'
    foreach ($m in [regex]::Matches($text,$pat)) {
        $mt = [regex]::Match($m.Value,'(?m)^Media Type:\s*([^\r\n]+)')
        if ($mt.Success) {
            $id = [int]::Parse($m.Groups[1].Value)
            if ($id -gt 0) { $list.Add([pscustomobject]@{Id=$id;Type=$mt.Groups[1].Value.Trim()}) }
        }
    }
    return $list.ToArray()
}
function ParseChapterXml([string]$path,[string]$out) {
    [xml]$doc = Get-Content -LiteralPath $path -Raw -Encoding UTF8
    $nodes = $doc.SelectNodes("//*[local-name()='ChapterAtom'][*[local-name()='ChapterTimeStart']]")
    if (-not $nodes -or $nodes.Count -eq 0) { throw 'No Matroska ChapterAtom/ChapterTimeStart entries found in chapters.xml.' }
    $items = New-Object 'System.Collections.Generic.List[object]'
    foreach ($node in $nodes) {
        $timeNode = $node.SelectSingleNode("./*[local-name()='ChapterTimeStart']")
        $raw = $timeNode.InnerText.Trim()
        if ($raw -notmatch '^(\d+):(\d{2}):(\d{2})(?:\.(\d+))?$') { throw "Unexpected chapter timestamp: $raw" }
        $h=[int]$matches[1]; $mi=[int]$matches[2]; $s=[int]$matches[3]
        if ($mi -gt 59 -or $s -gt 59) { throw "Invalid chapter timestamp: $raw" }
        $ms=0; if ($matches[4]) { $ms=[int](($matches[4] + '000').Substring(0,3)) }
        $ticks=(((($h*60)+$mi)*60)+$s)*1000 + $ms
        $nameNode = $node.SelectSingleNode("./*[local-name()='ChapterDisplay'][*[local-name()='ChapterLanguage']='eng' or *[local-name()='ChapterLanguage']='en']/*[local-name()='ChapterString']")
        if (-not $nameNode) { $nameNode = $node.SelectSingleNode("./*[local-name()='ChapterDisplay']/*[local-name()='ChapterString']") }
        $title = if ($nameNode -and $nameNode.InnerText.Trim()) { $nameNode.InnerText.Trim() } else { 'Chapter ' + ($items.Count + 1) }
        $title = ($title -replace '[\r\n]+',' ').Trim()
        $items.Add([pscustomobject]@{Ms=[long]$ticks;Title=$title})
    }
    $ordered = @($items | Sort-Object Ms -Unique)
    if ($ordered.Count -eq 0) { throw 'No chapters were parsed.' }
    $lines = New-Object 'System.Collections.Generic.List[string]'
    for($i=0;$i -lt $ordered.Count;$i++) {
        $ts = [TimeSpan]::FromMilliseconds($ordered[$i].Ms)
        $prefix = 'CHAPTER' + ($i+1).ToString('00')
        $stamp = ('{0:00}:{1:00}:{2:00}.{3:000}' -f [int][math]::Floor($ts.TotalHours),$ts.Minutes,$ts.Seconds,$ts.Milliseconds)
        $lines.Add("$prefix=$stamp")
        $lines.Add("${prefix}NAME=$($ordered[$i].Title)")
    }
    [System.IO.File]::WriteAllLines($out,$lines,[System.Text.UTF8Encoding]::new($false))
    return $ordered.Count
}
function ParseMkvChapters([string]$path,[string]$out,[string]$ffprobe) {
    $inspection=Probe $path $ffprobe
    $chapters=@($inspection.chapters | Where-Object { $null -ne $_ })
    if ($chapters.Count -eq 0) { throw "No embedded chapters were detected in MKV: $path" }
    $items=New-Object 'System.Collections.Generic.List[object]'
    foreach($chapter in $chapters) {
        $raw=[string]$chapter.start_time
        $value=[decimal]0
        if (-not [decimal]::TryParse($raw,[System.Globalization.NumberStyles]::Float,[System.Globalization.CultureInfo]::InvariantCulture,[ref]$value)) {
            throw "Invalid MKV chapter start_time: $raw"
        }
        if ($value -lt 0) { throw "Invalid negative MKV chapter start_time: $raw" }
        $milliseconds=[long][math]::Round([double]$value*1000.0,[MidpointRounding]::AwayFromZero)
        $title=[string]$chapter.tags.title
        if ([string]::IsNullOrWhiteSpace($title)) { $title='Chapter '+($items.Count+1) }
        $title=($title -replace '[\r\n]+',' ').Trim()
        $items.Add([pscustomobject]@{Ms=$milliseconds;Title=$title})
    }
    $ordered=@($items | Sort-Object Ms -Unique)
    $lines=New-Object 'System.Collections.Generic.List[string]'
    for($i=0;$i -lt $ordered.Count;$i++) {
        $ts=[TimeSpan]::FromMilliseconds($ordered[$i].Ms)
        $prefix='CHAPTER'+($i+1).ToString('00')
        $stamp=('{0:00}:{1:00}:{2:00}.{3:000}' -f [int][math]::Floor($ts.TotalHours),$ts.Minutes,$ts.Seconds,$ts.Milliseconds)
        $lines.Add("$prefix=$stamp")
        $lines.Add("${prefix}NAME=$($ordered[$i].Title)")
    }
    [System.IO.File]::WriteAllLines($out,$lines,[System.Text.UTF8Encoding]::new($false))
    return $ordered.Count
}
# Run JSON-producing tools with stdout separated from stderr. Windows PowerShell 5.1
# can convert native stderr records into PowerShell ErrorRecord text when using 2>&1.
# That text must never be sent to ConvertFrom-Json.
function Invoke-JsonTool([string]$exe,[string]$arguments,[string]$description) {
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) {
        throw "$description executable does not exist: $exe"
    }
    $start = New-Object System.Diagnostics.ProcessStartInfo
    $start.FileName = $exe
    $start.Arguments = $arguments
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $start
    try {
        if (-not $proc.Start()) { throw "$description could not start: $exe" }
        $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
        $stderrTask = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit(120000)) {
            try { $proc.Kill() } catch {}
            throw "$description exceeded the 120-second inspection timeout."
        }
        [System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]@($stdoutTask,$stderrTask))
        $stdout = [string]$stdoutTask.Result
        $stderr = [string]$stderrTask.Result
        if ($proc.ExitCode -ne 0) {
            throw "$description failed (exit $($proc.ExitCode)): $stderr"
        }
        $json = $stdout.TrimStart([char]0xFEFF).Trim()
        if (-not $json.StartsWith('{')) {
            $preview = if ($json.Length -gt 350) { $json.Substring(0,350) } else { $json }
            throw "$description returned non-JSON stdout: $preview. stderr: $stderr"
        }
        try { return (ConvertFrom-Json -InputObject $json -ErrorAction Stop) }
        catch { throw "$description returned malformed JSON: $($_.Exception.Message). stderr: $stderr" }
    } finally { $proc.Dispose() }
}
function Probe([string]$path,[string]$ffprobe) {
    # Use -i to explicitly separate input filename from ffprobe options.
    $quotedPath = '"' + $path.Replace('"','\"') + '"'
    return (Invoke-JsonTool $ffprobe ("-v error -show_streams -show_chapters -of json -i $quotedPath") "ffprobe for $path")
}
function IdNumber($stream) {
    $id = [string]$stream.id
    if ($id -match '^0x([0-9A-Fa-f]+)$') { return [Convert]::ToInt32($matches[1],16) }
    if ($id -match '^\d+$') { return [int]$id }
    return 0
}
function CopyWithProgress([string]$source,[string]$dest) {
    Say "Copying source MP4 to protected working file (no changes to source)."
    $in = [System.IO.File]::OpenRead($source)
    $out = [System.IO.File]::Create($dest)
    $buf = New-Object byte[] (8MB)
    $copied = [long]0
    $last = [DateTime]::UtcNow
    try {
        while (($n=$in.Read($buf,0,$buf.Length)) -gt 0) {
            $out.Write($buf,0,$n); $copied += $n
            if (([DateTime]::UtcNow-$last).TotalMilliseconds -gt 500) {
                Progress 'Copy original MP4' ($copied / [double]$in.Length)
                $last=[DateTime]::UtcNow
            }
        }
    } finally { $in.Dispose(); $out.Dispose() }
    $seconds=[Math]::Max(1.0,$script:watch.Elapsed.TotalSeconds)
    $script:roughStepSeconds = [Math]::Max(30.0, [Math]::Min(600.0,($seconds * 2.0)))
    Say "Copy completed: $([Math]::Round($copied/1GB,3)) GiB"
    NextStep 'Copy original MP4'
}

try {
    Write-Host 'LOSSLESS MP4 REMUXER 3.2' -ForegroundColor Cyan
    Write-Host 'Preserves MP4 video, Dolby Vision and 3D metadata; takes selected audio tracks and chapters from MKV. For 23.976 / 24.000 mismatches, MKVToolNix first applies timestamp stretch to MKV audio and chapters without re-encoding. Output (remuxed) MP4 should play fine in Zidoo, Dune, and Amlogic-based media players, and on mini-PC hardware running LibreELEC.'
    Write-Host ''
    if($InputMP4 -and $InputMKV -and $MP4BoxExe -and $FFmpegExe -and $FFprobeExe -and $MKVMergeExe) {
        $dependencies=@{
            'MP4Box.exe'=$MP4BoxExe; 'ffmpeg.exe'=$FFmpegExe;
            'ffprobe.exe'=$FFprobeExe; 'mkvmerge.exe'=$MKVMergeExe
        }
        foreach($path in $dependencies.Values){
            if(-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Required executable not found: $path" }
        }
    } else {
        $dependencies=Check-Dependencies
        if ($null -eq $dependencies) { return }
    }
    $mp4box=$dependencies['MP4Box.exe']
    $ffmpeg=$dependencies['ffmpeg.exe']
    $ffprobe=$dependencies['ffprobe.exe']
    $mkvmerge=$dependencies['mkvmerge.exe']
    Write-Host 'STEP 1 of 3: Choose the ORIGINAL MP4 movie.' -ForegroundColor Cyan
    $sourceMP4=if($InputMP4){$InputMP4}else{Pick 'Step 1: Select original Dolby Vision 3D MP4' 'MP4 files (*.mp4)|*.mp4'}
    Write-Host 'STEP 2 of 3: Choose the MKV with audio tracks and chapters.' -ForegroundColor Cyan
    $audio=if($InputMKV){$InputMKV}else{Pick 'Step 2: Select Blu-ray MKV containing TrueHD audio and chapters' 'Matroska files (*.mkv)|*.mkv'}
    $audioIsMkv=$true
    $chapterMkv=$audio
    $chapterXml=$null
    Write-Host 'Checking MKV audio, chapters and source frame rate...' -ForegroundColor Cyan
    $mkProbe=Probe $audio $ffprobe
    $mkvAudioStreams=@($mkProbe.streams | Where-Object {$_.codec_type -eq 'audio'})
    if($mkvAudioStreams.Count -lt 1){throw 'MKV contains no audio streams.'}
    if(@($mkProbe.chapters | Where-Object {$_ -ne $null}).Count -eq 0){throw 'Selected MKV has no embedded chapters.'}
    Write-Host 'MKV audio tracks:'
    foreach($aStream in $mkvAudioStreams){
      Write-Host ("  Index {0}: {1}; {2} channels; {3}" -f $aStream.index,$aStream.codec_name,$aStream.channels,$aStream.tags.language)
    }
    $chosenIndices=@()
    if(-not [string]::IsNullOrWhiteSpace($KeepMKVAudioIndices)){
        foreach($part in $KeepMKVAudioIndices.Split(',')){
          $n=0
          if(-not [int]::TryParse($part.Trim(),[ref]$n)){throw "Invalid MKV audio index: $part"}
          $chosenIndices+= $n
        }
    }elseif($TrueHDIndex -ge 0){$chosenIndices=@($TrueHDIndex)}
    else{
        $preferred=@($mkvAudioStreams | Where-Object {$_.codec_name -eq 'truehd'})
        $chosenIndices=@([int]$(if($preferred.Count){$preferred[0].index}else{$mkvAudioStreams[0].index}))
    }
    $chosenIndices=@($chosenIndices | Sort-Object -Unique)
    if($chosenIndices.Count -eq 0){throw 'At least one MKV audio track must be selected.'}
    $selectedMkvStreams=@($mkvAudioStreams | Where-Object {$chosenIndices -contains [int]$_.index})
    if($selectedMkvStreams.Count -ne $chosenIndices.Count){throw 'Selected MKV audio index does not exist.'}
    # Copy-only MP4 muxing: reject unsupported codecs before modifying source working files.
    $supportedCodecs=@('truehd','eac3','ac3','aac','mp3','dts','alac')
    foreach($selectedStream in $selectedMkvStreams){
      if($supportedCodecs -notcontains [string]$selectedStream.codec_name){
        throw "MKV track $($selectedStream.index) uses $($selectedStream.codec_name); this codec is not approved for stream-copy packaging into MP4. Deselect it (no transcoding performed)."
      }
    }
    $preferredSelected=@($selectedMkvStreams | Where-Object {$_.codec_name -eq 'truehd'})
    $primaryStream=if($preferredSelected.Count){$preferredSelected[0]}else{$selectedMkvStreams[0]}
    $selectedAudioIndex=[int]$primaryStream.index
    Say "Chosen MKV audio indices: $($chosenIndices -join ', '); synchronization reference: $selectedAudioIndex"
    $probe=Probe $sourceMP4 $ffprobe
    $mp4Videos=@($probe.streams | Where-Object {$_.codec_type -eq 'video'})
    $mkvVideos=@($mkProbe.streams | Where-Object {$_.codec_type -eq 'video'})
    if($mp4Videos.Count -lt 1 -or $mkvVideos.Count -lt 1){throw 'Both MP4 and MKV must include a video stream for frame-rate comparison.'}
    # Some MV-HEVC MP4s have an invalid avg_frame_rate (e.g. 2/1)
    # while their nominal frame rate is correctly reported as 24/1.
    # Use a sane average when available; otherwise use nominal, with a
    # conspicuous warning. Do NOT treat an unsound average as actual FPS.
    function RateLabel([string]$fraction) {
        if($fraction -notmatch '^(\d+)/(\d+)$'){return $null}
        $den=[double]$matches[2]
        if($den -le 0){return $null}
        $v=[double]$matches[1]/$den
        if([math]::Abs($v-24.0) -lt 0.0001){return '24.000'}
        if([math]::Abs($v-(24000.0/1001.0)) -lt 0.0001){return '23.976'}
        if([math]::Abs($v-(48000.0/1001.0)) -lt 0.0001){return '47.952'}
        if([math]::Abs($v-48.0) -lt 0.0001){return '48.000'}
        return $null
    }
    function RateOf($stream,[string]$label) {
        $avg=[string]$stream.avg_frame_rate
        $nominal=[string]$stream.r_frame_rate
        $avgLabel=RateLabel $avg
        $nominalLabel=RateLabel $nominal
        if($avgLabel -and $nominalLabel -and $avgLabel -ne $nominalLabel){
            throw "$label frame rates conflict (average=$avg; nominal=$nominal). Check source with MediaInfo before remuxing."
        }
        if($avgLabel){
            if(-not $nominalLabel){Write-Host "NOTE: $label nominal FPS=$nominal differs from valid average=$avg. Using average=$avgLabel." -ForegroundColor Yellow}
            return $avgLabel
        }
        if($nominalLabel){
            Write-Host "NOTE: $label ffprobe avg_frame_rate=$avg is invalid/unsupported while r_frame_rate=$nominal is $nominalLabel. Using $nominalLabel; verify with MediaInfo." -ForegroundColor Yellow
            return $nominalLabel
        }
        throw "$label frame rate is ambiguous: avg_frame_rate=$avg, r_frame_rate=$nominal. Refusing to guess."
    }
    $mp4Rates=@($mp4Videos | ForEach-Object { RateOf $_ 'MP4' } | Select-Object -Unique)
    if($mp4Rates.Count -ne 1){throw 'Original MP4 video streams do not share one consistent frame rate.'}
    $mp4Rate=([string]$mp4Rates[0]).Trim()
    $mkvRate=RateOf $mkvVideos[0] 'MKV'
    Write-Host ''
    Write-Host "MP4 video FPS: $mp4Rate" -ForegroundColor Green
    Write-Host "MKV video FPS: $mkvRate" -ForegroundColor Green
    # Exact 2x pairs (47.952/23.976 or 48/24) require no stretch.
    # 48/23.976 differs by 0.1% and follows the standard 24/23.976 stretch path.
    # Sync analysis still runs and may apply an independently measured constant audio offset.
    $doubleRatePair=($mp4Rate -eq '47.952' -and $mkvRate -eq '23.976') -or ($mp4Rate -eq '48.000' -and $mkvRate -eq '24.000')
    $adjustRate=($mp4Rate -ne $mkvRate) -and (-not $doubleRatePair)
    $stretch='1/1'
    if($mkvRate -eq '23.976' -and $mp4Rate -in @('24.000','48.000')){$stretch='1000/1001'}
    elseif($mkvRate -eq '24.000' -and $mp4Rate -eq '23.976'){$stretch='1001/1000'}
    $mp4Duration=[double]$mp4Videos[0].duration
    $mkvDuration=[double]$mkvVideos[0].duration
    if($mp4Duration -gt 0 -and $mkvDuration -gt 0){
        $expectedDuration=if($mp4Rate -in @('24.000','48.000') -and $mkvRate -eq '23.976'){$mp4Duration*1001/1000}elseif($mp4Rate -eq '23.976' -and $mkvRate -eq '24.000'){$mp4Duration*1000/1001}else{$mp4Duration}
        if([Math]::Abs($expectedDuration-$mkvDuration) -gt 3){
            Write-Host ("WARNING: Movie durations do not align after frame-rate adjustment: MP4 expected {0:N2}s; MKV {1:N2}s." -f $expectedDuration,$mkvDuration) -ForegroundColor Yellow
            Write-Host 'Different edits, studio logos or scene cuts can still cause drifting synchronization.' -ForegroundColor Yellow
        }
    }
    if($adjustRate){
        if($stretch -eq '1/1'){throw "Unsupported frame-rate pair: MP4=$mp4Rate MKV=$mkvRate"}
        Write-Host 'FRAME-RATE MISMATCH DETECTED' -ForegroundColor Yellow
        Write-Host "MP4 video: $mp4Rate FPS; MKV video: $mkvRate FPS."
        Write-Host "MKVToolNix Stretch by: $stretch (audio and chapters)"
        Write-Host 'Original MP4 video timing remains untouched.'
        Write-Host 'This is packet timestamp stretching, not audio sample/bitstream retiming; playback synchronization must be tested.' -ForegroundColor Yellow
    }elseif($doubleRatePair){
        Write-Host "2x FRAME-RATE RELATIONSHIP DETECTED: MP4 $mp4Rate FPS / MKV $mkvRate FPS." -ForegroundColor Green
        Write-Host 'No MKV audio or chapter timestamp stretching. Automatic sync analysis will estimate and correct a reliable constant offset.' -ForegroundColor Green
        Write-Host 'Note: An exact 2x reported rate does not prove the two edits align; durations and decoded audio are checked separately.' -ForegroundColor Yellow
    }else{
        Write-Host 'Frame rates match; no timestamp stretching needed.' -ForegroundColor Green
    }
    Write-Host ''
    $dir=[System.IO.Path]::GetDirectoryName($sourceMP4)
    $stem=[System.IO.Path]::GetFileNameWithoutExtension($sourceMP4)
    $final=Join-Path $dir ($stem+'.Lossless.Remuxed.mp4')
    if (Test-Path -LiteralPath $final) { throw "Output exists; it will not be overwritten: $final" }
    $script:log=Join-Path $dir ($stem+'.Lossless.Remuxer.log')
    # Existing log is overwritten; original media is never overwritten.
    [System.IO.File]::WriteAllText($script:log, "Lossless MP4 Remuxer 3.2`r`n",[System.Text.UTF8Encoding]::new($false))
    Say "Original MP4: $sourceMP4"
    Say "Replacement audio source: $audio"
    if ($audioIsMkv) { Say "MKV TrueHD stream index: $selectedAudioIndex" }
    Say "Chapter source (MKV): $chapterMkv"
    Say "Output MP4: $final"
    Say "MP4Box: $mp4box"
    Say "FFmpeg: $ffmpeg"
    Say "MKVToolNix: $mkvmerge"
    $info=Mp4Info $sourceMP4 $mp4box
    $tracks=@(Tracks $info)
    Say "Original MP4 has $($tracks.Count) recognized tracks."
    $video=@($tracks | Where-Object {$_.Type -match '^vide:'})
    $audioTracks=@($tracks | Where-Object {$_.Type -match '^soun:'})
    $subs=@($tracks | Where-Object {$_.Type -match '^(text:|sbtl:|subt:|clcp:|subp:|wvtt:|stpp:)'})
    $metadata=@($tracks | Where-Object {$_.Type -match '^meta:'})
    if ($video.Count -lt 1 -or $audioTracks.Count -lt 1) { throw 'Expected video and original audio tracks were not found.' }
    foreach($t in $tracks) { Say "Track $($t.Id): $($t.Type)" }
    Say "Video FPS: MP4 $mp4Rate; MKV $mkvRate; audio/chapter stretch $stretch"
    # Explicit original MP4 track retention from GUI; no forced-subtitle autodetection.
    function ParseRequestedIds([string]$raw,[string]$kind) {
        if([string]::IsNullOrWhiteSpace($raw)){ return @() }
        $ids=@()
        foreach($part in ($raw -split ',')) {
            $n=0
            if(-not [int]::TryParse($part.Trim(),[ref]$n) -or $n -le 0){throw "Invalid $kind track ID: $part"}
            $ids+= $n
        }
        return @($ids | Sort-Object -Unique)
    }
    $keepAudio=@(ParseRequestedIds $KeepMP4AudioIds 'audio')
    $keepSubtitle=@(ParseRequestedIds $KeepMP4SubtitleIds 'subtitle')
    $audioAvailable=@($audioTracks | ForEach-Object {[int]$_.Id})
    $subtitleAvailable=@($subs | ForEach-Object {[int]$_.Id})
    foreach($id in $keepAudio){if($audioAvailable -notcontains $id){throw "Selected audio track $id is not an original MP4 audio track."}}
    foreach($id in $keepSubtitle){if($subtitleAvailable -notcontains $id){throw "Selected subtitle track $id is not an original MP4 subtitle track."}}
    Say "Keep original MP4 audio IDs: $($keepAudio -join ', ')"
    Say "Keep original MP4 subtitle IDs: $($keepSubtitle -join ', ')"
    $removeIds=@($audioTracks | Where-Object {$keepAudio -notcontains $_.Id} | ForEach-Object {$_.Id}) + @($subs | Where-Object {$keepSubtitle -notcontains $_.Id} | ForEach-Object {$_.Id})
    $removeIds=@($removeIds | Sort-Object -Unique)
    if (@($removeIds | Where-Object {$_ -le 0 -or $_ -in @($video | ForEach-Object {$_.Id}) -or $_ -in @($metadata | ForEach-Object {$_.Id})}).Count -gt 0) { throw 'Unsafe track removal detected. Stopping.' }
    Say "Remove IDs: $($removeIds -join ', ')"
    Say "Preserve video IDs: $($video.Id -join ', '); metadata IDs: $($metadata.Id -join ', ')"
    $retimeTrackIds=@($video | ForEach-Object {$_.Id}) + @($metadata | ForEach-Object {$_.Id}) + @($subs | Where-Object {$keepSubtitle -contains $_.Id} | ForEach-Object {$_.Id})
    $retimeTrackIds=@($retimeTrackIds | Sort-Object -Unique)
    # Fail early when temporary media cannot plausibly fit on the source drive.
    # The working source copy, intermediate MKV (if needed), and TrueHD MP4 can be large.
    $sourceBytes=[long](Get-Item -LiteralPath $sourceMP4).Length
    $audioBytes=[long](Get-Item -LiteralPath $audio).Length
    $requiredBytes=$sourceBytes + [long]($audioBytes * $(if($adjustRate){1.2}else{0.65})) + 2GB
    try {
        $driveRoot=[IO.Path]::GetPathRoot($dir)
        $drive=[IO.DriveInfo]::new($driveRoot)
        if($drive.IsReady -and $drive.AvailableFreeSpace -lt $requiredBytes) {
            throw ('Insufficient free disk space for working files. Estimated needed: {0:N1} GB; available: {1:N1} GB. Use a drive with more space.' -f ($requiredBytes/1GB),($drive.AvailableFreeSpace/1GB))
        }
        Say ('Free-space preflight: approx {0:N1} GB required; {1:N1} GB available.' -f ($requiredBytes/1GB),($drive.AvailableFreeSpace/1GB))
    } catch [System.IO.IOException] {
        Say 'WARNING: Could not determine drive free space; continuing.'
    }
    $script:tempDir=Join-Path $dir ('.lossless_mp4_work_'+[Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $script:tempDir | Out-Null
    $work=Join-Path $script:tempDir 'working.mp4'
        $preparedAudio=$audio
    $adjustedMkv=Join-Path $script:tempDir 'audio_chapters_adjusted.mkv'
    $chapTxt=Join-Path $script:tempDir 'chapters.txt'
    # mkvmerge track IDs are distinct from FFprobe stream indices: map by audio-track order.
    $mkvQuoted = '"' + $audio.Replace('"','\"') + '"'
    $mkvIdentity = Invoke-JsonTool $mkvmerge ("-J $mkvQuoted") "mkvmerge identification for $audio"
    $mkvAudioIdentity=@($mkvIdentity.tracks | Where-Object {$_.type -eq 'audio'})
    if($mkvAudioIdentity.Count -ne $mkvAudioStreams.Count){throw 'FFprobe/mkvmerge audio stream count mismatch; cannot safely identify tracks.'}
    $selectedMappings=@()
    for($ti=0;$ti -lt $mkvAudioStreams.Count;$ti++){
      if($chosenIndices -contains [int]$mkvAudioStreams[$ti].index){
        $selectedMappings+= [pscustomobject]@{OriginalIndex=[int]$mkvAudioStreams[$ti].index;MkvId=[int]$mkvAudioIdentity[$ti].id;Codec=[string]$mkvAudioStreams[$ti].codec_name}
      }
    }
    Say ('Selected MKV audio track mapping: '+(($selectedMappings | ForEach-Object {"FFprobe $($_.OriginalIndex) -> mkvmerge $($_.MkvId) [$($_.Codec)]"}) -join '; '))
    $chapterCount=@($mkProbe.chapters | Where-Object {$_ -ne $null}).Count
    $audSize=(Get-Item -LiteralPath $audio).Length
    if ($audSize -lt 1024) { throw 'The MKV audio source file is unusually small or empty.' }
    Write-Host ''
    Write-Host 'STEP 3 of 3: Review planned operations.' -ForegroundColor Cyan
    Write-Host 'PLAN:' -ForegroundColor Yellow
    $plan=New-Object 'System.Collections.Generic.List[string]'
    $plan.Add('Preserve original MP4 video, Dolby Vision and 3D metadata')
    $plan.Add('Keep selected original MP4 audio: '+($(if($keepAudio.Count){$keepAudio -join ', '}else{'none'})))
    $plan.Add('Keep selected original MP4 subtitles: '+($(if($keepSubtitle.Count){$keepSubtitle -join ', '}else{'none'})))
    $plan.Add('Keep original MP4 video frame rate: '+$mp4Rate+' FPS')
    if($adjustRate){$plan.Add('Create intermediate MKV with audio and chapter stretch '+$stretch)}
    elseif($doubleRatePair){$plan.Add('Exact 2x frame-rate relation: use original MKV audio and chapter timestamps; auto-correct confidently measured audio delay') }
    else{$plan.Add('Use original MKV audio and chapter timestamps (frame rates match)')}
    $plan.Add('Replace original chapters with '+$chapterCount+' MKV chapters')
    $plan.Add('Compare original MP4 audio with primary selected MKV track; apply one confidently detected offset to all MKV audio tracks')
    $plan.Add('Package each chosen MKV audio stream directly into a temporary MP4')
    $plan.Add('Import all chosen MKV audio tracks without re-encoding')
    $plan.Add('Verify resulting media tracks and chapter count; save: '+$final)
    for($i=0;$i -lt $plan.Count;$i++){ Write-Host ('  '+($i+1)+'. '+$plan[$i]) }
    Write-Host ''
    $response=if($Confirmed){'y'}else{Read-Host 'Proceed with remux? [y/N]'}
    if ($response -notmatch '^(?i:y|yes)$') { Say 'User cancelled; original media unchanged.'; return }
    $script:watch.Start()
    $script:steps= 4 + (2 * $selectedMappings.Count) + [int]$adjustRate
    $script:step=0
    if($adjustRate){
        $mkvIDs=($selectedMappings | ForEach-Object {[string]$_.MkvId}) -join ','
        $adjArgs=@('-o',$adjustedMkv,'--no-video','--no-subtitles','--no-attachments','--no-buttons','--audio-tracks',$mkvIDs)
        foreach($mapping in $selectedMappings){$adjArgs+=@('--sync',("{0}:0,{1}" -f $mapping.MkvId,$stretch))}
        $adjArgs+=@('--chapter-sync',"0,$stretch",$audio)
        Execute $mkvmerge $adjArgs 'Stretch selected MKV audio tracks and chapters'
        $preparedAudio=$adjustedMkv
        $checkProbe=Probe $preparedAudio $ffprobe
        $preparedAudioStreams=@($checkProbe.streams | Where-Object {$_.codec_type -eq 'audio'})
        if($preparedAudioStreams.Count -ne $selectedMappings.Count){throw 'Intermediate MKV selected audio track count differs from requested tracks.'}
        for($i=0;$i -lt $selectedMappings.Count;$i++){
          if([string]$preparedAudioStreams[$i].codec_name -ne [string]$selectedMappings[$i].Codec){throw "Intermediate MKV audio order/codec mismatch at position $i."}
        }
        $origCh=@($mkProbe.chapters | Where-Object {$_ -ne $null})
        $newCh=@($checkProbe.chapters | Where-Object {$_ -ne $null})
        if($origCh.Count -ne $newCh.Count){throw 'Intermediate MKV chapter count differs from source.'}
        $parts=$stretch.Split('/'); $scale=[double]$parts[0]/[double]$parts[1]
        for($ci=0;$ci -lt $origCh.Count;$ci++){
            $expected=[double]$origCh[$ci].start_time*$scale
            $got=[double]$newCh[$ci].start_time
            if([math]::Abs($expected-$got) -gt 0.035){throw "Chapter $($ci+1) timestamp mismatch after stretch: expected $expected, got $got"}
        }
        Say "Verified $($newCh.Count) chapter timestamps after stretch."
    }
    # Audio match reference: use MP4 audio in the same language as replacement if available.
    # Decode-only analysis leaves the output TrueHD bitstream unchanged.
    $primaryPosition=0
    for($i=0;$i -lt $selectedMappings.Count;$i++){if($selectedMappings[$i].OriginalIndex -eq $selectedAudioIndex){$primaryPosition=$i;break}}
    $preparedIndex=if($adjustRate){[int]$preparedAudioStreams[$primaryPosition].index}else{$selectedAudioIndex}
    $referenceAudio=@($probe.streams | Where-Object {$_.codec_type -eq 'audio'})
    $replacementLanguage=[string](@($mkProbe.streams | Where-Object {$_.index -eq $selectedAudioIndex})[0].tags.language)
    $sameLanguage=@($referenceAudio | Where-Object {$_.tags.language -eq $replacementLanguage})
    $reference=if($sameLanguage.Count){$sameLanguage[0]}elseif($referenceAudio.Count){$referenceAudio[0]}else{$null}
    $script:autoDelayMs=0
    $script:syncReportPath=Join-Path $dir ($stem+'.Lossless.SyncReport.json')
    $script:syncStatus='INCONCLUSIVE'
    if($reference){
        Say "Audio sync reference: original MP4 stream $($reference.index) ($($reference.tags.language)); candidate MKV stream $preparedIndex."
        $preparedProbe=if($adjustRate){$checkProbe}else{$mkProbe}
        $duration=[double]$mp4Videos[0].duration
        if($duration -le 0){$duration=[double]$probe.format.duration}
        $videoOrigin=[double]$mp4Videos[0].start_time
        $sourceOrigin=[double]$probe.format.start_time
        $candidateOrigin=[double]$preparedProbe.format.start_time
        Say 'Estimating sync offset from five short decoded-audio comparisons (no output audio re-encoding)...'
        $syncReport=Test-AudioAlignment $sourceMP4 ([int]$reference.index) $preparedAudio $preparedIndex $videoOrigin $duration $ffmpeg $script:syncReportPath $sourceOrigin $candidateOrigin
        $confident=@($syncReport.Samples | Where-Object {$_.Confident -and $null -ne $_.DelayMs})
        if($confident.Count -ge 3){
            $ordered=@($confident | ForEach-Object {[double]$_.DelayMs} | Sort-Object)
            $spread=$ordered[-1]-$ordered[0]
            if($spread -le 60){
                $med=$ordered[[int][math]::Floor($ordered.Count/2)]
                if($ordered.Count % 2 -eq 0){$med=($ordered[$ordered.Count/2-1]+$ordered[$ordered.Count/2])/2}
                # Positive matched offset means candidate audio is late. Correct in opposite direction.
                $script:autoDelayMs=[int][math]::Round(-$med)
                $script:syncStatus='ESTIMATED'
                Say "Detected consistent MKV audio offset: $med ms (candidate late if positive); applying $($script:autoDelayMs) ms correction."
            } else {Say "WARNING: Confident sync offsets vary by $spread ms; likely drift or different edits. No auto-delay applied."}
        } else {Say 'WARNING: Audio matching inconclusive (different mix or insufficient matching content). No auto-delay applied.'}
    } else {Say 'WARNING: Original MP4 has no audio reference; auto synchronization unavailable.'}

    $chapterCount=ParseMkvChapters $preparedAudio $chapTxt $ffprobe
    Say "Parsed $chapterCount embedded chapter starts from MKV."
    CopyWithProgress $sourceMP4 $work
    $removeArgs = New-Object 'System.Collections.Generic.List[string]'
    foreach($id in $removeIds) { $removeArgs.Add('-rem'); $removeArgs.Add([string]$id) }
    $removeArgs.Add($work)
    if ($removeIds.Count -gt 0) { Execute $mp4box ($removeArgs.ToArray()) ("Remove original tracks: " + ($removeIds -join ', ')) }
    else { Say 'No tracks need removal.'; NextStep 'Track-removal check' }
    Execute $mp4box @('-chap',$chapTxt,$work) "Install $chapterCount replacement chapters"
    # Stream-copy every selected MKV audio track. A single offset is applied uniformly.
    $preparedStreams=if($adjustRate){@($checkProbe.streams | Where-Object {$_.codec_type -eq 'audio'})}else{$selectedMkvStreams}
    $importedAudioTrackIds=@()
    $importedCodecs=@()
    for($i=0;$i -lt $selectedMappings.Count;$i++){
      $originalSelection=$selectedMappings[$i]
      $preparedStream=$preparedStreams[$i]
      $streamIndex=[int]$preparedStream.index
      $tempAudioFile=Join-Path $script:tempDir ("selected_audio_{0}.mp4" -f $i)
      $offsetArgs=@()
      if($script:autoDelayMs -ne 0){
        $seconds=([double]$script:autoDelayMs/1000.0).ToString('0.000000',[Globalization.CultureInfo]::InvariantCulture)
        $offsetArgs=@('-itsoffset',$seconds)
      }
      $packArgs=@('-hide_banner','-nostdin','-y')+$offsetArgs+@('-copyts','-avoid_negative_ts','disabled','-i',$preparedAudio,'-map',("0:$streamIndex"),'-vn','-sn','-dn','-map_metadata','-1','-map_chapters','-1','-c:a','copy','-strict','-2',$tempAudioFile)
      Say "Packaging MKV audio $($originalSelection.OriginalIndex) ($($originalSelection.Codec)) with uniform offset $($script:autoDelayMs) ms."
      Execute $ffmpeg $packArgs ("Package MKV audio track $($originalSelection.OriginalIndex)")
      if(-not (Test-Path -LiteralPath $tempAudioFile) -or (Get-Item -LiteralPath $tempAudioFile).Length -lt 1024){throw "Temporary audio MP4 for stream $streamIndex is missing/empty."}
      $packProbe=Probe $tempAudioFile $ffprobe
      $packStreams=@($packProbe.streams | Where-Object {$_.codec_type -eq 'audio'})
      if($packStreams.Count -ne 1 -or [string]$packStreams[0].codec_name -ne [string]$originalSelection.Codec){throw "Audio codec changed during stream copy for MKV stream $($originalSelection.OriginalIndex)."}
      if($adjustRate){
        $expectedDur=[double]$preparedStream.duration
        $realDur=[double]$packStreams[0].duration
        if($expectedDur -gt 0 -and $realDur -gt 0 -and [Math]::Abs($expectedDur-$realDur) -gt 0.4){throw "MKV-to-MP4 packaging did not preserve the adjusted duration of audio $streamIndex."}
      }
      $audioInfo=Mp4Info $tempAudioFile $mp4box
      $audioList=@(Tracks $audioInfo | Where-Object {$_.Type -match '^soun:'})
      if($audioList.Count -ne 1){throw "Temporary MP4 for stream $streamIndex must contain exactly one audio track."}
      $importedCodecs+= [string]$originalSelection.Codec
      $importedAudioTrackIds+= [int]$audioList[0].Id
      Execute $mp4box @('-add',($tempAudioFile+'#trackID='+$audioList[0].Id),$work) ("Import MKV audio track $($originalSelection.OriginalIndex)")
    }
    Say 'Verifying finished tracks and chapter count...'
    $finalInfo=Mp4Info $work $mp4box
    $finalTracks=@(Tracks $finalInfo)
    $finalProbe=Probe $work $ffprobe
    $finalVideo=@($finalTracks | Where-Object {$_.Type -match '^vide:'})
    $finalAudio=@($finalProbe.streams | Where-Object {$_.codec_type -eq 'audio'})
    $finalSubs=@($finalTracks | Where-Object {$_.Type -match '^(text:|sbtl:|subt:|clcp:|subp:|wvtt:|stpp:)'})
    if ($finalVideo.Count -ne $video.Count) { throw 'Video track count changed. Output not delivered.' }
    if($finalAudio.Count -ne ($keepAudio.Count+$selectedMappings.Count)){throw "Final audio track count mismatch: expected $($keepAudio.Count+$selectedMappings.Count), got $($finalAudio.Count)."}
    $expectedCodecs=@()
    foreach($selectedMP4Track in $keepAudio){
      $srcTrack=@($probe.streams | Where-Object {$_.codec_type -eq 'audio' -and (IdNumber $_) -eq $selectedMP4Track})
      if($srcTrack.Count -ne 1){throw "Cannot validate original audio codec for MP4 track $selectedMP4Track."}
      $expectedCodecs+= [string]$srcTrack[0].codec_name
    }
    $expectedCodecs+=@($importedCodecs)
    $observed=@($finalAudio | ForEach-Object {[string]$_.codec_name} | Sort-Object)
    $expected=@($expectedCodecs | Sort-Object)
    if(($expected -join ',') -ne ($observed -join ',')){throw "Final audio codec verification failed. Expected $($expected -join ','); observed $($observed -join ',')."}
    if ($finalSubs.Count -ne $keepSubtitle.Count) { throw 'Subtitle count verification failed. Output not delivered.' }
    if (@($finalTracks | Where-Object {$_.Type -match '^meta:'}).Count -ne $metadata.Count) { throw 'Metadata track count changed. Output not delivered.' }
    $actualChapterCount=@($finalProbe.chapters | Where-Object {$_ -ne $null}).Count
    if ($actualChapterCount -ne $chapterCount) { throw "Chapter verification failed: expected $chapterCount, found $actualChapterCount." }
    Say "Verified $($finalVideo.Count) video, $($finalAudio.Count) audio, $($finalSubs.Count) subtitle, $($metadata.Count) metadata, $chapterCount chapters."
    # Check that the timing correction actually survived packaging and MP4Box import.
    if($reference -and $script:syncStatus -eq 'ESTIMATED'){
        $verificationPath=Join-Path $dir ($stem+'.Lossless.SyncVerification.json')
        $finalAudioStream=[int]$finalAudio[$keepAudio.Count+$primaryPosition].index
        Say 'Checking final output audio alignment after timestamp adjustment...'
        $verified=Test-AudioAlignment $sourceMP4 ([int]$reference.index) $work $finalAudioStream $videoOrigin $duration $ffmpeg $verificationPath $sourceOrigin ([double]$finalProbe.format.start_time)
        if($verified.Status -eq 'MISMATCH'){throw "Final audio is still misaligned or drifting; not publishing output. See $verificationPath"}
        if($verified.Status -eq 'INCONCLUSIVE'){Say 'WARNING: Final alignment could not be verified; different mixes may prevent comparison.'}
        if($verified.Status -eq 'MATCH'){Say 'Final sampled audio alignment verified within tolerance.'}
    }
    $script:step++
    Progress 'Verification complete' 1
    # No overwrite. Move into source folder only after validation.
    if (-not (Test-Path -LiteralPath $work) -or (Get-Item -LiteralPath $work).Length -lt 1MB) { throw 'Working MP4 missing or empty; cannot publish.' }
    [System.IO.File]::Move($work,$final)
    $script:success=$true
    $script:watch.Stop()
    Write-Progress -Activity 'Lossless MP4 Remuxer 3.2' -Completed
    Say "SUCCESS! Output: $final"
    Say "Total elapsed: $(DurationText $script:watch.Elapsed.TotalSeconds)"
    Say 'Verify video, 3D/DV metadata, chosen audio codecs and timing, subtitles, and chapters on your player.'
} catch {
    Write-Progress -Activity 'Lossless MP4 Remuxer 3.2' -Completed
    Say "ERROR: $($_.Exception.Message)"
    Say "At: $($_.ScriptStackTrace)"
    exit 1
} finally {
    if ($script:tempDir -and (Test-Path -LiteralPath $script:tempDir)) {
        if ($script:success) {
            try { Remove-Item -LiteralPath $script:tempDir -Recurse -Force -ErrorAction Stop; Say 'Temporary working files removed.' }
            catch { Say "WARNING: Could not remove temporary files in $script:tempDir" }
        } else {
            Say "FAILED OR CANCELLED: Temporary files retained for inspection at $script:tempDir"
            Say 'These files may be very large. Delete the work folder manually after inspection.'
        }
    }
}
