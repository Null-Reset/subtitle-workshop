# 字幕工坊 · OSS 临时音频 + 百炼 filetrans 异步识别
# 由 engine.ps1 加载；不上传原视频，OSS 仅保存识别所需的 MP3。

function Convert-ToMp3Audio {
    param([string]$InputPath, [string]$OutputPath, [string]$Ffmpeg)
    & $Ffmpeg -hide_banner -loglevel error -y -i $InputPath -vn -ac 1 -ar 16000 -c:a libmp3lame -b:a 48k $OutputPath 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $OutputPath)) { throw '音频抽取失败' }
}

function Get-OssSignature {
    param([string]$Secret, [string]$Text)
    $hmac = New-Object System.Security.Cryptography.HMACSHA1 (, [Text.Encoding]::UTF8.GetBytes($Secret))
    try { return [Convert]::ToBase64String($hmac.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text))) }
    finally { $hmac.Dispose() }
}

function Get-OssObjectUrl {
    param([string]$Endpoint, [string]$Bucket, [string]$ObjectName)
    $hostName = $Endpoint.Trim().TrimEnd('/')
    if ($hostName -match '^https?://') { $hostName = ([uri]$hostName).Host }
    $escaped = (($ObjectName -split '/') | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
    return "https://$Bucket.$hostName/$escaped"
}

function Get-OssResource([string]$Bucket, [string]$ObjectName) {
    return "/$Bucket/$ObjectName"
}

function Send-OssAudio {
    param(
        [string]$AudioPath, [string]$Endpoint, [string]$Bucket, [string]$ObjectName,
        [string]$AccessKeyId, [string]$AccessKeySecret
    )
    $url = Get-OssObjectUrl -Endpoint $Endpoint -Bucket $Bucket -ObjectName $ObjectName
    $resource = Get-OssResource -Bucket $Bucket -ObjectName $ObjectName
    $bytes = [IO.File]::ReadAllBytes($AudioPath)
    $lastError = $null
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        try {
            $date = [DateTime]::UtcNow.ToString('r')
            $contentType = 'audio/mpeg'
            $toSign = "PUT`n`n$contentType`n$date`n$resource"
            $sig = Get-OssSignature -Secret $AccessKeySecret -Text $toSign
            $request = @{
                Uri = $url; Method = 'Put'; Body = $bytes; ContentType = $contentType; TimeoutSec = 600
                Headers = @{ Authorization = "OSS ${AccessKeyId}:$sig"; Date = $date }
            }
            if ($PSVersionTable.PSVersion.Major -lt 6) { $request.UseBasicParsing = $true }
            $resp = Invoke-WebRequest @request
            if ([int]$resp.StatusCode -notin @(200, 201)) {
                $detail = [string]$resp.Content
                if ($detail.Length -gt 800) { $detail = $detail.Substring(0, 800) }
                throw "OSS 上传失败（HTTP $([int]$resp.StatusCode)）：$detail"
            }
            return
        } catch {
            $lastError = $_
            if ($attempt -lt 3) { Start-Sleep -Seconds (2 * $attempt) }
        }
    }
    throw "OSS 上传失败：$($lastError.Exception.Message)"
}

function Get-OssSignedAudioUrl {
    param(
        [string]$Endpoint, [string]$Bucket, [string]$ObjectName,
        [string]$AccessKeyId, [string]$AccessKeySecret, [int]$ValidHours = 6
    )
    $expires = [DateTimeOffset]::UtcNow.AddHours($ValidHours).ToUnixTimeSeconds()
    $resource = Get-OssResource -Bucket $Bucket -ObjectName $ObjectName
    $toSign = "GET`n`n`n$expires`n$resource"
    $sig = Get-OssSignature -Secret $AccessKeySecret -Text $toSign
    $base = Get-OssObjectUrl -Endpoint $Endpoint -Bucket $Bucket -ObjectName $ObjectName
    return $base + '?OSSAccessKeyId=' + [uri]::EscapeDataString($AccessKeyId) +
        '&Expires=' + $expires + '&Signature=' + [uri]::EscapeDataString($sig)
}

