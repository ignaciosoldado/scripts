$e = @('.jpg','.jpeg','.png','.webp','.bmp','.tif','.tiff')
$root = 'H:\'
$crf = 30
$log = Join-Path $env:USERPROFILE 'Desktop\errores_avif.txt'
$detailLog = Join-Path $env:USERPROFILE 'Desktop\errores_avif_detalle.txt'

# Comprobar que ffmpeg existe y soporta libsvtav1
$encoders = & ffmpeg -hide_banner -encoders 2>$null
if (-not ($encoders -match 'libsvtav1')) {
    Write-Error "Tu ffmpeg no tiene habilitado el encoder libsvtav1."
    exit 1
}

$files = @(Get-ChildItem -LiteralPath $root -File -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $e -contains $_.Extension.ToLowerInvariant() })

$total = $files.Count
$i = 0; $ok = 0; $errors = 0; $skipped = 0; $saved = [long]0
$failed = [System.Collections.Generic.List[string]]::new()
$details = [System.Collections.Generic.List[string]]::new()

foreach ($f in $files) {
    $i++
    $d = [IO.Path]::ChangeExtension($f.FullName, '.avif')

    Write-Progress -Activity "Conversión a AVIF" `
        -Status "$i / $total | OK: $ok | Omitidos: $skipped | Err: $errors" `
        -PercentComplete (($i / [Math]::Max(1,$total)) * 100)

    if (Test-Path -LiteralPath $d) { $skipped++; continue }

    $originalSize = $f.Length
    $tmp = "$d.tmp.avif"

    # Capturar stderr para saber qué falla realmente
    $errOut = & ffmpeg -hide_banner -loglevel error -y `
        -i "$($f.FullName)" `
        -map 0:v:0 -frames:v 1 `
        -map_metadata -1 -map_chapters -1 `
        -vf "format=yuv420p" `
        -c:v libsvtav1 -preset 6 -crf $crf `
        -f avif "$tmp" 2>&1

    $code = $LASTEXITCODE
    if ($code -ne 0 -or !(Test-Path -LiteralPath $tmp)) {
        $errors++
        $failed.Add($f.FullName)
        $details.Add("$($f.FullName) :: exit=$code :: $($errOut -join ' | ')")
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        continue
    }

    $avif = Get-Item -LiteralPath $tmp -ErrorAction SilentlyContinue
    if (!$avif -or $avif.Length -eq 0) {
        $errors++
        $failed.Add($f.FullName)
        $details.Add("$($f.FullName) :: archivo vacío")
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        continue
    }

    # Prueba de lectura/decodificación opcional (no borra si el decoder no está)
    $decOut = & ffmpeg -hide_banner -v error -i "$tmp" -f null - 2>&1
    if ($LASTEXITCODE -ne 0) {
        $details.Add("WARN_DEC $($f.FullName) :: $($decOut -join ' | ')")
    }

    if ($avif.Length -ge $originalSize) {
        $skipped++
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        continue
    }

    Move-Item -LiteralPath $tmp -Destination $d -Force
    $saved += ($originalSize - $avif.Length)

    # Descomenta la siguiente línea solo cuando confíes en los resultados:
    # Remove-Item -LiteralPath $f.FullName -Force
    $ok++
}

Write-Progress -Activity "Conversión a AVIF" -Completed

if ($failed.Count -gt 0) {
    $failed | Set-Content -LiteralPath $log -Encoding UTF8
}
if ($details.Count -gt 0) {
    $details | Set-Content -LiteralPath $detailLog -Encoding UTF8
}

Write-Host "OK: $ok | Omitidos: $skipped | Errores: $errors | Ahorrado: $([Math]::Round($saved / 1GB, 3)) GB"
if (Test-Path $detailLog) { Write-Host "Detalle: $detailLog" }
