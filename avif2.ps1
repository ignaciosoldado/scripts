$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$e = @('.jpg','.jpeg','.png','.webp','.bmp','.tif','.tiff')
$root = 'H:\'
$crf = 30
$desktop = [Environment]::GetFolderPath('Desktop')
$log = Join-Path $desktop 'errores_avif.txt'
$detailLog = Join-Path $desktop 'errores_avif_detalle.txt'

Remove-Item -LiteralPath $log, $detailLog -Force

$ffmpegCmd = Get-Command ffmpeg
if (-not $ffmpegCmd) { exit 1 }
$ffmpeg = $ffmpegCmd.Source

$encoders = & $ffmpeg -hide_banner -encoders 2>$null | Out-String
if ($encoders -notmatch 'libsvtav1') { exit 1 }

$files = @(Get-ChildItem -LiteralPath $root -File -Recurse |
    Where-Object {
        $_ -is [System.IO.FileInfo] -and
        $_.FullName -notmatch '\\(\$RECYCLE\.BIN|System Volume Information|\.avif_tmp)\\' -and
        -not [string]::IsNullOrWhiteSpace($_.FullName) -and
        ($e -contains $_.Extension.ToLowerInvariant())
    })

$total = $files.Count
if ($total -eq 0) { exit 0 }

$i = 0; $ok = 0; $errors = 0; $skipped = 0; $saved = [long]0; $lastLen = 0
$failed = [System.Collections.Generic.List[string]]::new()
$details = [System.Collections.Generic.List[string]]::new()

$tmpDir = Join-Path $root '.avif_tmp'
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

$sw = [Diagnostics.Stopwatch]::StartNew()

function Format-WinArg([string]$s) {
    if ($s -notmatch '[\s"&]') { return $s }
    $sb = [System.Text.TextBuilder]::new()
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $bs = 0
    foreach ($ch in $s.ToCharArray()) {
        if ($ch -eq '\') {
            $bs++
        }
        elseif ($ch -eq '"') {
            [void]$sb.Append('\', $bs * 2 + 1)
            [void]$sb.Append('"')
            $bs = 0
        }
        else {
            if ($bs -gt 0) { [void]$sb.Append('\', $bs); $bs = 0 }
            [void]$sb.Append($ch)
        }
    }
    if ($bs -gt 0) { [void]$sb.Append('\', $bs * 2) }
    [void]$sb.Append('"')
    return $sb.ToString()
}

foreach ($f in $files) {
    $i++
    $rawPath = $f.FullName -replace '^Microsoft\.PowerShell\.Core\\FileSystem::', ''
    $dir = $f.DirectoryName
    if ([string]::IsNullOrWhiteSpace($dir)) {
        try { $dir = [IO.Path]::GetDirectoryName($rawPath) }
        catch { $errors++; $failed.Add($rawPath); $details.Add("$rawPath :: ruta inválida"); continue }
    }
    if ([string]::IsNullOrWhiteSpace($dir)) { $errors++; $failed.Add($rawPath); $details.Add("$rawPath :: directorio vacío"); continue }

    $base = [IO.Path]::GetFileNameWithoutExtension($f.Name)
    $d = [IO.Path]::Combine($dir, $base + '.avif')

    if ($sw.ElapsedMilliseconds -ge 250 -or $i -eq $total) {
        $pct = [Math]::Min(100, [int](($i / [Math]::Max(1, $total)) * 100))
        $line = "[$pct%] $i/$total | OK:$ok Omit:$skipped Err:$errors"
        $pad = ' ' * [Math]::Max(0, $lastLen - $line.Length)
        [Console]::Write("`r$line$pad")
        $lastLen = $line.Length
        $sw.Restart()
    }

    if (Test-Path -LiteralPath $d) { $skipped++; continue }

    $originalSize = $f.Length
    if ($originalSize -le 0) { $errors++; $failed.Add($rawPath); $details.Add("$rawPath :: 0 bytes"); continue }

    $tmp = Join-Path $tmpDir ([guid]::NewGuid().ToString() + '.avif')

    $ffArgs = @(
        '-hide_banner', '-loglevel', 'error', '-nostdin', '-y',
        '-i', $rawPath,
        '-map', '0:v:0', '-frames:v', '1',
        '-map_metadata', '-1', '-map_chapters', '-1',
        '-vf', 'scale=trunc(iw/2)*2:trunc(ih/2)*2,format=yuv420p',
        '-c:v', 'libsvtav1', '-preset', '6', '-crf', "$crf",
        '-pix_fmt', 'yuv420p',
        $tmp
    )

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $ffmpeg
    $psi.Arguments = ($ffArgs | ForEach-Object { Format-WinArg $_ }) -join ' '
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardOutput = $false
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true

    $proc = [System.Diagnostics.Process]::Start($psi)
    $stderrTask = $proc.StandardError.ReadToEndAsync()
    $proc.WaitForExit()
    $stderr = $stderrTask.GetAwaiter().GetResult()
    $code = $proc.ExitCode

    if ($code -ne 0 -or -not (Test-Path -LiteralPath $tmp)) {
        $errors++; $failed.Add($rawPath); $details.Add("$rawPath :: exit=$code :: $($stderr.Trim())")
        Remove-Item -LiteralPath $tmp -Force
        continue
    }

    $avif = Get-Item -LiteralPath $tmp
    if (-not $avif -or $avif.Length -eq 0) {
        $errors++; $failed.Add($rawPath); $details.Add("$rawPath :: vacío")
        Remove-Item -LiteralPath $tmp -Force
        continue
    }

    if ($avif.Length -ge $originalSize) {
        $skipped++
        Remove-Item -LiteralPath $tmp -Force
        continue
    }

    try {
        Move-Item -LiteralPath $tmp -Destination $d -Force -ErrorAction Stop
        $saved += ($originalSize - $avif.Length)
        $ok++
    }
    catch {
        $errors++; $failed.Add($rawPath); $details.Add("$rawPath :: mover :: $($_.Exception.Message)")
        Remove-Item -LiteralPath $tmp -Force
    }
}

[Console]::WriteLine("")
Remove-Item -LiteralPath $tmpDir -Recurse -Force

if ($failed.Count -gt 0) { $failed | Set-Content -LiteralPath $log -Encoding UTF8 }
if ($details.Count -gt 0) { $details | Set-Content -LiteralPath $detailLog -Encoding UTF8 }

Write-Host "OK: $ok | Omitidos: $skipped | Errores: $errors | Ahorrado: $([Math]::Round($saved / 1GB, 3)) GB"
