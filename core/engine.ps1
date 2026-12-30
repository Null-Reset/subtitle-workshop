# 字幕工坊 · 核心引擎
# 本地 Whisper（whisper.cpp）与阿里云百炼 ASR 两条链路，输出同名 .srt，支持繁转简

$ErrorActionPreference = 'Stop'

$script:SubtitleAppRoot = Split-Path -Parent $PSScriptRoot

function Get-AppRoot {
    if ($script:SubtitleAppRoot) { return $script:SubtitleAppRoot }
    return (Split-Path -Parent $PSScriptRoot)
}

function Get-ToolPath {
    param([string]$Name, [string[]]$Extra = @())
    foreach ($p in $Extra) { if ($p -and (Test-Path -LiteralPath $p)) { return $p } }
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Get-Ffmpeg {
    $root = Get-AppRoot
    $extra = @( (Join-Path $root 'bin\ffmpeg\ffmpeg.exe') )
    # WinGet 安装的 ffmpeg：按目录模式匹配，避免硬编码用户名与版本号
    $wingetFf = Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages" -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like 'Gyan.FFmpeg*' } |
        ForEach-Object { Get-ChildItem $_.FullName -Directory -ErrorAction SilentlyContinue } |
        Where-Object { $_.Name -like 'ffmpeg-*' } |
        ForEach-Object { Join-Path $_.FullName 'bin\ffmpeg.exe' } |
        Where-Object { Test-Path -LiteralPath $_ } |
        Select-Object -First 1
    if ($wingetFf) { $extra += $wingetFf }
    return Get-ToolPath -Name 'ffmpeg.exe' -Extra $extra
}

function Get-Ffprobe {
    $ff = Get-Ffmpeg
    if (-not $ff) { return $null }
    $cand = Join-Path (Split-Path -Parent $ff) 'ffprobe.exe'
    if (Test-Path -LiteralPath $cand) { return $cand }
    return $null
}

function Get-MediaDuration {
    param([string]$Path)
    $probe = Get-Ffprobe
    if (-not $probe) { return 0 }
    try {
        $out = & $probe -v error -show_entries format=duration -of csv=p=0 -- $Path 2>$null
        $v = 0.0
        if ([double]::TryParse(($out | Select-Object -First 1), [ref]$v)) { return $v }
    } catch { }
    return 0
}

function Convert-ToWav16k {
    param([string]$InputPath, [string]$OutputPath, [string]$Ffmpeg)
    & $Ffmpeg -hide_banner -loglevel error -y -i $InputPath -vn -ac 1 -ar 16000 -c:a pcm_s16le $OutputPath 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $OutputPath)) {
        throw "音频提取失败：$([IO.Path]::GetFileName($InputPath))"
    }
}

