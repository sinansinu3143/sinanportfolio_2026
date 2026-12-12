param(
  [int]$Port = 8765,
  [string]$Root = $PSScriptRoot
)

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://localhost:$Port/")
$listener.Start()
Write-Host "Serving $Root at http://localhost:$Port/"

$mimeTypes = @{
  ".html" = "text/html; charset=utf-8"
  ".css"  = "text/css; charset=utf-8"
  ".js"   = "application/javascript; charset=utf-8"
  ".json" = "application/json; charset=utf-8"
  ".png"  = "image/png"
  ".jpg"  = "image/jpeg"
  ".jpeg" = "image/jpeg"
  ".svg"  = "image/svg+xml"
  ".mp4"  = "video/mp4"
  ".mov"  = "video/quicktime"
  ".pdf"  = "application/pdf"
}

try {
  while ($listener.IsListening) {
    $ctx = $listener.GetContext()
    $req = $ctx.Request
    $res = $ctx.Response
    $fs = $null
    try {
      $rel = [Uri]::UnescapeDataString($req.Url.AbsolutePath.TrimStart('/'))
      if ([string]::IsNullOrWhiteSpace($rel)) { $rel = "index.html" }
      $filePath = Join-Path $Root ($rel -replace '/', '\')

      if (-not (Test-Path -LiteralPath $filePath -PathType Leaf)) {
        $res.StatusCode = 404
        $bytes = [Text.Encoding]::UTF8.GetBytes("404 Not Found")
        $res.OutputStream.Write($bytes, 0, $bytes.Length)
        continue
      }

      $ext = [IO.Path]::GetExtension($filePath).ToLowerInvariant()
      $res.ContentType = if ($mimeTypes.ContainsKey($ext)) { $mimeTypes[$ext] } else { "application/octet-stream" }
      $res.AddHeader("Accept-Ranges", "bytes")

      $fi = Get-Item -LiteralPath $filePath
      $len = $fi.Length
      $rangeHeader = $req.Headers["Range"]

      if ($rangeHeader -match "bytes=(\d+)-(\d*)") {
        $start = [long]$Matches[1]
        $end = if ($Matches[2]) { [long]$Matches[2] } else { $len - 1 }
        if ($end -ge $len) { $end = $len - 1 }
        if ($start -gt $end) { $start = 0; $end = $len - 1 }
        $count = $end - $start + 1

        $res.StatusCode = 206
        $res.ContentLength64 = $count
        $res.AddHeader("Content-Range", "bytes $start-$end/$len")

        $fs = [IO.File]::Open($filePath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        $fs.Seek($start, [IO.SeekOrigin]::Begin) | Out-Null
        $buf = New-Object byte[] 65536
        $rem = $count
        while ($rem -gt 0) {
          $toRead = [Math]::Min($buf.Length, $rem)
          $read = $fs.Read($buf, 0, $toRead)
          if ($read -le 0) { break }
          $res.OutputStream.Write($buf, 0, $read)
          $rem -= $read
        }
      } else {
        $res.StatusCode = 200
        $res.ContentLength64 = $len
        $fs = [IO.File]::Open($filePath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        $fs.CopyTo($res.OutputStream)
      }
    } catch {
      # Ignore client-aborted connections during media range seeking
    } finally {
      if ($fs) { $fs.Dispose() }
      try { $res.Close() } catch {}
    }
  }
} finally {
  $listener.Stop()
}
