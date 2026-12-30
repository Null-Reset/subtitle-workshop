# 字幕工坊 · 单文件任务（由 worker 以并发方式启动）
param(
    [Parameter(Mandatory = $true)][int]$Index,
    [Parameter(Mandatory = $true)][string]$Path,
    [Parameter(Mandatory = $true)][string]$ConfigFile,
    [Parameter(Mandatory = $true)][string]$LogFile
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'engine.ps1')

$utf8 = New-Object System.Text.UTF8Encoding($false)
function Write-Event {
    param([hashtable]$Data)
    [IO.File]::AppendAllText($LogFile, (($Data | ConvertTo-Json -Compress -Depth 5) + "`n"), $utf8)
}

$raw = Get-Content -LiteralPath $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
$cfg = @{
    engine          = [string]$raw.engine
    modelPath       = [string]$raw.modelPath
    language        = [string]$raw.language
    threads         = [int]$raw.threads
    useGpu          = [bool]$raw.useGpu
    simplified      = [bool]$raw.simplified
    skipExisting    = [bool]$raw.skipExisting
    maxChars        = [int]$raw.maxChars
    apiKey          = [string]$raw.apiKey
    apiModel        = [string]$raw.apiModel
    apiEndpoint     = [string]$raw.apiEndpoint
    apiChunkMinutes = [int]$raw.apiChunkMinutes
    fileTransEndpoint = [string]$raw.fileTransEndpoint
    ossEndpoint     = [string]$raw.ossEndpoint
    ossBucket       = [string]$raw.ossBucket
    ossAccessKeyId  = [string]$raw.ossAccessKeyId
    ossAccessKeySecret = [string]$raw.ossAccessKeySecret
    ossPrefix       = [string]$raw.ossPrefix
    ossDeleteAfter  = [bool]$raw.ossDeleteAfter
}

$script:curIdx = $Index
$cb = {
    param($p)
    Write-Event @{ i = $script:curIdx; s = 'running'; p = [Math]::Round($p * 100, 1); m = '识别中' }
}

try {
    $r = Convert-VideoToSrt -VideoPath $Path -Config $cfg -OnProgress $cb
    Write-Event @{ i = $Index; end = $true; s = $r.Status; m = $r.Message }
} catch {
    $msg = $_.Exception.Message
    if (-not $msg) { $msg = '未知错误' }
    Write-Event @{ i = $Index; end = $true; s = 'error'; m = $msg }
}
