#Requires -Version 5.1
param(
  [Parameter(Mandatory=$true)][string]$MP4,
  [Parameter(Mandatory=$true)][string]$MKV,
  [Parameter(Mandatory=$true)][string]$MP4BoxExe,
  [Parameter(Mandatory=$true)][string]$FFprobeExe,
  [Parameter(Mandatory=$true)][string]$ResultFile,
  [Parameter(Mandatory=$true)][string]$StageFile,
  [int]$TimeoutSeconds=60
)
$ErrorActionPreference='Stop'
function Set-Stage([string]$name,[int]$number) {
  "$number|$name" | Set-Content -LiteralPath $StageFile -Encoding UTF8
}
function Quote-Arg([string]$value) { return '"' + $value.Replace('"','\"') + '"' }
function Invoke-External([string]$Executable,[string[]]$Arguments,[int]$Timeout) {
  if (-not (Test-Path -LiteralPath $Executable -PathType Leaf)) { throw "Executable missing: $Executable" }
  if ($null -eq $Arguments -or $Arguments.Count -eq 0) { throw "No arguments supplied for $Executable" }
  $pinfo=New-Object Diagnostics.ProcessStartInfo
  $pinfo.FileName=$Executable
  $pinfo.Arguments=(($Arguments | ForEach-Object { Quote-Arg ([string]$_) }) -join ' ')
  $pinfo.UseShellExecute=$false
  $pinfo.CreateNoWindow=$true
  $pinfo.RedirectStandardOutput=$true
  $pinfo.RedirectStandardError=$true
  $proc=New-Object Diagnostics.Process
  $proc.StartInfo=$pinfo
  try {
    if (-not $proc.Start()) { throw "Cannot launch $Executable" }
    $outTask=$proc.StandardOutput.ReadToEndAsync()
    $errTask=$proc.StandardError.ReadToEndAsync()
    if (-not $proc.WaitForExit($Timeout*1000)) {
      try { $proc.Kill() } catch {}
      throw "$(Split-Path $Executable -Leaf) timed out after $Timeout seconds."
    }
    $standardOut=[string]$outTask.GetAwaiter().GetResult()
    $standardErr=[string]$errTask.GetAwaiter().GetResult()
    $exitCode=[int]$proc.ExitCode
    if ($exitCode -ne 0) {
      $details=($standardErr+' '+$standardOut).Trim()
      if ($details.Length -gt 1500) { $details=$details.Substring(0,1500) }
      throw "$(Split-Path $Executable -Leaf) exited with code $exitCode. $details"
    }
    if ([IO.Path]::GetFileName($Executable) -ieq 'MP4Box.exe') { return ($standardOut+"`n"+$standardErr) }
    return $standardOut
  } finally { $proc.Dispose() }
}
function Read-Media([string]$path,[string]$label) {
  # Explicitly pass -i and parse JSON directly, never through formatting or a truncated console line.
  $content=Invoke-External $FFprobeExe @('-v','error','-show_streams','-show_chapters','-show_format','-of','json','-i',$path) $TimeoutSeconds
  if ([string]::IsNullOrWhiteSpace($content)) { throw "$label FFprobe returned no JSON." }
  try { $parsed=ConvertFrom-Json -InputObject $content -ErrorAction Stop }
  catch {
    $sample=$content.Substring(0,[Math]::Min(200,$content.Length))
    throw "$label FFprobe JSON parsing failed: $($_.Exception.Message); output begins: $sample"
  }
  if ($null -eq $parsed -or $null -eq $parsed.streams) { throw "$label FFprobe JSON has no streams property." }
  return $parsed
}
function Get-Rate($stream) {
  foreach ($key in @('avg_frame_rate','r_frame_rate')) {
    $value=[string]$stream.$key
    if ($value -match '^(\d+)/(\d+)$' -and [double]$Matches[2] -gt 0) {
      $rate=[double]$Matches[1]/[double]$Matches[2]
      if ([Math]::Abs($rate-24.0) -lt 0.0001) { return '24.000' }
      if ([Math]::Abs($rate-(24000.0/1001.0)) -lt 0.0001) { return '23.976' }
      if ([Math]::Abs($rate-(48000.0/1001.0)) -lt 0.0001) { return '47.952' }
      if ([Math]::Abs($rate-48.0) -lt 0.0001) { return '48.000' }
    }
  }
  return 'Unknown'
}
function Get-TrackNumber($stream) {
  $value=[string]$stream.id
  if ($value -match '^0x([0-9a-fA-F]+)$') { return [Convert]::ToInt32($Matches[1],16) }
  if ($value -match '^\d+$') { return [int]$value }
  return -1
}
try {
  Set-Stage 'Reading MP4 streams with FFprobe' 1
  $mp4Info=Read-Media $MP4 'MP4'
  Set-Stage 'Reading MKV streams and chapters with FFprobe' 2
  $mkvInfo=Read-Media $MKV 'MKV'
  $mp4Streams=@($mp4Info.streams)
  $mkvStreams=@($mkvInfo.streams)
  $mp4Video=@($mp4Streams | Where-Object { [string]$_.codec_type -eq 'video' })
  $mkvVideo=@($mkvStreams | Where-Object { [string]$_.codec_type -eq 'video' })
  if ($mp4Video.Count -eq 0 -or $mkvVideo.Count -eq 0) {
    $mp4Kinds=(@($mp4Streams | ForEach-Object {[string]$_.codec_type}) -join ',')
    $mkvKinds=(@($mkvStreams | ForEach-Object {[string]$_.codec_type}) -join ',')
    throw "FFprobe video detection failed. MP4 streams=$($mp4Streams.Count), video=$($mp4Video.Count) [$mp4Kinds]; MKV streams=$($mkvStreams.Count), video=$($mkvVideo.Count) [$mkvKinds]. Check file selections and FFprobe output."
  }
  $mp4Rate=Get-Rate $mp4Video[0]
  $mkvRate=Get-Rate $mkvVideo[0]
  if ($mp4Rate -eq 'Unknown' -or $mkvRate -eq 'Unknown') {
    throw "Unsupported or unreadable video rates: MP4 avg=$($mp4Video[0].avg_frame_rate), nominal=$($mp4Video[0].r_frame_rate); MKV avg=$($mkvVideo[0].avg_frame_rate), nominal=$($mkvVideo[0].r_frame_rate)."
  }
  # 47.952/23.976 is exact 2x (no stretch); 48/23.976 maps to 24/23.976 (0.1% stretch).
  $allowedRatePair=($mp4Rate -eq $mkvRate) -or ($mp4Rate -eq '24.000' -and $mkvRate -eq '23.976') -or ($mp4Rate -eq '23.976' -and $mkvRate -eq '24.000') -or ($mp4Rate -eq '47.952' -and $mkvRate -eq '23.976') -or ($mp4Rate -eq '48.000' -and $mkvRate -eq '23.976') -or ($mp4Rate -eq '48.000' -and $mkvRate -eq '24.000')
  if (-not $allowedRatePair) { throw "Unsupported frame-rate pair: MP4 $mp4Rate FPS; MKV $mkvRate FPS. No automatic adjustment will be guessed." }
  $mkvAudio=@($mkvStreams | Where-Object { $_.codec_type -eq 'audio' })
  if ($mkvAudio.Count -eq 0) { throw 'The selected MKV has no audio streams.' }
  $chapters=@($mkvInfo.chapters | Where-Object { $null -ne $_ })
  if ($chapters.Count -eq 0) { throw 'The selected MKV has no chapters.' }
  Set-Stage 'Reading MP4 track IDs using MP4Box' 3
  $mp4Text=Invoke-External $MP4BoxExe @('-info',$MP4) $TimeoutSeconds
  $pattern='(?ms)^# Track\s+\d+\s+Info\s+-\s+ID\s+(\d+)(.*?)(?=^# Track\s+\d+\s+Info\s+-\s+ID\s+\d+|\z)'
  $trackInfo=@()
  foreach ($match in [regex]::Matches($mp4Text,$pattern)) {
    $type=[regex]::Match($match.Value,'(?m)^Media Type:\s*([^\r\n]+)')
    if ($type.Success) { $trackInfo+=@{Id=[int]$match.Groups[1].Value;Type=$type.Groups[1].Value.Trim()} }
  }
  if ($trackInfo.Count -eq 0) { throw 'MP4Box could not identify the MP4 track IDs. Cannot safely select tracks.' }
  $audio=@();$subtitles=@()
  foreach ($track in $trackInfo) {
    $matches=@($mp4Streams | Where-Object { (Get-TrackNumber $_) -eq $track.Id } | Select-Object -First 1)
    $stream=if ($matches.Count -gt 0) {$matches[0]} else {$null}
    $lang=if ($stream -and $stream.tags -and $stream.tags.language) {[string]$stream.tags.language} else {'und'}
    $title=if ($stream -and $stream.tags -and $stream.tags.title) {[string]$stream.tags.title} else {''}
    $codec=if ($stream -and $stream.codec_name) {[string]$stream.codec_name} else {$track.Type}
    $forced=$false
    if($stream -and $stream.disposition -and [string]$stream.disposition.forced -eq '1'){$forced=$true}
    if($stream -and $stream.tags -and $stream.tags.forced -and [string]$stream.tags.forced -match '^(1|yes|true)$'){$forced=$true}
    $forcedLabel=if($forced){' (forced)'}else{''}
    $entry=@{Id=[int]$track.Id;Label="Track $($track.Id) | $lang | $codec$forcedLabel | $title"}
    if ($track.Type -match '^soun:' -or ($stream -and $stream.codec_type -eq 'audio')) {$audio+= $entry}
    if ($track.Type -match '^(text:|sbtl:|subt:|clcp:|subp:|wvtt:|stpp:)' -or ($stream -and $stream.codec_type -eq 'subtitle')) {$subtitles+= $entry}
  }
  $mkvAudioOptions=@(foreach ($entry in $mkvAudio) {
    $language=if ($entry.tags -and $entry.tags.language) {[string]$entry.tags.language} else {'und'}
    $title=if ($entry.tags -and $entry.tags.title) {[string]$entry.tags.title} else {''}
    $channels=if($entry.channels){"$($entry.channels) ch"}else{'unknown channels'}
    $codec=[string]$entry.codec_name
    @{Index=[int]$entry.index;Codec=$codec;Label="Index $($entry.index) | $codec | $channels | $language | $title"}
  })
  Set-Stage 'Preparing track selection' 4
  $result=@{Success=$true;MP4Rate=$mp4Rate;MKVRate=$mkvRate;ChapterCount=$chapters.Count;Audio=@($audio);Subtitles=@($subtitles);MkvAudio=@($mkvAudioOptions)}
  $result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $ResultFile -Encoding UTF8
  Set-Stage 'Completed' 5
  exit 0
} catch {
  @{Success=$false;Error=$_.Exception.Message} | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $ResultFile -Encoding UTF8
  Set-Stage 'Failed' 5
  exit 1
}