function Split-ToMp3Chunks {
    param([string]$InputPath, [string]$OutDir, [string]$Ffmpeg, [int]$ChunkMinutes = 10)
    $pattern = Join-Path $OutDir 'chunk_%03d.mp3'
    & $Ffmpeg -hide_banner -loglevel error -y -i $InputPath -vn -ac 1 -ar 16000 -c:a libmp3lame -b:a 48k `
        -f segment -segment_time ($ChunkMinutes * 60) -reset_timestamps 1 $pattern 2>&1 | Out-Null
    $files = Get-ChildItem -LiteralPath $OutDir -Filter 'chunk_*.mp3' | Sort-Object Name
    if (-not $files) { throw '音频分片失败' }
    $list = @()
    for ($i = 0; $i -lt $files.Count; $i++) {
        $list += [pscustomobject]@{ Path = $files[$i].FullName; OffsetMs = [int]($i * $ChunkMinutes * 60000) }
    }
    return $list
}

function Invoke-WhisperLocal {
    param(
        [string]$WavPath,
        [string]$ModelPath,
        [string]$Language = 'zh',
        [int]$Threads = 0,
        [int]$MaxLen = 18,
        [string]$OutBase,
        [bool]$UseGpu = $true,
        [scriptblock]$OnProgress
    )
    $root = Get-AppRoot
    $cliCpu = Join-Path $root 'bin\whisper\whisper-cli.exe'
    $cliGpu = Join-Path $root 'bin\whisper-vulkan\main64.exe'
    if (-not (Test-Path -LiteralPath $ModelPath)) { throw "模型不存在：$ModelPath" }
    if (-not (Test-Path -LiteralPath $cliCpu)) { throw '缺少 whisper-cli.exe' }

    $isGpu = $false
    $cli = $cliCpu
    if ($UseGpu -and (Test-Path -LiteralPath $cliGpu)) {
        # 显存不足时 Vulkan 会退化成逐算子 CPU 回退，比纯 CPU 还慢，先检查空闲显存
        $freeMb = 0
        try { $freeMb = [int]((& nvidia-smi --query-gpu=memory.free --format=csv,noheader,nounits 2>$null) -split "`n")[0] } catch { }
        if ($freeMb -ge 3000) { $cli = $cliGpu; $isGpu = $true }
    }

    $argStr = '-m "{0}" -f "{1}" -l {2} -osrt -of "{3}" -ml {4} -sow --print-progress' -f `
        $ModelPath, $WavPath, $Language, $OutBase, $MaxLen
    if ($Threads -gt 0) { $argStr += " -t $Threads" }
    if ($isGpu) { $argStr += ' -dev 0' }

    $errFile = "$OutBase.err.txt"
    $outFile = "$OutBase.out.txt"
    $p = Start-Process -FilePath $cli -ArgumentList $argStr -RedirectStandardError $errFile `
        -RedirectStandardOutput $outFile -WindowStyle Hidden -PassThru

    $prev = -1
    while (-not $p.HasExited) {
        Start-Sleep -Milliseconds 400
        if ($OnProgress) {
            try {
                $txt = ''
                $fs = [IO.File]::Open($errFile, 'Open', 'Read', 'ReadWrite')
                try {
                    $len = $fs.Length
                    $from = [Math]::Max(0, $len - 4096)
                    $fs.Position = $from
                    $buf = New-Object byte[] ($len - $from)
                    [void]$fs.Read($buf, 0, $buf.Length)
                    $txt = [Text.Encoding]::UTF8.GetString($buf)
                } finally { $fs.Dispose() }
                if ($txt -match '(?s).*progress\s*=\s*(\d+)%') {
                    $pv = [int]$Matches[1]
                    if ($pv -ne $prev) { $prev = $pv; & $OnProgress ($pv / 100.0) }
                }
            } catch { }
        }
    }
    $p.WaitForExit()
    $srt = "$OutBase.srt"
    if (-not (Test-Path -LiteralPath $srt)) {
        if ($isGpu) {
            # GPU 失败（驱动/显存/着色器）→ 自动回落 CPU 重跑一次
            $cpuArgs = '-m "{0}" -f "{1}" -l {2} -osrt -of "{3}" -ml {4} -sow --print-progress' -f `
                $ModelPath, $WavPath, $Language, $OutBase, $MaxLen
            if ($Threads -gt 0) { $cpuArgs += " -t $Threads" }
            $p2 = Start-Process -FilePath $cliCpu -ArgumentList $cpuArgs -RedirectStandardError $errFile `
                -RedirectStandardOutput $outFile -WindowStyle Hidden -PassThru
            while (-not $p2.HasExited) {
                Start-Sleep -Milliseconds 400
                if ($OnProgress) {
                    try {
                        $txt = ''
                        $fs = [IO.File]::Open($errFile, 'Open', 'Read', 'ReadWrite')
                        try {
                            $len = $fs.Length
                            $from = [Math]::Max(0, $len - 4096)
                            $fs.Position = $from
                            $buf = New-Object byte[] ($len - $from)
                            [void]$fs.Read($buf, 0, $buf.Length)
                            $txt = [Text.Encoding]::UTF8.GetString($buf)
                        } finally { $fs.Dispose() }
                        if ($txt -match '(?s).*progress\s*=\s*(\d+)%') {
                            $pv = [int]$Matches[1]
                            if ($pv -ne $prev) { $prev = $pv; & $OnProgress ($pv / 100.0) }
                        }
                    } catch { }
                }
            }
            $p2.WaitForExit()
        }
        if (-not (Test-Path -LiteralPath $srt)) {
            $code = ''
            try { $code = [string]$p.ExitCode } catch { }
            $tail = ''
            try { $tail = ((Get-Content -LiteralPath $errFile -Tail 3 -Encoding UTF8) -join ' ') } catch { }
            throw "whisper 识别失败（退出码 $code）$tail"
        }
    }
    return $srt
}