function Remove-OssAudio {
    param(
        [string]$Endpoint, [string]$Bucket, [string]$ObjectName,
        [string]$AccessKeyId, [string]$AccessKeySecret
    )
    $url = Get-OssObjectUrl -Endpoint $Endpoint -Bucket $Bucket -ObjectName $ObjectName
    $resource = Get-OssResource -Bucket $Bucket -ObjectName $ObjectName
    $date = [DateTime]::UtcNow.ToString('r')
    $toSign = "DELETE`n`n`n$date`n$resource"
    $sig = Get-OssSignature -Secret $AccessKeySecret -Text $toSign
    try {
        $request = @{
            Uri = $url; Method = 'Delete'; TimeoutSec = 60
            Headers = @{ Authorization = "OSS ${AccessKeyId}:$sig"; Date = $date }
        }
        if ($PSVersionTable.PSVersion.Major -lt 6) { $request.UseBasicParsing = $true }
        $resp = Invoke-WebRequest @request
        if ([int]$resp.StatusCode -ne 204) { throw "OSS 临时音频删除失败（HTTP $([int]$resp.StatusCode)）" }
    } catch {
        $status = 0
        try { $status = [int]$_.Exception.Response.StatusCode } catch { }
        if ($status -ne 404) { throw }
    }
}

function New-CuesFromSentences {
    param([object[]]$Sentences, [int]$MaxChars = 18)
    $cues = New-Object System.Collections.Generic.List[object]
    foreach ($sentence in ($Sentences | Sort-Object { [int64]$_.begin_time })) {
        $words = @($sentence.words)
        if ($words.Count -gt 0) {
            foreach ($cue in @(New-CuesFromWords -Words $words -MaxChars $MaxChars -MaxGapMs 3000)) {
                $cues.Add($cue)
            }
            continue
        }

        # 没有词级时间戳时按句长时间比例切分，保证文本不丢失。
        $text = ([string]$sentence.text).Trim()
        if (-not $text) { continue }
        $parts = New-Object System.Collections.Generic.List[string]
        while ($text.Length -gt $MaxChars) {
            $cut = $MaxChars
            $punctuation = $text.Substring(0, $MaxChars + 1)
            $pos = $punctuation.LastIndexOfAny([char[]]'，。！？；、,.!?;')
            if ($pos -ge [Math]::Floor($MaxChars * 0.55)) { $cut = $pos + 1 }
            $parts.Add($text.Substring(0, $cut))
            $text = $text.Substring($cut)
        }
        if ($text) { $parts.Add($text) }
        $begin = [int64]$sentence.begin_time
        $duration = [Math]::Max(800, [int64]$sentence.end_time - $begin)
        $totalChars = ($parts | ForEach-Object { $_.Length } | Measure-Object -Sum).Sum
        $cursor = $begin
        for ($i = 0; $i -lt $parts.Count; $i++) {
            $end = if ($i -eq $parts.Count - 1) { [int64]$sentence.end_time } else { $cursor + [int64]($duration * $parts[$i].Length / $totalChars) }
            if ($end -le $cursor) { $end = $cursor + 800 }
            $cues.Add([pscustomobject]@{ Start = $cursor; End = $end; Text = $parts[$i] })
            $cursor = $end
        }
    }
    return $cues.ToArray()
}

