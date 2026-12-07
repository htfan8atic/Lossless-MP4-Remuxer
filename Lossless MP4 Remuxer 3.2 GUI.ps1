#Requires -Version 5.1
# Windows Forms front end for the preserved v2.0 PowerShell remux engine.
# GUI fixes: strongly-typed Point coordinates and avoid PowerShell automatic $input variable in Browse event closures.
# Windows PowerShell 5.1, STA. Does not require administrator rights.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
$base=$PSScriptRoot
$engine=Join-Path $base 'Lossless MP4 Remuxer 3.2 Engine.ps1'
$settingsDir=Join-Path $env:APPDATA 'LosslessMP4Remuxer'
$configFile=Join-Path $settingsDir 'paths.json'
$script:process=$null
$script:consoleLog=$null
$script:logOffset=0L
$script:busy=$false
$script:lastExit=$null
$script:audioChoices=@()
$script:subtitleChoices=@()
$script:mkvAudioChoices=@()
$script:keptMkvAudio=@()
$script:lastAnalyzedMKV=''
$script:keptAudio=@()
$script:keptSubs=@()
$script:lastAnalyzedMP4=''
$script:analysisCount=0
$script:operation=''
$script:operationWatch=[Diagnostics.Stopwatch]::New()
$script:worker=Join-Path $base 'Source Analysis Worker.ps1'
$script:analysisResult=''
$script:analysisStage=''
$script:analysisStageNumber=0
$script:progressPercent=0
$script:progressEta='Calculating...'
$script:progressStage=''
$script:logBuffer=''
$script:displayedLogLimit=180000
$script:monitorErrorShown=$false
$script:browseButtons=@()


