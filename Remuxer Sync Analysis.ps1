# Audio analysis adapted from the contributed MV-HEVC Remuxer. Decoded samples are temporary, not written to final MP4.
function Initialize-SyncAnalyzer {
    if ('RemuxerAudioSync' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.IO;
public sealed class RemuxerSyncMatch {
    public double DelayMs, Correlation, Margin;
    public bool Confident;
    public string Reason;
}
public static class RemuxerAudioSync {
    // 10 ms RMS envelopes tolerate codec and level differences while retaining event timing.
    static double[] Envelope(string path) {
        byte[] bytes = File.ReadAllBytes(path);
        double[] result = new double[bytes.Length / 160]; // 8 kHz, s16le mono, 80 samples/bin
        for (int i = 0; i < result.Length; i++) {
            double sum = 0;
            for (int j = 0; j < 80; j++) {
                int k = i * 160 + j * 2;
                double sample = (short)(bytes[k] | (bytes[k + 1] << 8)) / 32768.0;
                sum += sample * sample;
            }
            result[i] = Math.Sqrt(sum / 80);
        }
        return result;
    }
    public static RemuxerSyncMatch Compare(string referencePath, string candidatePath) {
        double[] a = Envelope(referencePath), b = Envelope(candidatePath);
        var match = new RemuxerSyncMatch { Reason = "Not enough decoded audio" };
        const int count = 2000, radius = 500; // 20 seconds; search +/-5 seconds
        if (a.Length < count || b.Length < count + radius * 2) return match;
        double sumA = 0, sqA = 0;
        for (int i = 0; i < count; i++) { sumA += a[i]; sqA += a[i] * a[i]; }
        double varA = sqA - sumA * sumA / count;
        if (sqA / count < 1e-8 || varA < 1e-8) {
            match.Reason = "Silent or nearly constant reference"; return match;
        }
        double best = -1;
        int bestOffset = 0;
        double[] scores = new double[radius * 2 + 1];
        for (int offset = 0; offset <= radius * 2; offset++) {
            double sumB = 0, sqB = 0, dot = 0;
            for (int i = 0; i < count; i++) {
                double v = b[i + offset]; sumB += v; sqB += v * v; dot += a[i] * v;
            }
            double varB = sqB - sumB * sumB / count;
            double score = varB > 1e-8 ? (dot - sumA * sumB / count) / Math.Sqrt(varA * varB) : 0;
            scores[offset] = score;
            if (score > best) { best = score; bestOffset = offset; }
        }
        double second = -1;
        for (int i = 0; i < scores.Length; i++)
            if (Math.Abs(i - bestOffset) >= 20) second = Math.Max(second, scores[i]);
        match.DelayMs = (bestOffset - radius) * 10;
        match.Correlation = best;
        match.Margin = best - second;
        match.Confident = best >= 0.65 && match.Margin >= 0.08 && bestOffset > 10 && bestOffset < radius * 2 - 10;
        match.Reason = match.Confident ? "Distinct matching audio pattern" : "Weak, ambiguous, or search-boundary match";
        return match;
    }
}
'@
}

function Decode-SyncSample([string]$ffmpeg,[string]$source,[int]$index,[double]$start,[double]$length,[string]$output,[double]$inputOrigin=0) {
    $culture = [System.Globalization.CultureInfo]::InvariantCulture
    $startText = $start.ToString('0.000000',$culture)
    $lengthText = $length.ToString('0.000000',$culture)
    $seekText = ([Math]::Max(0,$start-$inputOrigin)).ToString('0.000000',$culture)
    # Seek relative to the input origin: FFmpeg's accurate-seek trimming adds that origin.
    # Preserve absolute timestamps, then pad/drop gaps/overlaps without simulating a rate change.
    $filter = "aformat=channel_layouts=mono,aresample=8000,asetpts=PTS-$startText/TB,aresample=async=1:first_pts=0,atrim=duration=$lengthText"
    $arguments = @('-hide_banner','-nostdin','-v','error','-y','-copyts','-ss',$seekText,'-i',$source,
        '-map',"0:$index",'-vn','-sn','-dn','-af',$filter,'-t',$lengthText,'-ac','1','-ar','8000','-c:a','pcm_s16le','-f','s16le',$output)
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo.FileName = $ffmpeg
    $process.StartInfo.Arguments = (($arguments | ForEach-Object { QuoteArg ([string]$_) }) -join ' ')
    $process.StartInfo.UseShellExecute = $false
    $process.StartInfo.CreateNoWindow = $true
    $process.StartInfo.RedirectStandardOutput = $true
    $process.StartInfo.RedirectStandardError = $true
    try {
        if (-not $process.Start()) { throw 'Could not start FFmpeg sample decoder.' }
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        $timer = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not $process.WaitForExit(250)) {
            Progress 'Comparing decoded audio alignment' $script:stageFraction
            if ($timer.Elapsed.TotalSeconds -gt 90) { $process.Kill(); $process.WaitForExit(); throw 'Audio sample decode timed out.' }
        }
        [System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]@($stdout,$stderr))
        if ($process.ExitCode -ne 0) { throw "Audio sample decode failed: $($stderr.Result)" }
        if ($stderr.Result) { throw "Audio sample decoder reported errors: $($stderr.Result)" }
        if (-not (Test-Path -LiteralPath $output) -or (Get-Item -LiteralPath $output).Length -lt [int]($length * 16000)) {
            throw 'Audio sample ended early; cannot compare this point reliably.'
        }
    } finally { $process.Dispose() }
}

