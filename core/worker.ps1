# 字幕工坊 · 后台任务进程（并发调度）
# 由 GUI 以无窗口方式启动：pwsh -File worker.ps1 -Job job.json
param([Parameter(Mandatory = $true)][string]$Job)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'engine.ps1')

$jobData = Get-Content -LiteralPath $Job -Raw -Encoding UTF8 | ConvertFrom-Json
$logFile = [string]$jobData.log
$cancelFile = "$Job.cancel"
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Write-Event {
    param([hashtable]$Data)
    [IO.File]::AppendAllText($logFile, (($Data | ConvertTo-Json -Compress -Depth 5) + "`n"), $utf8)
}

$cfg = @{
    engine          = [string]$jobData.config.engine
    modelPath       = [string]$jobData.config.modelPath
    language        = [string]$jobData.config.language
    threads         = [int]$jobData.config.threads
    useGpu          = [bool]$jobData.config.useGpu
    simplified      = [bool]$jobData.config.simplified
    skipExisting    = [bool]$jobData.config.skipExisting
    maxChars        = [int]$jobData.config.maxChars
    apiKey          = [string]$jobData.config.apiKey
    apiModel        = [string]$jobData.config.apiModel
    apiEndpoint     = [string]$jobData.config.apiEndpoint
    apiChunkMinutes = [int]$jobData.config.apiChunkMinutes
    fileTransEndpoint = [string]$jobData.config.fileTransEndpoint
    ossEndpoint     = [string]$jobData.config.ossEndpoint
    ossBucket       = [string]$jobData.config.ossBucket
    ossAccessKeyId  = [string]$jobData.config.ossAccessKeyId
    ossAccessKeySecret = [string]$jobData.config.ossAccessKeySecret
    ossPrefix       = [string]$jobData.config.ossPrefix
    ossDeleteAfter  = [bool]$jobData.config.ossDeleteAfter
}

$items = @($jobData.items)
$cores = [Environment]::ProcessorCount
$ramGb = 0
try {
    $ramGb = [Math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB, 1)
} catch { }

# 并发数：0 = 自动（GPU 按显存，CPU 按核心数与内存）
$conc = [int]$jobData.concurrency
if ($conc -le 0) {
    if ($cfg.useGpu) {
        $vram = 0
        try { $vram = [int]((& nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>$null) -split "`n")[0] } catch { }
        if ($vram -gt 0) { $conc = [Math]::Max(1, [Math]::Floor(($vram - 1200) / 1500)) }
        else { $conc = 2 }
        $conc = [Math]::Min($conc, 4)
    } else {
        $conc = [Math]::Max(1, [Math]::Floor($cores / 4))
        if ($ramGb -gt 0) { $conc = [Math]::Min($conc, [Math]::Floor($ramGb / 2.5)) }
        $conc = [Math]::Min($conc, 6)
    }
    $conc = [Math]::Min($conc, [Math]::Max(1, $items.Count))
}
$conc = [Math]::Min($conc, [Math]::Max(1, $items.Count))

# 每任务线程数：未手动指定时按并发均分核心
if ($cfg.threads -le 0) {
    $cfg.threads = [Math]::Max(2, [Math]::Floor($cores / $conc))
}

Write-Event @{ conc = $conc; threads = $cfg.threads; total = $items.Count }

$cfgFile = "$Job.config.json"
[IO.File]::WriteAllText($cfgFile, ($cfg | ConvertTo-Json -Depth 5), $utf8)

$oneScript = Join-Path $PSScriptRoot 'convert-one.ps1'
$pwsh = (Get-Process -Id $PID).Path
if (-not $pwsh) { $pwsh = 'powershell.exe' }

$nextIndex = 0
$running = @{}   # index -> @{ proc; log; pos }
$done = 0; $ok = 0; $fail = 0; $skipped = 0
$cancelled = $false

function Start-One([int]$i) {
    $childLog = "$Job.$i.log"
    New-Item -ItemType File -Path $childLog -Force | Out-Null
    $argStr = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Index {1} -Path "{2}" -ConfigFile "{3}" -LogFile "{4}"' -f `
        $oneScript, $i, $items[$i], $cfgFile, $childLog
    $p = Start-Process -FilePath $pwsh -ArgumentList $argStr -WindowStyle Hidden -PassThru
    $running[$i] = @{ proc = $p; log = $childLog; pos = 0; end = $false; status = '' }
}

function Read-Child([int]$i) {
    $r = $running[$i]
    if (-not $r) { return }
    $lines = @()
    try { $lines = [IO.File]::ReadAllLines($r.log) } catch { return }
    for ($k = $r.pos; $k -lt $lines.Count; $k++) {
        $line = $lines[$k]
        if (-not $line) { continue }
        [IO.File]::AppendAllText($logFile, $line + "`n", $utf8)
        try {
            $ev = $line | ConvertFrom-Json
            if ($ev.PSObject.Properties.Name -contains 'end' -and $ev.end) {
                $r.end = $true
                $r.status = [string]$ev.s
            }
        } catch { }
    }
    $r.pos = $lines.Count
}

while ($true) {
    if (Test-Path -LiteralPath $cancelFile) { $cancelled = $true }

    if (-not $cancelled) {
        while ($running.Count -lt $conc -and $nextIndex -lt $items.Count) {
            Start-One $nextIndex
            $nextIndex++
        }
    }

    foreach ($i in @($running.Keys)) {
        Read-Child $i
        $r = $running[$i]
        if ($r.proc.HasExited) {
            Read-Child $i
            if (-not $r.end) {
                [IO.File]::AppendAllText($logFile, (('{{"i":{0},"end":true,"s":"error","m":"任务进程异常退出"}}' -f $i) + "`n"), $utf8)
                $r.status = 'error'
            }
            if ($r.status -eq 'done') { $ok++; $done++ }
            elseif ($r.status -eq 'skipped') { $skipped++; $done++ }
            else { $fail++; $done++ }
            $running.Remove($i)
        }
    }

    if ($cancelled) {
        foreach ($i in @($running.Keys)) {
            $r = $running[$i]
            if (-not $r.proc.HasExited) {
                try { & taskkill /T /F /PID $r.proc.Id 2>&1 | Out-Null } catch { }
            }
        }
        break
    }

    if ($running.Count -eq 0 -and $nextIndex -ge $items.Count) { break }
    Start-Sleep -Milliseconds 300
}

if ($cancelled) {
    for ($i = $nextIndex; $i -lt $items.Count; $i++) {
        Write-Event @{ i = $i; s = 'pending'; m = '已取消' }
    }
}

Write-Event @{ finished = $true; ok = $ok; fail = $fail; skipped = $skipped; cancelled = $cancelled }
try { Remove-Item -LiteralPath $cfgFile -Force -ErrorAction SilentlyContinue } catch { }
try { Get-ChildItem -Path "$Job.*.log" -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue } catch { }