# ---------------------------------------------------------------- 繁转简
function Initialize-T2S {
    param([string]$DataDir)
    if ($script:T2SReady) { return }
    $charMap = @{}
    $phraseMap = @{}
    $charFile = Join-Path $DataDir 'TSCharacters.txt'
    $phraseFile = Join-Path $DataDir 'TSPhrases.txt'

    if (Test-Path -LiteralPath $charFile) {
        foreach ($line in [IO.File]::ReadLines($charFile)) {
            if (-not $line -or $line.StartsWith('#')) { continue }
            $parts = $line.Split("`t")
            if ($parts.Count -lt 2) { continue }
            $key = $parts[0]
            $val = ($parts[1] -split ' ')[0]
            if ($key.Length -eq 1 -and $val.Length -ge 1 -and -not $charMap.ContainsKey($key)) {
                $charMap[$key] = $val[0]
            }
        }
    }
    if (Test-Path -LiteralPath $phraseFile) {
        foreach ($line in [IO.File]::ReadLines($phraseFile)) {
            if (-not $line -or $line.StartsWith('#')) { continue }
            $parts = $line.Split("`t")
            if ($parts.Count -lt 2) { continue }
            $key = $parts[0]
            $val = ($parts[1] -split ' ')[0]
            if ($key.Length -ge 2 -and $val.Length -ge 1) { $phraseMap[$key] = $val }
        }
    }
    $script:T2SChar = $charMap
    $script:T2SPhrase = $phraseMap
    $maxLen = 2
    foreach ($k in $phraseMap.Keys) { if ($k.Length -gt $maxLen) { $maxLen = $k.Length } }
    $script:T2SMaxLen = [Math]::Min($maxLen, 8)
    $script:T2SReady = $true
}

function Convert-T2S {
    param([string]$Text, [string]$DataDir)
    if (-not $script:T2SReady) {
        if (-not $DataDir) { $DataDir = Join-Path (Get-AppRoot) 'data' }
        Initialize-T2S -DataDir $DataDir
    }
    if (-not $Text) { return $Text }
    if ($script:T2SChar.Count -eq 0 -and $script:T2SPhrase.Count -eq 0) { return $Text }

    $sb = New-Object System.Text.StringBuilder
    $i = 0
    $n = $Text.Length
    while ($i -lt $n) {
        $matched = $false
        if ($script:T2SPhrase.Count -gt 0) {
            $max = [Math]::Min($script:T2SMaxLen, $n - $i)
            for ($l = $max; $l -ge 2; $l--) {
                $sub = $Text.Substring($i, $l)
                if ($script:T2SPhrase.ContainsKey($sub)) {
                    [void]$sb.Append($script:T2SPhrase[$sub])
                    $i += $l
                    $matched = $true
                    break
                }
            }
        }
        if ($matched) { continue }
        $ch = [string]$Text[$i]
        if ($script:T2SChar.ContainsKey($ch)) { [void]$sb.Append($script:T2SChar[$ch]) }
        else { [void]$sb.Append($ch) }
        $i++
    }
    return $sb.ToString()
}

function Convert-SubtitleFile {
    param(
        [string]$Path,
        [string]$DataDir
    )
    if (-not (Test-Path -LiteralPath $Path)) { throw "文件不存在：$Path" }
    $text = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
    $new = Convert-T2S -Text $text -DataDir $DataDir
    if ($new -ne $text) {
        [IO.File]::WriteAllText($Path, $new, (New-Object System.Text.UTF8Encoding($false)))
        return $true
    }
    return $false
}