function GuessExe([string]$name) {
    $cmd=Get-Command $name -ErrorAction SilentlyContinue
    if($cmd -and (Test-Path -LiteralPath $cmd.Source -PathType Leaf)){return $cmd.Source}
    $dirs=@($base, 'C:\Program Files\GPAC','C:\Program Files\MKVToolNix','C:\ffmpeg\bin','C:\Tools\FFmpeg\bin','C:\Tools\GPAC','C:\Tools\MKVToolNix','C:\Program Files (x86)\GPAC','C:\Program Files (x86)\MKVToolNix',"$env:USERPROFILE\scoop\shims", "$env:LOCALAPPDATA\Microsoft\WinGet\Links")
    foreach($dir in $dirs){$path=Join-Path $dir $name; if(Test-Path -LiteralPath $path -PathType Leaf){return $path}}
    return ''
}
function ChoiceFile([string]$title,[string]$filter) {
    $dlg=New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Title=$title; $dlg.Filter=$filter; $dlg.CheckFileExists=$true
    if($dlg.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::OK){return $dlg.FileName}
    return $null
}
function SavedPaths {
    if(Test-Path -LiteralPath $configFile){
        try {return (Get-Content -LiteralPath $configFile -Raw | ConvertFrom-Json)}catch{}
    }
    return $null
}
function SavePaths {
    if(-not (Test-Path $settingsDir)){New-Item -Path $settingsDir -ItemType Directory -Force | Out-Null}
    @{mp4box=$mp4box.Text;ffmpeg=$ffmpeg.Text;mkvmerge=$mkvmerge.Text} | ConvertTo-Json | Set-Content -LiteralPath $configFile -Encoding UTF8
}
function Q([string]$s){return '"'+$s.Replace('"','\"')+'"'}
function WriteLog([string]$value){
    if([string]::IsNullOrEmpty($value)){return}
    # Keep large FFmpeg/MP4Box outputs from locking the Windows Forms UI.
    if($value.Length -gt 25000){$value=$value.Substring(0,25000)+"`r`n[Further output in the saved activity log]`r`n"}
    if($log.TextLength + $value.Length -gt $script:displayedLogLimit){
        $keep=[math]::Min($log.TextLength,100000)
        $log.Text='[Earlier messages omitted from GUI; see log file]'+"`r`n"+$log.Text.Substring($log.TextLength-$keep)
    }
    $log.AppendText($value)
    $log.SelectionStart=$log.TextLength
    $log.ScrollToCaret()
}
function ReadSharedFile([string]$path){
    if(-not $path -or -not [IO.File]::Exists($path)){return ''}
    $stream=$null;$reader=$null
    try {
        $stream=[System.IO.FileStream]::new($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
        $reader=[System.IO.StreamReader]::new($stream,[Text.Encoding]::UTF8,$true)
        return $reader.ReadToEnd()
    } finally {if($reader){$reader.Dispose()}elseif($stream){$stream.Dispose()}}
}
function ReadSharedTail([string]$path,[long]$offset,[int]$maxBytes=65536){
    if(-not $path -or -not [IO.File]::Exists($path)){return @{Value='';Offset=$offset}}
    $stream=$null
    try {
        $stream=[System.IO.FileStream]::new($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
        if($offset -gt $stream.Length){$offset=0L}
        $null=$stream.Seek($offset,[IO.SeekOrigin]::Begin)
        $n=[int][Math]::Min([long]$maxBytes,$stream.Length-$offset)
        if($n -le 0){return @{Value='';Offset=$offset}}
        $bytes=New-Object byte[] $n
        $read=$stream.Read($bytes,0,$n)
        return @{Value=([Text.Encoding]::UTF8.GetString($bytes,0,$read));Offset=($offset+$read)}
    } finally {if($stream){$stream.Dispose()}}
}
function CheckDeps {
    $problems=New-Object 'System.Collections.Generic.List[string]'
    foreach($pair in @(@($mp4box,'MP4Box.exe'),@($ffmpeg,'ffmpeg.exe'),@($mkvmerge,'mkvmerge.exe'))){
        $p=$pair[0].Text; $name=$pair[1]
        if(-not (Test-Path -LiteralPath $p -PathType Leaf) -or [IO.Path]::GetFileName($p) -ine $name){$problems.Add($name)}
    }
    $probePath=Join-Path ([IO.Path]::GetDirectoryName($ffmpeg.Text)) 'ffprobe.exe'
    if(-not (Test-Path -LiteralPath $probePath -PathType Leaf)){$problems.Add('ffprobe.exe (in same directory as ffmpeg.exe)')}
    if($problems.Count){return "Missing or invalid: $($problems -join ', ').`r`nPlease download and install the missing apps, then re-try Lossless MP4 Remuxer"}
    return ''
}
function FpsLabel($stream){
    foreach($property in @('avg_frame_rate','r_frame_rate')){
        $fraction=[string]$stream.$property
        if($fraction -match '^(\d+)/(\d+)$' -and [double]$Matches[2] -gt 0){
            $fps=[double]$Matches[1]/[double]$Matches[2]
            if([math]::Abs($fps-24.0) -lt 0.0001){return '24.000'}
            if([math]::Abs($fps-24000.0/1001.0) -lt 0.0001){return '23.976'}
        }
    }
    return 'Unknown'
}
function ProbeFile([string]$path,[string]$ffprobePath){
    $psi=New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName=$ffprobePath
    $psi.Arguments='-v error -show_streams -show_chapters -show_format -of json '+(Q $path)
    $psi.CreateNoWindow=$true; $psi.UseShellExecute=$false
    $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true
    $proc=[System.Diagnostics.Process]::Start($psi)
    $output=$proc.StandardOutput.ReadToEnd(); $err=$proc.StandardError.ReadToEnd()
    $proc.WaitForExit()
    if($proc.ExitCode -ne 0){throw "FFprobe failed on $(Split-Path $path -Leaf): $err"}
    return ($output | ConvertFrom-Json)
}
function ShowTrackPicker {
    if(-not $script:analyzed){
        [Windows.Forms.MessageBox]::Show('Analyze sources first.','Track selection')|Out-Null
        return
    }
    $dialog=New-Object Windows.Forms.Form
    $dialog.Text='Select original MP4 audio and subtitle tracks to keep'
    $dialog.ClientSize=New-Object Drawing.Size(920,700)
    $dialog.StartPosition='CenterParent'
    $dialog.MinimumSize=[Drawing.Size]::new(810,680)
    $dialog.Font=New-Object Drawing.Font('Segoe UI',9)
    $head=New-Object Windows.Forms.Label
    $head.Text='Check original MP4 tracks to retain alongside the selected MKV audio tracks.'
    $head.Location=[Drawing.Point]::new(65,14);$head.Size=[Drawing.Size]::new(660,28)
    $dialog.Controls.Add($head)
    if(-not $script:brandImage){$head.Location=[Drawing.Point]::new(18,14);$head.Size=[Drawing.Size]::new(750,28)}
    if($script:brandImage){
        $logo=New-Object Windows.Forms.PictureBox;$logo.Image=$script:brandImage;$logo.SizeMode='Zoom';$logo.Location=[Drawing.Point]::new(18,8);$logo.Size=[Drawing.Size]::new(36,36);$dialog.Controls.Add($logo)
    }
    $aLabel=New-Object Windows.Forms.Label;$aLabel.Text='Original MP4 audio tracks';$aLabel.Location=[Drawing.Point]::new(18,52);$aLabel.Size=[Drawing.Size]::new(430,20);$dialog.Controls.Add($aLabel)
    $allA=New-Object Windows.Forms.CheckBox;$allA.Text='Select all audio';$allA.Location=[Drawing.Point]::new(730,51);$allA.Size=[Drawing.Size]::new(170,25);$dialog.Controls.Add($allA)
    $aList=New-Object Windows.Forms.CheckedListBox
    $aList.CheckOnClick=$true;$aList.HorizontalScrollbar=$true;$aList.Location=[Drawing.Point]::new(18,89);$aList.Size=[Drawing.Size]::new(750,142)
    $dialog.Controls.Add($aList)
    foreach($entry in $script:audioChoices){$i=$aList.Items.Add($entry.Label);$aList.SetItemChecked($i,($script:keptAudio -contains $entry.Id))}
    $sLabel=New-Object Windows.Forms.Label;$sLabel.Text='Original MP4 subtitle tracks (none checked by default)';$sLabel.Location=[Drawing.Point]::new(18,251);$sLabel.Size=[Drawing.Size]::new(520,20);$dialog.Controls.Add($sLabel)
    $allS=New-Object Windows.Forms.CheckBox;$allS.Text='Select all subtitles';$allS.Location=[Drawing.Point]::new(730,248);$allS.Size=[Drawing.Size]::new(180,25);$dialog.Controls.Add($allS)
    $sList=New-Object Windows.Forms.CheckedListBox
    $sList.CheckOnClick=$true;$sList.HorizontalScrollbar=$true;$sList.Location=[Drawing.Point]::new(18,283);$sList.Size=[Drawing.Size]::new(750,285)
    $dialog.Controls.Add($sList)
    foreach($entry in $script:subtitleChoices){$i=$sList.Items.Add($entry.Label);$sList.SetItemChecked($i,($script:keptSubs -contains $entry.Id))}
    $allA.Checked=($aList.Items.Count -gt 0 -and $aList.CheckedItems.Count -eq $aList.Items.Count)
    $allS.Checked=($sList.Items.Count -gt 0 -and $sList.CheckedItems.Count -eq $sList.Items.Count)
    $allA.Add_CheckedChanged({for($i=0;$i -lt $aList.Items.Count;$i++){$aList.SetItemChecked($i,$allA.Checked)}})
    $allS.Add_CheckedChanged({for($i=0;$i -lt $sList.Items.Count;$i++){$sList.SetItemChecked($i,$allS.Checked)}})
    $ok=New-Object Windows.Forms.Button;$ok.Text='Save track selections';$ok.Location=[Drawing.Point]::new(704,643);$ok.Size=[Drawing.Size]::new(190,35);$ok.DialogResult=[Windows.Forms.DialogResult]::OK;$dialog.Controls.Add($ok)
    $cancel=New-Object Windows.Forms.Button;$cancel.Text='Cancel';$cancel.Location=[Drawing.Point]::new(604,643);$cancel.Size=[Drawing.Size]::new(90,35);$cancel.DialogResult=[Windows.Forms.DialogResult]::Cancel;$dialog.Controls.Add($cancel)
    $dialog.AcceptButton=$ok;$dialog.CancelButton=$cancel
    $dialog.Controls.Add((New-Object Windows.Forms.Label -Property @{Text=('Subtitle tracks found: '+$script:subtitleChoices.Count+'. Unchecked tracks will be removed.');Location=[Drawing.Point]::new(18,625);Size=[Drawing.Size]::new(450,24)}))
    if($dialog.ShowDialog($form) -eq [Windows.Forms.DialogResult]::OK){
        $script:keptAudio=@(for($j=0;$j -lt $aList.Items.Count;$j++){if($aList.GetItemChecked($j)){$script:audioChoices[$j].Id}})
        $script:keptSubs=@(for($j=0;$j -lt $sList.Items.Count;$j++){if($sList.GetItemChecked($j)){$script:subtitleChoices[$j].Id}})
        UpdateTrackSummary
    }
    $dialog.Dispose()
}
function ShowMkvAudioPicker {
    if(-not $script:analyzed){[Windows.Forms.MessageBox]::Show('Analyze sources first.','MKV audio selection')|Out-Null;return}
    $dialog=New-Object Windows.Forms.Form
    $dialog.Text='Choose audio tracks from the MKV'
    $dialog.StartPosition='CenterParent'
    $dialog.ClientSize=[Drawing.Size]::new(800,490)
    $dialog.MinimumSize=[Drawing.Size]::new(680,410)
    $dialog.Font=New-Object Drawing.Font('Segoe UI',9)
    $label=New-Object Windows.Forms.Label
    $label.Text='Select every MKV audio track to add to the output MP4 (no audio re-encoding).'
    $label.Location=[Drawing.Point]::new(16,16);$label.Size=[Drawing.Size]::new(760,26)
    $dialog.Controls.Add($label)
    $all=New-Object Windows.Forms.CheckBox
    $all.Text='Select all MKV audio tracks';$all.Location=[Drawing.Point]::new(16,48);$all.Size=[Drawing.Size]::new(320,26)
    $dialog.Controls.Add($all)
    $list=New-Object Windows.Forms.CheckedListBox
    $list.CheckOnClick=$true;$list.HorizontalScrollbar=$true
    $list.Location=[Drawing.Point]::new(16,82);$list.Size=[Drawing.Size]::new(765,310)
    $list.Anchor='Top,Left,Right,Bottom'
    $dialog.Controls.Add($list)
    foreach($entry in $script:mkvAudioChoices){
       $i=$list.Items.Add($entry.Label)
       $list.SetItemChecked($i,($script:keptMkvAudio -contains $entry.Index))
    }
    $all.Checked=($list.Items.Count -gt 0 -and $list.CheckedItems.Count -eq $list.Items.Count)
    $all.Add_CheckedChanged({for($i=0;$i -lt $list.Items.Count;$i++){$list.SetItemChecked($i,$all.Checked)}})
    $ok=New-Object Windows.Forms.Button
    $ok.Text='Save selection';$ok.Location=[Drawing.Point]::new(640,433);$ok.Size=[Drawing.Size]::new(135,32)
    $ok.Anchor='Bottom,Right';$ok.DialogResult=[Windows.Forms.DialogResult]::OK
    $dialog.Controls.Add($ok)
    $cancel=New-Object Windows.Forms.Button
    $cancel.Text='Cancel';$cancel.Location=[Drawing.Point]::new(539,433);$cancel.Size=[Drawing.Size]::new(90,32)
    $cancel.Anchor='Bottom,Right';$cancel.DialogResult=[Windows.Forms.DialogResult]::Cancel
    $dialog.Controls.Add($cancel)
    $dialog.AcceptButton=$ok;$dialog.CancelButton=$cancel
    if($dialog.ShowDialog($form) -eq [Windows.Forms.DialogResult]::OK){
       $selection=@(for($i=0;$i -lt $list.Items.Count;$i++){if($list.GetItemChecked($i)){$script:mkvAudioChoices[$i].Index}})
       if($selection.Count -lt 1){
         [Windows.Forms.MessageBox]::Show('Select at least one MKV audio track. Previous selection retained.','MKV audio tracks')|Out-Null
       }else{
         $script:keptMkvAudio=$selection
         UpdateTrackSummary
       }
    }
    $dialog.Dispose()
}
function UpdateTrackSummary {
    if(-not $script:analyzed){return}
    $a=if($script:keptAudio.Count){$script:keptAudio -join ', '}else{'None'}
    $s=if($script:keptSubs.Count){$script:keptSubs -join ', '}else{'None'}
    $selectionLabel.Text="MP4: $($script:keptAudio.Count) audio, $($script:keptSubs.Count) subs | MKV: $($script:keptMkvAudio.Count) audio"
    $mkvSelected=if($script:keptMkvAudio.Count){$script:keptMkvAudio -join ", "}else{"None"}
    $track.Text="$($script:keptMkvAudio.Count) selected (indices: $mkvSelected)"
    $preview.Text=$script:previewBase+"`r`n`r`nOriginal MP4 audio tracks kept: $a`r`nOriginal MP4 subtitle tracks kept: $s`r`nMKV audio tracks to add: $mkvSelected (same timestamp stretch and automatic sync offset)"
}
function ReadMp4Tracks([string]$path,[string]$exe) {
    $psi=New-Object Diagnostics.ProcessStartInfo
    $psi.FileName=$exe;$psi.Arguments='-info '+(Q $path)
    $psi.UseShellExecute=$false;$psi.CreateNoWindow=$true
    $psi.RedirectStandardOutput=$true;$psi.RedirectStandardError=$true
    $p=[Diagnostics.Process]::Start($psi)
    $so=$p.StandardOutput.ReadToEnd();$se=$p.StandardError.ReadToEnd();$p.WaitForExit()
    $text=$so+"`n"+$se
    $pattern='(?ms)^# Track\s+\d+\s+Info\s+-\s+ID\s+(\d+)(.*?)(?=^# Track\s+\d+\s+Info\s+-\s+ID\s+\d+|\z)'
    $result=@()
    foreach($match in [regex]::Matches($text,$pattern)){
        $mt=[regex]::Match($match.Value,'(?m)^Media Type:\s*([^\r\n]+)')
        if($mt.Success){$result+= [pscustomobject]@{Id=[int]$match.Groups[1].Value;Type=$mt.Groups[1].Value.Trim()}}
    }
    if(-not $result.Count){throw 'MP4Box did not report recognizable MP4 track IDs.'}
    return $result
}
function TimeLabel([double]$seconds){
 $t=[TimeSpan]::FromSeconds([math]::Max(0,[math]::Floor($seconds)))
 if($t.TotalHours -ge 1){return $t.ToString('h\:mm\:ss')}
 return $t.ToString('mm\:ss')
}
function SetBusy([bool]$value,[string]$operation){
 $script:busy=$value;$script:operation=$operation
 if($value){$status.ForeColor=[Drawing.Color]::Black;$status.Font=New-Object Drawing.Font('Segoe UI',9)}
 $analyze.Enabled=-not $value
 $start.Enabled=(-not $value -and [bool]$script:analyzed)
 $pickTracks.Enabled=(-not $value -and [bool]$script:analyzed)
 $pickMkvTracks.Enabled=(-not $value -and [bool]$script:analyzed)
 $cancelOperation.Enabled=$value
 foreach($b in (@($mp4,$mkv,$mp4box,$ffmpeg,$mkvmerge,$track)+@($script:browseButtons))){$b.Enabled=-not $value}
 if($value){
   $script:operationWatch.Restart()
   $progress.Style='Marquee';$progress.MarqueeAnimationSpeed=20
 }else{
   $script:operationWatch.Stop()
   $progress.MarqueeAnimationSpeed=0;$progress.Style='Continuous'
 }
}
function BeginAnalysis {
 $problem=CheckDeps
 if($problem){[Windows.Forms.MessageBox]::Show($problem,'Dependencies')|Out-Null;return}
 if(-not (Test-Path -LiteralPath $mp4.Text -PathType Leaf) -or -not (Test-Path -LiteralPath $mkv.Text -PathType Leaf)){
   [Windows.Forms.MessageBox]::Show('Choose both MP4 and MKV first.','Source files')|Out-Null;return
 }
 $script:analyzed=$false
 $pickTracks.Enabled=$false
 $pickMkvTracks.Enabled=$false
 $track.Text=""
 $preview.Text='Analyzing source files...';$selectionLabel.Text='Track selections will be available after analysis.'
 $script:analysisResult=Join-Path $env:TEMP ('LMP4_analysis_'+[guid]::NewGuid().ToString('N')+'.json')
 $script:analysisStage=$script:analysisResult+'.stage'
 $script:consoleLog=$script:analysisResult+'.log';$script:errorLog=$script:analysisResult+'.err'
 $script:logOffset=0L;$script:errorOffset=0
 $script:analysisStageNumber=0;$script:monitorErrorShown=$false;$log.Clear()
 $launchArgs=@('-NoProfile','-ExecutionPolicy','Bypass','-File',(Q $script:worker),'-MP4',(Q $mp4.Text),'-MKV',(Q $mkv.Text),'-MP4BoxExe',(Q $mp4box.Text),'-FFprobeExe',(Q (Join-Path ([IO.Path]::GetDirectoryName($ffmpeg.Text)) 'ffprobe.exe')),'-ResultFile',(Q $script:analysisResult),'-StageFile',(Q $script:analysisStage),'-TimeoutSeconds','60')
 try {
   $script:process=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList ($launchArgs -join ' ') -WindowStyle Hidden -PassThru -RedirectStandardOutput $script:consoleLog -RedirectStandardError $script:errorLog
   SetBusy $true 'analysis'
   $status.Text='Analyzing source files (background)...';$progressText.Text='Elapsed: 00:00 | Remaining: Calculating...';$timer.Start()
 }catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'Analysis launch failed')|Out-Null}
}
function AcceptAnalysisResult {
 if(-not (Test-Path -LiteralPath $script:analysisResult)){throw 'Analysis worker exited without returning results. See the activity log.'}
 $r=Get-Content -LiteralPath $script:analysisResult -Raw | ConvertFrom-Json
 if(-not $r.Success){throw ('Source analysis failed: '+$r.Error)}
 $script:mp4Rate=[string]$r.MP4Rate
 $script:mkvRate=[string]$r.MKVRate
 $script:mkvAudioChoices=@(foreach($t in $r.MkvAudio){[pscustomobject]@{Index=[int]$t.Index;Codec=[string]$t.Codec;Label=[string]$t.Label}})
 $sameMkv=($script:lastAnalyzedMKV -eq $mkv.Text)
 $previousMkv=@($script:keptMkvAudio)
 if($sameMkv){
   $availableMkv=@($script:mkvAudioChoices | ForEach-Object {$_.Index})
   $script:keptMkvAudio=@($previousMkv | Where-Object {$availableMkv -contains $_})
 }else{
   $truehd=@($script:mkvAudioChoices | Where-Object {$_.Codec -eq "truehd"})
   $script:keptMkvAudio=if($truehd.Count){@([int]$truehd[0].Index)}elseif($script:mkvAudioChoices.Count){@([int]$script:mkvAudioChoices[0].Index)}else{@()}
 }
 $sameInput=($script:lastAnalyzedMP4 -eq $mp4.Text)
 $previousAudio=@($script:keptAudio);$previousSubs=@($script:keptSubs)
 $script:audioChoices=@(foreach($t in $r.Audio){[pscustomobject]@{Id=[int]$t.Id;Label=[string]$t.Label}})
 $script:subtitleChoices=@(foreach($t in $r.Subtitles){[pscustomobject]@{Id=[int]$t.Id;Label=[string]$t.Label}})
 if($sameInput){
   $validA=@($script:audioChoices | ForEach-Object {$_.Id});$validS=@($script:subtitleChoices | ForEach-Object {$_.Id})
   $script:keptAudio=@($previousAudio | Where-Object {$validA -contains $_})
   $script:keptSubs=@($previousSubs | Where-Object {$validS -contains $_})
 }else{$script:keptAudio=@();$script:keptSubs=@()}

 $stretch=if($script:mp4Rate -eq $script:mkvRate){'None (rates match)'}elseif(($script:mp4Rate -eq '47.952' -and $script:mkvRate -eq '23.976') -or ($script:mp4Rate -eq '48.000' -and $script:mkvRate -eq '24.000')){'None (2x frame-rate relationship; automatic audio alignment correction if reliable)'}elseif(($script:mp4Rate -eq '24.000' -or $script:mp4Rate -eq '48.000') -and $script:mkvRate -eq '23.976'){'1000/1001 (MKV audio and chapters)'}elseif($script:mp4Rate -eq '23.976' -and $script:mkvRate -eq '24.000'){'1001/1000 (MKV audio and chapters)'}else{'Unsupported relationship'}
 $out=[IO.Path]::Combine([IO.Path]::GetDirectoryName($mp4.Text),[IO.Path]::GetFileNameWithoutExtension($mp4.Text)+'.Lossless.Remuxed.mp4')
 $workingParent=[IO.Path]::GetDirectoryName($mp4.Text)
 $script:previewBase="Original MP4: $($script:mp4Rate) FPS`r`nSource MKV: $($script:mkvRate) FPS`r`nMKV chapters: $($r.ChapterCount)`r`nTimestamp stretch: $stretch`r`n`r`nKeep original MP4 video and 3D/DV metadata; import the selected MKV audio tracks and chapters; preserve only user-selected original MP4 audio/subtitles; estimate and apply a consistent audio sync offset; verify output before publishing.`r`n`r`nOutput: $out`r`nWorking files: $workingParent\.lossless_mp4_work_<unique-id>\`r`nTemporary working files are automatically removed after a successful remux (retained on failure/cancel)."
 $script:outputPath=$out;$script:analyzed=$true;$start.Enabled=$true;$pickTracks.Enabled=$true;$pickMkvTracks.Enabled=$true;$script:lastAnalyzedMP4=$mp4.Text;$script:lastAnalyzedMKV=$mkv.Text;$script:analysisCount++
 UpdateTrackSummary;SavePaths
 $status.Text="Analysis complete: $($script:subtitleChoices.Count) subtitles, $($script:audioChoices.Count) original audio tracks"
 $progress.Value=100;$progressText.Text='Elapsed: '+(TimeLabel $script:operationWatch.Elapsed.TotalSeconds)+' | Remaining: 00:00'
}
function StopProcessTree {
 if(-not $script:process){return}
 try {
   $pidToStop=[int]$script:process.Id
   # taskkill /T also terminates FFprobe, MP4Box, FFmpeg and mkvmerge children.
   $kill=Start-Process -FilePath "$env:SystemRoot\System32\taskkill.exe" -ArgumentList "/PID $pidToStop /T /F" -WindowStyle Hidden -Wait -PassThru
   $kill.Dispose()
 }catch { try{$script:process.Kill()}catch{} }
}
$form=New-Object Windows.Forms.Form
$form.Text='Lossless MP4 Remuxer 3.2'
$form.ClientSize=New-Object Drawing.Size(1080,900)
$form.MinimumSize=New-Object Drawing.Size(1090,930)
$form.StartPosition='CenterScreen'
$form.Font=New-Object Drawing.Font('Segoe UI',9)
$form.AutoScaleMode=[Windows.Forms.AutoScaleMode]::Font
$form.BackColor=[Drawing.Color]::FromArgb(244,247,250)
# Branding assets: app-icon.png is used in the main GUI; app-icon.ico for the window title bar.
$script:brandImage=$null
$iconPath=Join-Path $base 'app-icon.png'
$icoPath=Join-Path $base 'app-icon.ico'
if(Test-Path -LiteralPath $iconPath -PathType Leaf){
  try {
    $im=[Drawing.Image]::FromFile($iconPath)
    $script:brandImage=New-Object Drawing.Bitmap($im)
    $im.Dispose()
  }catch{Write-Warning ('Could not load app-icon.png: '+$_.Exception.Message)}
}
if(Test-Path -LiteralPath $icoPath -PathType Leaf){
  try {
    $form.Icon=[Drawing.Icon]::new($icoPath)
  }catch{Write-Warning ('Could not load app-icon.ico: '+$_.Exception.Message)}
}

