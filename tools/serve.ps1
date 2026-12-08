# Статический сервер для проекта без Node.js.
# Использует только встроенный в Windows PowerShell и .NET.
# Запуск: build\start.cmd
# Корень раздачи — родитель каталога tools, то есть сама папка build.

[CmdletBinding()]
param(
  [int]$Port = 0,
  [switch]$Open
)

$ErrorActionPreference = 'Stop'

$scriptDirectory = $PSScriptRoot
if ([string]::IsNullOrEmpty($scriptDirectory)) {
  $scriptDirectory = Split-Path -Parent $MyInvocation.MyCommand.Path
}

$root = [System.IO.Path]::GetFullPath((Join-Path $scriptDirectory '..'))
if (-not [System.IO.Directory]::Exists($root)) {
  throw "Project folder not found: $root"
}

$rootWithSeparator = $root.TrimEnd([char[]]@('\', '/')) + [System.IO.Path]::DirectorySeparatorChar
$hostName = '127.0.0.1'

$mimeTypes = @{
  '.html' = 'text/html; charset=utf-8'
  '.css'  = 'text/css; charset=utf-8'
  '.js'   = 'text/javascript; charset=utf-8'
  '.mjs'  = 'text/javascript; charset=utf-8'
  '.json' = 'application/json; charset=utf-8'
  '.webmanifest' = 'application/manifest+json; charset=utf-8'
  '.jpg'  = 'image/jpeg'
  '.jpeg' = 'image/jpeg'
  '.png'  = 'image/png'
  '.webp' = 'image/webp'
  '.svg'  = 'image/svg+xml'
  '.ico'  = 'image/x-icon'
  '.map'  = 'application/json; charset=utf-8'
  '.txt'  = 'text/plain; charset=utf-8'
  '.md'   = 'text/markdown; charset=utf-8'
  '.wasm' = 'application/wasm'
  '.glb' = 'model/gltf-binary'
  '.woff' = 'font/woff'
  '.woff2' = 'font/woff2'
  '.ttf' = 'font/ttf'
  '.otf' = 'font/otf'
  '.mp3' = 'audio/mpeg'
  '.wav' = 'audio/wav'
}

function Test-OwnServerCommand {
  param([string]$CommandLine)

  if ([string]::IsNullOrWhiteSpace($CommandLine)) {
    return $false
  }

  $normalized = $CommandLine.Replace('"', ' ').Replace('\', '/')
  $runsHost = ($normalized -match '(?i)(^|[\s/])node(\.exe)?(\s|$)') -or
    ($normalized -match '(?i)(^|[\s/])powershell(\.exe)?(\s|$)')

  if (-not $runsHost) {
    return $false
  }

  return ($normalized -match '(?i)(^|[\s/])serve\.(js|ps1)(\s|$)')
}

function Get-PortOwner {
  param([int]$Port)

  try {
    $connection = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue |
      Select-Object -First 1

    if ($null -eq $connection) {
      return $null
    }

    $process = Get-CimInstance Win32_Process -Filter ("ProcessId=" + $connection.OwningProcess) -ErrorAction SilentlyContinue
    $name = ''
    $commandLine = ''

    if ($null -ne $process) {
      $name = [string]$process.Name
      $commandLine = [string]$process.CommandLine
    }

    return [pscustomobject]@{
      Pid = [int]$connection.OwningProcess
      Name = $name
      CommandLine = $commandLine
    }
  } catch {
    return $null
  }
}

function Wait-PortRelease {
  param([int]$Port, [int]$TimeoutMs = 3000)

  $startedAt = Get-Date

  while (((Get-Date) - $startedAt).TotalMilliseconds -lt $TimeoutMs) {
    if ($null -eq (Get-PortOwner $Port)) {
      return $true
    }

    Start-Sleep -Milliseconds 100
  }

  return ($null -eq (Get-PortOwner $Port))
}

function Send-TextResponse {
  param(
    $Context,
    [int]$StatusCode,
    [string]$Text,
    [string]$Allow = ''
  )

  $body = [System.Text.Encoding]::UTF8.GetBytes($Text)
  $response = $Context.Response

  try {
    $response.StatusCode = $StatusCode
    $response.ContentType = 'text/plain; charset=utf-8'
    $response.ContentLength64 = $body.Length
    $response.Headers['Cache-Control'] = 'no-store'
    if ($Allow -ne '') {
      $response.Headers['Allow'] = $Allow
    }
    if ($Context.Request.HttpMethod -ne 'HEAD') {
      $response.OutputStream.Write($body, 0, $body.Length)
    }
  } finally {
    $response.Close()
  }
}

function Write-RequestLog {
  param([string]$Method, [string]$Path, [int]$StatusCode)

  Write-Host ("[serve] {0} {1} {2}" -f $Method, $Path, $StatusCode)
}

function Invoke-Request {
  param($Context)

  $request = $Context.Request
  $response = $Context.Response

  $response.Headers['Cache-Control'] = 'no-store'
  $response.KeepAlive = $false

  $method = $request.HttpMethod

  if ($method -ne 'GET' -and $method -ne 'HEAD') {
    Send-TextResponse $Context 405 'Поддерживаются только GET и HEAD.' 'GET, HEAD'
    Write-RequestLog $method $request.Url.AbsolutePath 405
    return
  }

  if ($null -eq $request.Url) {
    Send-TextResponse $Context 400 'Некорректный URL.'
    Write-RequestLog $method '/' 400
    return
  }

  try {
    $path = [System.Uri]::UnescapeDataString($request.Url.AbsolutePath)
  } catch {
    Send-TextResponse $Context 400 'Некорректный URL.'
    Write-RequestLog $method $request.Url.AbsolutePath 400
    return
  }

  if ($path.IndexOf([char]0) -ge 0) {
    Send-TextResponse $Context 400 'Некорректный путь.'
    Write-RequestLog $method $path 400
    return
  }

  if ($path.EndsWith('/')) {
    $path += 'index.html'
  }

  $relativePath = $path.TrimStart('/') -replace '/', '\'

  try {
    $filePath = [System.IO.Path]::GetFullPath((Join-Path $root $relativePath))
  } catch {
    Send-TextResponse $Context 400 'Некорректный путь.'
    Write-RequestLog $method $path 400
    return
  }

  if (-not $filePath.StartsWith($rootWithSeparator, [System.StringComparison]::OrdinalIgnoreCase)) {
    Send-TextResponse $Context 403 'Доступ за пределы папки проекта запрещён.'
    Write-RequestLog $method $path 403
    return
  }

  if (-not [System.IO.File]::Exists($filePath)) {
    Send-TextResponse $Context 404 ('Файл не найден: ' + $path)
    Write-RequestLog $method $path 404
    return
  }

  $extension = [System.IO.Path]::GetExtension($filePath).ToLowerInvariant()
  $contentType = $mimeTypes[$extension]
  if ([string]::IsNullOrEmpty($contentType)) {
    $contentType = 'application/octet-stream'
  }

  $fileInfo = New-Object System.IO.FileInfo($filePath)
  $response.StatusCode = 200
  $response.ContentType = $contentType
  $response.ContentLength64 = $fileInfo.Length

  if ($method -eq 'HEAD') {
    $response.Close()
    Write-RequestLog $method $path 200
    return
  }

  $stream = $null

  try {
    $stream = [System.IO.File]::Open(
      $filePath,
      [System.IO.FileMode]::Open,
      [System.IO.FileAccess]::Read,
      [System.IO.FileShare]::ReadWrite
    )

    $buffer = New-Object byte[] 65536

    while (($read = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
      $response.OutputStream.Write($buffer, 0, $read)
    }
  } finally {
    if ($null -ne $stream) {
      $stream.Dispose()
    }
    $response.Close()
  }

  Write-RequestLog $method $path 200
}

$requestedPort = $Port

if ($requestedPort -le 0) {
  $environmentPort = 0
  if ($env:PORT -and [int]::TryParse($env:PORT, [ref]$environmentPort) -and $environmentPort -gt 0) {
    $requestedPort = $environmentPort
  } else {
    $requestedPort = 8080
  }
}

$listener = $null
$boundPort = 0
$lastError = $null
$lastCandidate = $requestedPort
$maxPort = [Math]::Min($requestedPort + 20, 65535)
$killedOwnServer = $false

for ($candidate = $requestedPort; $candidate -le $maxPort; $candidate++) {
  $lastCandidate = $candidate

  $owner = Get-PortOwner $candidate

  if ($null -ne $owner) {
    if (-not $killedOwnServer -and (Test-OwnServerCommand $owner.CommandLine)) {
      $killedOwnServer = $true
      Write-Host ("[serve] Порт {0} занят прежним сервером проекта (PID {1}). Останавливаю его и перезапускаюсь." -f $candidate, $owner.Pid)

      try {
        Stop-Process -Id $owner.Pid -Force -ErrorAction Stop
      } catch {
        Write-Warning ("Не удалось остановить прежний сервер: {0}" -f $_.Exception.Message)
      }

      if (Wait-PortRelease $candidate) {
        Write-Host '[serve] Порт освобождён.'
      } else {
        continue
      }
    } else {
      Write-Host ("[serve] Порт {0} занят процессом PID {1}. Пробую следующий." -f $candidate, $owner.Pid)
      continue
    }
  }

  $candidateListener = New-Object System.Net.HttpListener
  $candidateListener.Prefixes.Add(("http://{0}:{1}/" -f $hostName, $candidate))

  try {
    $candidateListener.Start()
    $listener = $candidateListener
    $boundPort = $candidate
    break
  } catch [System.Net.HttpListenerException] {
    $errorCode = $_.Exception.ErrorCode
    $lastError = $_.Exception.Message
    try { $candidateListener.Close() } catch { }

    if ($errorCode -eq 5) {
      throw ('Доступ к порту {0} запрещён. Запустите start.cmd от имени администратора ' +
        'или используйте другой статический сервер, например python -m http.server 8080.' -f $candidate)
    }

    # 183 (ERROR_ALREADY_EXISTS) — порт занят, пробуем следующий.
    if ($errorCode -eq 183) {
      continue
    }

    # На некоторых системах занятый порт может вернуть другой код — тоже пробуем дальше.
    continue
  } catch {
    $lastError = $_.Exception.Message
    try { $candidateListener.Close() } catch { }
    continue
  }
}

if ($null -eq $listener) {
  throw ('Не удалось запустить сервер на портах {0}-{1}. {2}' -f $requestedPort, $lastCandidate, $lastError)
}

$url = ("http://{0}:{1}/" -f $hostName, $boundPort)

Write-Host "[serve] Проект: $root"
Write-Host "[serve] Сервер запущен: $url"
Write-Host '[serve] Остановить: Ctrl+C'

if ($Open) {
  try {
    Start-Process $url
  } catch {
    Write-Warning ("Не удалось открыть браузер автоматически: {0}" -f $_.Exception.Message)
  }
}

try {
  while ($listener.IsListening) {
    $context = $null

    try {
      $context = $listener.GetContext()
      Invoke-Request $context
    } catch [System.Net.HttpListenerException] {
      if ($listener.IsListening) {
        Write-Warning ("Request error: {0}" -f $_.Exception.Message)
      }
    } catch {
      Write-Warning ("Request handling error: {0}" -f $_.Exception.Message)

      if ($null -ne $context) {
        try { $context.Response.Abort() } catch { }
      }
    }
  }
} finally {
  if ($null -ne $listener) {
    try { $listener.Stop() } catch { }
    try { $listener.Close() } catch { }
  }
}