function Test-AudioAlignment([string]$original,[int]$referenceIndex,[string]$remux,[int]$newIndex,[double]$videoStart,[double]$duration,[string]$ffmpeg,[string]$reportPath,[double]$referenceOrigin=0,[double]$candidateOrigin=0) {
    $results = New-Object 'System.Collections.Generic.List[object]'
    $status = 'INCONCLUSIVE'
    $reason = 'Fewer than three confident audio matches; manual sync check required.'
    try {
        Initialize-SyncAnalyzer
        if ($duration -lt 60 -or [double]::IsNaN($duration) -or [double]::IsInfinity($duration)) {
            throw 'Video duration is unknown or too short for five separated sample points.'
        }
        $sampleNumber = 0
        foreach ($fraction in @(0.1,0.3,0.5,0.7,0.9)) {
            $sampleNumber++
            $script:stageFraction = ($sampleNumber - 1) / 5.0
            $time = $videoStart + [Math]::Max(15,[Math]::Min($duration - 15,$duration * $fraction))
            $referenceFile = Join-Path $script:tempDir 'sync_reference.pcm'
            $candidateFile = Join-Path $script:tempDir 'sync_candidate.pcm'
            try {
                Decode-SyncSample $ffmpeg $original $referenceIndex ($time - 10) 20 $referenceFile $referenceOrigin
                Decode-SyncSample $ffmpeg $remux $newIndex ($time - 15) 30 $candidateFile $candidateOrigin
                $match = [RemuxerAudioSync]::Compare($referenceFile,$candidateFile)
                $row = [pscustomobject]@{ TimeSeconds=$time; DelayMs=$match.DelayMs; Correlation=$match.Correlation; Margin=$match.Margin; Confident=$match.Confident; Detail=$match.Reason }
            } catch {
                $row = [pscustomobject]@{ TimeSeconds=$time; DelayMs=$null; Correlation=$null; Margin=$null; Confident=$false; Detail=$_.Exception.Message }
            }
            $results.Add($row)
            Say ("SYNC at {0}: delay={1} ms, correlation={2:N3}, confident={3}; {4}" -f (DurationText ($time-$videoStart)),$row.DelayMs,$row.Correlation,$row.Confident,$row.Detail)
        }
        $confident = @($results | Where-Object { $_.Confident })
        $outOfSync = @($confident | Where-Object { [Math]::Abs($_.DelayMs) -gt 80 })
        if ($outOfSync.Count -gt 0) {
            $status = 'MISMATCH'
            $reason = 'A confident sample exceeds the 80 ms offset tolerance. Output retained in the work folder; no timing correction was applied.'
        } elseif ($confident.Count -ge 3) {
            $range = ($confident | Measure-Object DelayMs -Maximum -Minimum)
            if (($range.Maximum - $range.Minimum) -gt 60) {
                $status = 'MISMATCH'
                $reason = 'Confident samples vary by more than 60 ms, suggesting drift or an edit difference. Output retained in the work folder.'
            } else {
                $status = 'MATCH'
                $reason = 'At least three confident samples are within 80 ms, with at most 60 ms variation. Unsampled sections and hardware playback still need checking.'
            }
        }
    } catch { $reason = $_.Exception.Message }
    $report = [pscustomobject]@{
        Status=$status; Detail=$reason; ReferenceFile=$original; ReferenceStream=$referenceIndex
        CandidateFile=$remux; CandidateStream=$newIndex; SearchRadiusSeconds=5; OffsetToleranceMs=80; DriftToleranceMs=60
        PositiveDelayMeans='Replacement audio plays later than original audio'
        Limitation='Compares decoded audio on the container timeline, assuming original audio is synced. Does not verify lip sync, Atmos objects, unsampled edits, or hardware bitstream playback.'
        Samples=$results.ToArray()
    }
    [System.IO.File]::WriteAllText($reportPath,($report | ConvertTo-Json -Depth 6),[System.Text.UTF8Encoding]::new($false))
    Say "AUDIO ALIGNMENT $status : $reason"
    Say "Audio alignment report: $reportPath"
    return $report
}