# Modal, centered About dialog. Uses bundled branding; no processing state is modified.
function ShowAboutDialog {
    $aboutForm=New-Object Windows.Forms.Form
    $aboutForm.Text='About Lossless MP4 Remuxer'
    $aboutForm.ClientSize=[Drawing.Size]::new(380,350)
    $aboutForm.FormBorderStyle=[Windows.Forms.FormBorderStyle]::FixedDialog
    $aboutForm.StartPosition=[Windows.Forms.FormStartPosition]::CenterParent
    $aboutForm.MaximizeBox=$false
    $aboutForm.MinimizeBox=$false
    $aboutForm.ShowInTaskbar=$false
    $aboutForm.BackColor=$form.BackColor
    $aboutForm.Font=New-Object Drawing.Font('Segoe UI',9)
    if($form.Icon){$aboutForm.Icon=$form.Icon}

    $nameLabel=New-Object Windows.Forms.Label
    $nameLabel.Text='Lossless MP4 Remuxer'
    $nameLabel.Font=New-Object Drawing.Font('Segoe UI',16,[Drawing.FontStyle]::Bold)
    $nameLabel.TextAlign=[Drawing.ContentAlignment]::MiddleCenter
    $nameLabel.Location=[Drawing.Point]::new(15,24)
    $nameLabel.Size=[Drawing.Size]::new(350,35)
    $aboutForm.Controls.Add($nameLabel)

    $authorLabel=New-Object Windows.Forms.Label
    $authorLabel.Text='By ht2tweak'
    $authorLabel.Font=New-Object Drawing.Font('Segoe UI',9,[Drawing.FontStyle]::Regular)
    $authorLabel.TextAlign=[Drawing.ContentAlignment]::MiddleCenter
    $authorLabel.Location=[Drawing.Point]::new(15,62)
    $authorLabel.Size=[Drawing.Size]::new(350,23)
    $aboutForm.Controls.Add($authorLabel)

    if($script:brandImage){
        $aboutLogo=New-Object Windows.Forms.PictureBox
        $aboutLogo.Image=$script:brandImage
        $aboutLogo.SizeMode=[Windows.Forms.PictureBoxSizeMode]::Zoom
        $aboutLogo.BackColor=$aboutForm.BackColor
        $aboutLogo.Location=[Drawing.Point]::new(117,94)
        $aboutLogo.Size=[Drawing.Size]::new(146,145)
        $aboutForm.Controls.Add($aboutLogo)
    }

    $versionLabel=New-Object Windows.Forms.Label
    $versionLabel.Text='Version 3.2'
    $versionLabel.Font=New-Object Drawing.Font('Segoe UI',10,[Drawing.FontStyle]::Regular)
    $versionLabel.TextAlign=[Drawing.ContentAlignment]::MiddleCenter
    $versionLabel.Location=[Drawing.Point]::new(15,248)
    $versionLabel.Size=[Drawing.Size]::new(350,26)
    $aboutForm.Controls.Add($versionLabel)

    $closeAbout=New-Object Windows.Forms.Button
    $closeAbout.Text='Close'
    $closeAbout.Size=[Drawing.Size]::new(104,34)
    $closeAbout.Location=[Drawing.Point]::new(138,294)
    $closeAbout.DialogResult=[Windows.Forms.DialogResult]::OK
    $aboutForm.Controls.Add($closeAbout)
    $aboutForm.AcceptButton=$closeAbout
    $aboutForm.CancelButton=$closeAbout
    try{[void]$aboutForm.ShowDialog($form)}finally{$aboutForm.Dispose()}
}