# ---------------------------------------------------------------- SRT
function Format-SrtTime {
    param([int64]$Ms)
    if ($Ms -lt 0) { $Ms = 0 }
    $ts = [TimeSpan]::FromMilliseconds($Ms)
    return ('{0:00}:{1:00}:{2:00},{3:000}' -f [int][Math]::Floor($ts.TotalHours), $ts.Minutes, $ts.Seconds, $ts.Milliseconds)
}

function New-CuesFromWords {
    param(
        [object[]]$Words,
        [int64]$OffsetMs = 0,
        [int]$MaxChars = 18,
        [int]$MaxDurationMs = 6000,
        # 关键修复：上限太小会吞掉停顿后的字幕，改为 3 秒
        [int]$MaxGapMs = 3000
    )
    $cues = New-Object System.Collections.Generic.List[object]
    $buf = New-Object System.Collections.Generic.List[string]
    $start = [int64]-1
    $lastEnd = [int64]0

    foreach ($w in $Words) {
        $b = [int64]$w.begin_time + $OffsetMs
        $e = [int64]$w.end_time + $OffsetMs
        $t = [string]$w.text
        $p = [string]$w.punctuation
        if (-not $t) { continue }

        if ($start -lt 0) { $start = $b }
        $projLen = (($buf -join '').Length) + $t.Length
        $projDur = $e - $start
        $gap = if ($buf.Count -gt 0) { $b - $lastEnd } else { 0 }

        if ($buf.Count -gt 0 -and ($projLen -gt $MaxChars -or $projDur -gt $MaxDurationMs -or $gap -gt $MaxGapMs)) {
            $text = (($buf -join '').Trim()).TrimStart('，', '。', '、', ',', '.', ' ', '！', '？')
            if ($text) {
                $endMs = $lastEnd
                if ($endMs -le $start) { $endMs = $start + 800 }
                $cues.Add([pscustomobject]@{ Start = [int64]$start; End = [int64]$endMs; Text = $text })
            }
            $buf.Clear()
            $start = $b
        }
        $buf.Add($t + $p)
        $lastEnd = $e

        if ($p -and ('。！？!?；;…' -contains $p)) {
            $text = (($buf -join '').Trim()).TrimStart('，', '。', '、', ',', '.', ' ', '！', '？')
            if ($text) {
                $endMs = $lastEnd
                if ($endMs -le $start) { $endMs = $start + 800 }
                $cues.Add([pscustomobject]@{ Start = [int64]$start; End = [int64]$endMs; Text = $text })
            }
            $buf.Clear()
            $start = [int64]-1
        }
    }
    if ($buf.Count -gt 0 -and $start -ge 0) {
        $text = (($buf -join '').Trim()).TrimStart('，', '。', '、', ',', '.', ' ', '！', '？')
        if ($text) {
            $endMs = $lastEnd
            if ($endMs -le $start) { $endMs = $start + 800 }
            $cues.Add([pscustomobject]@{ Start = [int64]$start; End = [int64]$endMs; Text = $text })
        }
    }
    return $cues.ToArray()
}

function Get-SrtText {
    param([object[]]$Cues)
    $sb = New-Object System.Text.StringBuilder
    $i = 1
    foreach ($c in $Cues) {
        [void]$sb.AppendLine([string]$i)
        [void]$sb.AppendLine((Format-SrtTime $c.Start) + ' --> ' + (Format-SrtTime $c.End))
        [void]$sb.AppendLine($c.Text)
        [void]$sb.AppendLine()
        $i++
    }
    return $sb.ToString()
}

function Write-Srt {
    param([object[]]$Cues, [string]$Path)
    [IO.File]::WriteAllText($Path, (Get-SrtText -Cues $Cues), (New-Object System.Text.UTF8Encoding($false)))
}