function Invoke-FileTransAsr {
    param(
        [string]$AudioPath,
        [string]$ApiKey,
        [string]$Model = 'qwen-audio-3.1-asr-flash-filetrans',
        [string]$Endpoint = 'https://dashscope.aliyuncs.com/api/v1/services/audio/asr/transcription',
        [string]$OssEndpoint,
        [string]$OssBucket,
        [string]$OssAccessKeyId,
        [string]$OssAccessKeySecret,
        [string]$OssPrefix = 'subtitle-temp',
        [bool]$DeleteAfter = $true,
        [string]$Language = 'auto',
        [int]$MaxChars = 18,
        [scriptblock]$OnProgress
    )
    foreach ($item in @(
        @('OSS Endpoint', $OssEndpoint), @('OSS Bucket', $OssBucket),
        @('OSS AccessKeyId', $OssAccessKeyId), @('OSS AccessKeySecret', $OssAccessKeySecret)
    )) { if (-not $item[1]) { throw "未配置 $($item[0])" } }

    $objectName = $OssPrefix.Trim('/') + '/' + [DateTime]::UtcNow.ToString('yyyyMMdd') + '/' + [Guid]::NewGuid().ToString('N') + '.mp3'
    $uploaded = $false
    $queryUri = $null
    try {
        if ($OnProgress) { & $OnProgress 0.03 }
        Send-OssAudio -AudioPath $AudioPath -Endpoint $OssEndpoint -Bucket $OssBucket -ObjectName $objectName `
            -AccessKeyId $OssAccessKeyId -AccessKeySecret $OssAccessKeySecret
        $uploaded = $true
        $audioUrl = Get-OssSignedAudioUrl -Endpoint $OssEndpoint -Bucket $OssBucket -ObjectName $objectName `
            -AccessKeyId $OssAccessKeyId -AccessKeySecret $OssAccessKeySecret
        if ($OnProgress) { & $OnProgress 0.10 }

        $parameters = @{}
        if ($Language -and $Language -ne 'auto') { $parameters.language_hints = @($Language) }
        $body = @{ model = $Model; input = @{ file_urls = @($audioUrl) }; parameters = $parameters } | ConvertTo-Json -Depth 10 -Compress
        try {
            $submit = Invoke-RestMethod -Uri $Endpoint -Method Post -TimeoutSec 120 `
                -Headers @{ Authorization = "Bearer $ApiKey"; 'X-DashScope-Async' = 'enable' } `
                -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body))
        } catch {
            $detail = ''
            try { $detail = $_.ErrorDetails.Message } catch { }
            throw "filetrans 提交失败：$($_.Exception.Message) $detail"
        }
        $taskId = [string]$submit.output.task_id
        if (-not $taskId) { throw "filetrans 未返回任务 ID：$($submit | ConvertTo-Json -Depth 6 -Compress)" }
        if ($Endpoint -notmatch '/services/audio/asr/transcription$') { throw 'filetrans 接口地址必须以 /services/audio/asr/transcription 结尾' }
        $queryUri = $Endpoint -replace '/services/audio/asr/transcription$', "/tasks/$taskId"
        if ($OnProgress) { & $OnProgress 0.14 }

        $watch = [Diagnostics.Stopwatch]::StartNew()
        $task = $null
        while ($true) {
            Start-Sleep -Seconds 3
            try {
                $task = Invoke-RestMethod -Uri $queryUri -Method Get -Headers @{ Authorization = "Bearer $ApiKey" } -TimeoutSec 60
            } catch {
                if ($watch.Elapsed.TotalMinutes -gt 120) { throw }
                continue
            }
            $status = [string]$task.output.task_status
            if ($status -eq 'SUCCEEDED') { break }
            if ($status -in @('FAILED', 'UNKNOWN')) {
                throw "filetrans 识别失败：$($task.output.code) $($task.output.message)"
            }
            if ($watch.Elapsed.TotalMinutes -gt 120) { throw 'filetrans 等待超过 120 分钟，任务已停止本地轮询' }
            if ($OnProgress) { & $OnProgress ([Math]::Min(0.88, 0.14 + $watch.Elapsed.TotalMinutes / 40)) }
        }

        $result = @($task.output.results)[0]
        if (-not $result -or $result.subtask_status -ne 'SUCCEEDED' -or -not $result.transcription_url) {
            throw "filetrans 子任务失败：$($result.code) $($result.message)"
        }
        if ($OnProgress) { & $OnProgress 0.92 }
        $transcription = Invoke-RestMethod -Uri ([string]$result.transcription_url) -Method Get -TimeoutSec 180
        $sentences = @()
        foreach ($track in @($transcription.transcripts)) {
            if ($track.sentences) { $sentences += @($track.sentences) }
        }
        if ($sentences.Count -eq 0) { throw '识别完成，但没有返回语音句子；纯静音或无人声音频无法生成字幕' }
        $cues = New-CuesFromSentences -Sentences $sentences -MaxChars $MaxChars
        if ($cues.Count -eq 0) { throw '识别结果未能生成有效字幕' }
        if ($OnProgress) { & $OnProgress 0.98 }
        return [pscustomobject]@{ Cues = $cues; Usage = $task.usage; TaskId = $taskId }
    }
    finally {
        if ($uploaded -and $DeleteAfter) {
            try {
                Remove-OssAudio -Endpoint $OssEndpoint -Bucket $OssBucket -ObjectName $objectName `
                    -AccessKeyId $OssAccessKeyId -AccessKeySecret $OssAccessKeySecret
            } catch { Write-Warning $_.Exception.Message }
        }
    }
}