function Header([string]$caption,[int]$top){
    $label=New-Object Windows.Forms.Label
    $label.Text=$caption; $label.Font=New-Object Drawing.Font('Segoe UI',11,[Drawing.FontStyle]::Bold)
    $label.Location=New-Object Drawing.Point(22,$top);$label.Size=New-Object Drawing.Size(600,28)
    $form.Controls.Add($label)
}
function AddPick([string]$label,[int]$y,[string]$filter){
    $l=New-Object Windows.Forms.Label;$l.Text=$label;$l.Location=New-Object Drawing.Point(24,$y);$l.Size=New-Object Drawing.Size(325,24);$form.Controls.Add($l)
    $filePathBox=New-Object Windows.Forms.TextBox;$filePathBox.Location=[System.Drawing.Point]::new(345, ($y - 2));$filePathBox.Size=New-Object Drawing.Size(610,24);$form.Controls.Add($filePathBox)
    $button=New-Object Windows.Forms.Button;$button.Text='Browse';$button.Location=[System.Drawing.Point]::new(966, ($y - 4));$button.Size=New-Object Drawing.Size(86,28);$form.Controls.Add($button)
    $button.Add_Click({$picked=ChoiceFile $label $filter;if($picked){$filePathBox.Text=$picked}}.GetNewClosure())
    $script:browseButtons+= $button
    return $filePathBox
}
$aboutButton=New-Object Windows.Forms.Button
$aboutButton.Text='About'
$aboutButton.Location=[Drawing.Point]::new(965,13)
$aboutButton.Size=[Drawing.Size]::new(88,29)
$aboutButton.Add_Click({ShowAboutDialog})
$form.Controls.Add($aboutButton)
Header '1. Required software (browse to executables)' 14
$mp4box=AddPick 'GPAC / MP4Box' 53 'MP4Box.exe|MP4Box.exe|Executable (*.exe)|*.exe'
$ffmpeg=AddPick 'FFmpeg (ffprobe in same folder)' 91 'ffmpeg.exe|ffmpeg.exe|Executable (*.exe)|*.exe'
$mkvmerge=AddPick 'MKVToolNix / mkvmerge' 129 'mkvmerge.exe|mkvmerge.exe|Executable (*.exe)|*.exe'
$cfg=SavedPaths
$mp4box.Text=if($cfg -and $cfg.mp4box){$cfg.mp4box}else{GuessExe 'MP4Box.exe'}
$ffmpeg.Text=if($cfg -and $cfg.ffmpeg){$cfg.ffmpeg}else{GuessExe 'ffmpeg.exe'}
$mkvmerge.Text=if($cfg -and $cfg.mkvmerge){$cfg.mkvmerge}else{GuessExe 'mkvmerge.exe'}
Header '2. Select source files' 176
$mp4=AddPick 'Original Dolby Vision 3D MP4 (or any MP4 movie)' 215 'MP4 (*.mp4)|*.mp4'
$mkv=AddPick 'Blu-ray/UHD MKV (audio + chapters)' 253 'Matroska (*.mkv)|*.mkv'
$mp4.Add_TextChanged({$script:analyzed=$false;$pickTracks.Enabled=$false;$pickMkvTracks.Enabled=$false;$start.Enabled=$false});$mkv.Add_TextChanged({$script:analyzed=$false;$pickTracks.Enabled=$false;$pickMkvTracks.Enabled=$false;$start.Enabled=$false})
$mp4box.Add_TextChanged({$script:analyzed=$false;$pickTracks.Enabled=$false;$pickMkvTracks.Enabled=$false;$start.Enabled=$false});$ffmpeg.Add_TextChanged({$script:analyzed=$false;$pickTracks.Enabled=$false;$pickMkvTracks.Enabled=$false;$start.Enabled=$false});$mkvmerge.Add_TextChanged({$script:analyzed=$false;$pickTracks.Enabled=$false;$pickMkvTracks.Enabled=$false;$start.Enabled=$false})
$analyze=New-Object Windows.Forms.Button;$analyze.Text='Analyze sources';$analyze.Size=New-Object Drawing.Size(140,30);$analyze.Location=New-Object Drawing.Point(24,298);$form.Controls.Add($analyze)
$analyze.Add_Click({if(-not $script:busy){BeginAnalysis}})
$l=New-Object Windows.Forms.Label;$l.Text='MKV audio:';$l.Location=New-Object Drawing.Point(182,304);$l.Size=New-Object Drawing.Size(92,22);$form.Controls.Add($l)
$track=New-Object Windows.Forms.TextBox;$track.ReadOnly=$true;$track.Location=New-Object Drawing.Point(276,300);$track.Size=New-Object Drawing.Size(536,26);$form.Controls.Add($track)
$pickMkvTracks=New-Object Windows.Forms.Button;$pickMkvTracks.Text='Choose MKV audio tracks';$pickMkvTracks.Location=[Drawing.Point]::new(826,298);$pickMkvTracks.Size=[Drawing.Size]::new(228,30);$form.Controls.Add($pickMkvTracks)
$pickMkvTracks.Enabled=$false;$pickMkvTracks.Add_Click({ShowMkvAudioPicker})
$pickTracks=New-Object Windows.Forms.Button
$pickTracks.Text='Choose MP4 audio/subtitle tracks to keep'
$pickTracks.Location=[Drawing.Point]::new(24,345);$pickTracks.Size=[Drawing.Size]::new(310,34)
$form.Controls.Add($pickTracks)
$pickTracks.Enabled=$false
$pickTracks.Add_Click({ShowTrackPicker})
$selectionLabel=New-Object Windows.Forms.Label
$selectionLabel.Text='MP4: 0 audio, 0 subs | MKV: 0 audio'
$selectionLabel.Location=[Drawing.Point]::new(355,353);$selectionLabel.Size=[Drawing.Size]::new(590,22)
$form.Controls.Add($selectionLabel)
# Larger app logo on the right of the source selection area (not over controls).
if($script:brandImage){
    $bodyLogo=New-Object Windows.Forms.PictureBox
    $bodyLogo.Image=$script:brandImage
    $bodyLogo.SizeMode=[Windows.Forms.PictureBoxSizeMode]::Zoom
    $bodyLogo.BackColor=$form.BackColor
    $bodyLogo.Location=[Drawing.Point]::new(964,340)
    $bodyLogo.Size=[Drawing.Size]::new(86,84)
    $form.Controls.Add($bodyLogo)
}
Header '3. Review operations and approve' 395
$preview=New-Object Windows.Forms.TextBox;$preview.Multiline=$true;$preview.ReadOnly=$true;$preview.ScrollBars='Vertical';$preview.Location=New-Object Drawing.Point(24,430);$preview.Size=New-Object Drawing.Size(1028,143);$preview.Text='Choose both files, then click Analyze sources.';$form.Controls.Add($preview)
# Prominent primary action: high-contrast charcoal with white bold text when enabled.
$start=New-Object Windows.Forms.Button
$start.Text='Start remux'
$start.Font=New-Object Drawing.Font('Segoe UI',11,[Drawing.FontStyle]::Bold)
$start.Location=[Drawing.Point]::new(24,577)
$start.Size=[Drawing.Size]::new(174,40)
$start.FlatStyle=[Windows.Forms.FlatStyle]::Flat
$start.FlatAppearance.BorderSize=1
$start.FlatAppearance.BorderColor=[Drawing.Color]::FromArgb(42,47,54)
$start.UseVisualStyleBackColor=$false
$start.Enabled=$false
$start.Add_EnabledChanged({
    if($start.Enabled){
        $start.BackColor=[Drawing.Color]::FromArgb(49,54,61)
        $start.ForeColor=[Drawing.Color]::White
    }else{
        $start.BackColor=[Drawing.Color]::FromArgb(215,220,225)
        $start.ForeColor=[Drawing.Color]::FromArgb(75,80,86)
    }
})
$start.BackColor=[Drawing.Color]::FromArgb(215,220,225)
$start.ForeColor=[Drawing.Color]::FromArgb(75,80,86)
$start.Add_MouseEnter({if($start.Enabled){$start.BackColor=[Drawing.Color]::FromArgb(68,74,83)}})
$start.Add_MouseLeave({if($start.Enabled){$start.BackColor=[Drawing.Color]::FromArgb(49,54,61)}})
$form.Controls.Add($start)
$status=New-Object Windows.Forms.Label;$status.Text='Ready';$status.Location=New-Object Drawing.Point(215,581);$status.Size=New-Object Drawing.Size(620,32);$status.AutoEllipsis=$true;$form.Controls.Add($status)
$cancelOperation=New-Object Windows.Forms.Button
$cancelOperation.Text='Cancel operation';$cancelOperation.Font=New-Object Drawing.Font('Segoe UI',9,[Drawing.FontStyle]::Bold);$cancelOperation.Location=[Drawing.Point]::new(892,578);$cancelOperation.Size=[Drawing.Size]::new(162,35);$cancelOperation.Enabled=$false;$form.Controls.Add($cancelOperation)
$progress=New-Object Windows.Forms.ProgressBar;$progress.Style='Continuous';$progress.Location=[Drawing.Point]::new(24,654);$progress.Size=[Drawing.Size]::new(928,14);$form.Controls.Add($progress)
$progressText=New-Object Windows.Forms.Label;$progressText.Text='Elapsed: 00:00 | Remaining: --';$progressText.Location=[Drawing.Point]::new(24,620);$progressText.Size=[Drawing.Size]::new(925,27);$progressText.TextAlign='MiddleLeft';$progressText.Font=New-Object Drawing.Font('Segoe UI',9,[Drawing.FontStyle]::Bold);$form.Controls.Add($progressText)
$cancelOperation.Add_Click({
 if(-not $script:busy){return}
 if($script:operation -eq 'remux'){
    $answer=[Windows.Forms.MessageBox]::Show('Cancel the remux? Any partially completed working files may remain in the movie folder. Original inputs remain untouched.','Confirm cancellation',[Windows.Forms.MessageBoxButtons]::YesNo)
    if($answer -ne [Windows.Forms.DialogResult]::Yes){return}
 }
 StopProcessTree
 $timer.Stop();if($script:process){$script:process.Dispose();$script:process=$null}
 SetBusy $false ''
 $status.Text='Operation cancelled.';$progressText.Text='Elapsed: '+(TimeLabel $script:operationWatch.Elapsed.TotalSeconds)+' | Cancelled'
 WriteLog "`r`nCancelled by user. Remux cancellations can leave temporary working files.`r`n"
})
Header 'Activity log' 676
$log=New-Object Windows.Forms.TextBox;$log.Multiline=$true;$log.ReadOnly=$true;$log.ScrollBars='Both';$log.WordWrap=$false;$log.Font=New-Object Drawing.Font('Consolas',8.7);$log.Location=New-Object Drawing.Point(24,710);$log.Size=New-Object Drawing.Size(1028,145);$form.Controls.Add($log)
$copyLog=New-Object Windows.Forms.Button;$copyLog.Text='Copy log';$copyLog.Location=[Drawing.Point]::new(811,675);$copyLog.Size=[Drawing.Size]::new(112,28);$form.Controls.Add($copyLog);$copyLog.BringToFront()
$copyLog.Add_Click({
 try{
    $contents=$log.Text
    if($script:consoleLog -and (Test-Path -LiteralPath $script:consoleLog)){$contents=ReadSharedFile $script:consoleLog}
    if($script:errorLog -and (Test-Path -LiteralPath $script:errorLog)){$contents+="`r`n--- ERROR LOG ---`r`n"+(ReadSharedFile $script:errorLog)}
    [Windows.Forms.Clipboard]::SetText($contents)
    $status.Text='Activity log copied to clipboard.'
 }catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'Copy log failed')|Out-Null}
})
$openLog=New-Object Windows.Forms.Button;$openLog.Text='Open log';$openLog.Location=[Drawing.Point]::new(935,675);$openLog.Size=[Drawing.Size]::new(114,28);$form.Controls.Add($openLog);$openLog.BringToFront()
$openLog.Add_Click({
 try{
   $file=if($script:consoleLog -and (Test-Path -LiteralPath $script:consoleLog)){$script:consoleLog}else{$script:errorLog}
   if(-not $file -or -not (Test-Path -LiteralPath $file)){throw 'No log file exists yet.'}
   Start-Process notepad.exe -ArgumentList ('"'+$file+'"')
 }catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message,'Open log failed')|Out-Null}
})
$timer=New-Object Windows.Forms.Timer;$timer.Interval=400
$timer.Add_Tick({
 if(-not $script:process){return}
 try{
   $elapsed=$script:operationWatch.Elapsed.TotalSeconds
   if($script:operation -eq 'analysis'){
     if(Test-Path -LiteralPath $script:analysisStage){
       $stageLine=(ReadSharedFile $script:analysisStage).Trim()
       if($stageLine -match '^(\d+)\|(.*)$'){
         $num=[int]$matches[1];$stepName=$matches[2]
         $script:analysisStageNumber=$num
         $status.Text="Analyzing: $stepName"
         # ETA becomes available after a stage has completed; it remains approximate.
         $eta='Calculating...'
         if($num -ge 2 -and $num -lt 5 -and $elapsed -gt 1){$eta='~'+(TimeLabel ($elapsed/($num-1)*(4-$num+1)))+' (rough)'}
         $progressText.Text='Elapsed: '+(TimeLabel $elapsed)+' | Remaining: '+$eta
       }
     }else{$progressText.Text='Elapsed: '+(TimeLabel $elapsed)+' | Remaining: Calculating...'}
   }else{
     $eta=if($script:progressEta){$script:progressEta}else{'Calculating...'}
     $progressText.Text='Elapsed: '+(TimeLabel $elapsed)+' | Remaining: '+$eta
   }
   if($script:consoleLog -and (Test-Path -LiteralPath $script:consoleLog)){
       $newLog=ReadSharedTail $script:consoleLog $script:logOffset 49152
       $script:logOffset=[long]$newLog.Offset
       $chunk=[string]$newLog.Value
       if($chunk){
           if($script:operation -eq 'remux'){
               $script:logBuffer+=$chunk
               $lines=$script:logBuffer -split "`n"
               $script:logBuffer=$lines[-1]
               if($lines.Length -gt 1){
                   for($i=0;$i -lt ($lines.Length-1);$i++){
                       if($lines[$i] -match 'GUI_PROGRESS\|(\d+)\|([^|]*)\|([^\r\n]*)'){
                           $pct=[int]$Matches[1];$script:progressStage=$Matches[2];$script:progressEta=$Matches[3]
                           $progress.Style='Continuous';$progress.Value=[Math]::Min(100,[Math]::Max(0,$pct))
                           $status.Text="Remux: $($script:progressStage) ($pct%)"
                       }
                   }
               }
           }
           WriteLog $chunk
       }
   }
   if($script:errorLog -and (Test-Path -LiteralPath $script:errorLog)){
       $newError=ReadSharedTail $script:errorLog $script:errorOffset 16384
       $script:errorOffset=[long]$newError.Offset
       if($newError.Value){WriteLog ([string]$newError.Value)}
   }
   $script:process.Refresh()
   if($script:process.HasExited){
     if($script:consoleLog -and (Test-Path -LiteralPath $script:consoleLog)){
       $lastChunk=ReadSharedTail $script:consoleLog $script:logOffset 262144
       $script:logOffset=[long]$lastChunk.Offset
       if($lastChunk.Value){WriteLog ([string]$lastChunk.Value)}
     }
     if($script:errorLog -and (Test-Path -LiteralPath $script:errorLog)){
       $lastErr=ReadSharedTail $script:errorLog $script:errorOffset 65536
       $script:errorOffset=[long]$lastErr.Offset
       if($lastErr.Value){WriteLog ([string]$lastErr.Value)}
     }
     $exit=[int]$script:process.ExitCode;$was=$script:operation
     $timer.Stop();$script:process.Dispose();$script:process=$null
     SetBusy $false ''
     if($was -eq 'analysis'){
       try{
         AcceptAnalysisResult
         ShowTrackPicker
         ShowMkvAudioPicker
       }catch{
         $status.Text='Analysis error: '+$_.Exception.Message
         WriteLog ('Analysis failed: '+$_.Exception.Message+"`r`n")
         [Windows.Forms.MessageBox]::Show($_.Exception.Message+"`r`n`r`nUse Copy log or Open log to inspect details.",'Analysis failed')|Out-Null
       }
     }else{
       $progressText.Text='Elapsed: '+(TimeLabel $elapsed)+' | Remaining: 00:00'
       $done=($exit -eq 0 -and (Test-Path -LiteralPath $script:outputPath))
       $status.Text=if($done){'Completed (verify playback)'}else{"Finished with exit code $exit - inspect log"}
       if($done){$status.ForeColor=[Drawing.Color]::ForestGreen;$status.Font=New-Object Drawing.Font('Segoe UI',10,[Drawing.FontStyle]::Bold)}
       else{$status.ForeColor=[Drawing.Color]::DarkRed;$status.Font=New-Object Drawing.Font('Segoe UI',9)}
       if($exit -eq 0){$progress.Value=100}
     }
   }
 }catch{
   if(-not $script:monitorErrorShown){WriteLog ('Monitor warning: '+$_.Exception.Message+"`r`n");$script:monitorErrorShown=$true}
 }
})
$start.Add_Click({
    if($script:busy){return}
    if(-not $script:analyzed){[Windows.Forms.MessageBox]::Show('Analyze sources first.','Analysis required')|Out-Null;return}
    if($script:keptMkvAudio.Count -lt 1){[Windows.Forms.MessageBox]::Show('Select MKV audio tracks to import.','Selection')|Out-Null;return}
    if(Test-Path -LiteralPath $script:outputPath){[Windows.Forms.MessageBox]::Show('Output already exists. Move or rename it before starting.','Output exists')|Out-Null;return}
    $answer=[Windows.Forms.MessageBox]::Show("Begin remux?`r`n`r`n$($preview.Text)`r`n`r`nOriginal files will remain untouched.",'Confirm remux',[Windows.Forms.MessageBoxButtons]::YesNo,[Windows.Forms.MessageBoxIcon]::Question)
    if($answer -ne [Windows.Forms.DialogResult]::Yes){return}
    SavePaths
    $script:consoleLog=Join-Path $env:TEMP ('LosslessMP4_GUI_'+[Guid]::NewGuid().ToString('N')+'.log')
    $script:logOffset=0;$script:errorOffset=0;$script:logBuffer='';$script:monitorErrorShown=$false;$log.Clear()
    try{
        $launchArgs=@('-NoProfile','-ExecutionPolicy','Bypass','-File',(Q $engine),'-InputMP4',(Q $mp4.Text),'-InputMKV',(Q $mkv.Text),'-MP4BoxExe',(Q $mp4box.Text),'-FFmpegExe',(Q $ffmpeg.Text),'-FFprobeExe',(Q (Join-Path ([IO.Path]::GetDirectoryName($ffmpeg.Text)) 'ffprobe.exe')),'-MKVMergeExe',(Q $mkvmerge.Text),'-KeepMKVAudioIndices',(Q ($script:keptMkvAudio -join ',')),'-Confirmed')
        if($script:keptAudio.Count -gt 0){$launchArgs+=@('-KeepMP4AudioIds',(Q ($script:keptAudio -join ',')))}
        if($script:keptSubs.Count -gt 0){$launchArgs+=@('-KeepMP4SubtitleIds',(Q ($script:keptSubs -join ',')))}
        $script:errorLog=$script:consoleLog+'.err'
        $script:process=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList ($launchArgs -join ' ') -RedirectStandardOutput $script:consoleLog -RedirectStandardError $script:errorLog -WindowStyle Hidden -PassThru

        $script:progressEta='Calculating...';SetBusy $true 'remux'
        $status.Text='Remux running...';$timer.Start()
    }catch{
        SetBusy $false ''
        [Windows.Forms.MessageBox]::Show($_.Exception.Message,'Launch error')|Out-Null
    }
})
$form.Add_FormClosing({
 if($script:busy){
   $answer=[Windows.Forms.MessageBox]::Show('An operation is running. Close and terminate all associated processes?','Operation running',[Windows.Forms.MessageBoxButtons]::YesNo)
   if($answer -ne [Windows.Forms.DialogResult]::Yes){$_.Cancel=$true;return}
   StopProcessTree
 }
})
[void]$form.ShowDialog()