function Write-SrtText {
    param([string]$Text, [string]$Path)
    [IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

# ---------------------------------------------------------------- 百炼
. (Join-Path $PSScriptRoot 'filetrans.ps1')

function Invoke-BailianAsr {
    param(
        [string]$AudioPath,
        [string]$ApiKey,
        [string]$Model = 'qwen-audio-3.1-asr-flash',
        [string]$Endpoint = 'https://dashscope.aliyuncs.com/api/v1/services/aigc/multimodal-generation/generation',
        [string]$Format = 'mp3',
        [int]$SampleRate = 16000
    )
    $bytes = [IO.File]::ReadAllBytes($AudioPath)
    $mime = if ($Format -eq 'wav') { 'audio/wav' } elseif ($Format -eq 'mp3') { 'audio/mpeg' } else { "audio/$Format" }
    $dataUri = "data:$mime;base64," + [Convert]::ToBase64String($bytes)
    if ($dataUri.Length -gt 13MB) { throw '单个音频分片超过接口体积上限' }

    $body = @{
        model      = $Model
        input      = @{ messages = @(@{ role = 'user'; content = @(@{ type = 'input_audio'; input_audio = @{ data = $dataUri } }) }) }
        parameters = @{ format = $Format; sample_rate = "$SampleRate" }
    } | ConvertTo-Json -Depth 12 -Compress

    $headers = @{ Authorization = "Bearer $ApiKey"; 'X-DashScope-SSE' = 'disable' }
    try {
        $resp = Invoke-RestMethod -Uri $Endpoint -Method Post -Headers $headers -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 600
    } catch {
        $detail = ''
        try { $detail = $_.ErrorDetails.Message } catch { }
        throw "百炼接口调用失败：$($_.Exception.Message) $detail"
    }
    if (-not $resp.output) { throw '百炼返回为空' }

    $words = @()
    # 关键修复：sentence 是数组，必须全部展开，不能只取 [0]
    $sentences = @()
    if ($resp.output.sentences) {
        $sentences = @($resp.output.sentences)
    } elseif ($resp.output.sentence) {
        $sentences = @($resp.output.sentence)
    }
    foreach ($s in $sentences) {
        if ($s.words) { $words += @($s.words) }
    }
    if ($words.Count -eq 0) { throw '百炼返回为空，未识别到语音' }
    return [pscustomobject]@{ Words = $words; Text = [string]$resp.output.text }
}

# ---------------------------------------------------------------- 主流程
function Convert-VideoToSrt {
    param(
        [string]$VideoPath,
        [hashtable]$Config,
        [scriptblock]$OnProgress
    )
    $root = Get-AppRoot
    $ff = Get-Ffmpeg
    if (-not $ff) { throw '未找到 ffmpeg' }

    $dir = Split-Path -Parent $VideoPath
    $base = [IO.Path]::GetFileNameWithoutExtension($VideoPath)
    $srtOut = Join-Path $dir ($base + '.srt')

    if ($Config.skipExisting -and (Test-Path -LiteralPath $srtOut)) {
        $msg = '已有字幕，跳过'
        if ($Config.simplified) {
            try { if (Convert-SubtitleFile -Path $srtOut -DataDir (Join-Path $PSScriptRoot '..\data')) { $msg = '已有字幕，已转简体' } } catch { }
        }
        return [pscustomobject]@{ Status = 'skipped'; Srt = $srtOut; Message = $msg }
    }

    $work = Join-Path ([IO.Path]::GetTempPath()) ('sub_' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Force -Path $work | Out-Null
    try {
        $srtText = $null
        $resultMessage = '完成'
        if ($Config.engine -eq 'api') {
            if (-not $Config.apiKey) { throw '未配置百炼 API Key' }
            if ([string]$Config.apiModel -like '*-filetrans') {
                # filetrans：整段抽取音频，OSS 仅作临时 URL 中转，不切片、不上传视频。
                $audio = Join-Path $work 'audio.mp3'
                if ($OnProgress) { & $OnProgress 0.01 }
                Convert-ToMp3Audio -InputPath $VideoPath -OutputPath $audio -Ffmpeg $ff
                $endpoint = [string]$Config.fileTransEndpoint
                if (-not $endpoint) { $endpoint = 'https://dashscope.aliyuncs.com/api/v1/services/audio/asr/transcription' }
                $deleteAfter = $true
                if ($Config.ContainsKey('ossDeleteAfter')) { $deleteAfter = [bool]$Config.ossDeleteAfter }
                $r = Invoke-FileTransAsr -AudioPath $audio -ApiKey $Config.apiKey -Model $Config.apiModel -Endpoint $endpoint `
                    -OssEndpoint $Config.ossEndpoint -OssBucket $Config.ossBucket -OssAccessKeyId $Config.ossAccessKeyId `
                    -OssAccessKeySecret $Config.ossAccessKeySecret -OssPrefix $Config.ossPrefix -DeleteAfter $deleteAfter `
                    -Language $Config.language -MaxChars ([int]$Config.maxChars) -OnProgress $OnProgress
                $srtText = Get-SrtText -Cues $r.Cues
                if ($r.Usage) {
                    $resultMessage = "完成 · 输入 $($r.Usage.input_tokens) / 输出 $($r.Usage.output_tokens) token"
                }
            }
            else {
                $chunks = Split-ToMp3Chunks -InputPath $VideoPath -OutDir $work -Ffmpeg $ff -ChunkMinutes ([int]$Config.apiChunkMinutes)
                $allWords = @()
                $total = $chunks.Count
                for ($i = 0; $i -lt $total; $i++) {
                    if ($OnProgress) { & $OnProgress (($i / [double]$total) * 0.95) }
                    $r = Invoke-BailianAsr -AudioPath $chunks[$i].Path -ApiKey $Config.apiKey -Model $Config.apiModel `
                        -Endpoint $Config.apiEndpoint -Format 'mp3' -SampleRate 16000
                    foreach ($w in $r.Words) {
                        $allWords += [pscustomobject]@{
                            begin_time  = [int64]$w.begin_time + $chunks[$i].OffsetMs
                            end_time    = [int64]$w.end_time + $chunks[$i].OffsetMs
                            text        = [string]$w.text
                            punctuation = [string]$w.punctuation
                        }
                    }
                }
                if ($allWords.Count -eq 0) { throw '接口未返回时间戳，无法生成字幕' }
                $cues = New-CuesFromWords -Words $allWords -MaxChars ([int]$Config.maxChars)
                $srtText = Get-SrtText -Cues $cues
            }
        }
        else {
            $wav = Join-Path $work 'audio.wav'
            if ($OnProgress) { & $OnProgress 0.02 }
            Convert-ToWav16k -InputPath $VideoPath -OutputPath $wav -Ffmpeg $ff
            $outBase = Join-Path $work 'out'
            $outerCb = $OnProgress
            $cb = {
                param($p)
                if ($outerCb) { & $outerCb (0.05 + $p * 0.93) }
            }.GetNewClosure()
            $useGpu = $true
            if ($Config.ContainsKey('useGpu')) { $useGpu = [bool]$Config.useGpu }
            $srt = Invoke-WhisperLocal -WavPath $wav -ModelPath $Config.modelPath -Language $Config.language `
                -Threads ([int]$Config.threads) -MaxLen ([int]$Config.maxChars) -OutBase $outBase -UseGpu $useGpu -OnProgress $cb
            $srtText = [IO.File]::ReadAllText($srt, [Text.Encoding]::UTF8)
        }

        if ($Config.simplified) {
            $srtText = Convert-T2S -Text $srtText -DataDir (Join-Path $root 'data')
        }
        Write-SrtText -Text $srtText -Path $srtOut
        if ($OnProgress) { & $OnProgress 1.0 }
        return [pscustomobject]@{ Status = 'done'; Srt = $srtOut; Message = $resultMessage }
    }
    finally {
        try { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue } catch { }
    }
}
