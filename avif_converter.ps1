$e = @('.jpg','.jpeg','.png','.webp','.bmp','.tif','.tiff')
$root = 'H:\'
$crf = 30
$log = Join-Path $env:USERPROFILE 'Desktop\errores_avif.txt'

$files = @(Get-ChildItem -LiteralPath $root -File -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $e -contains $_.Extension.ToLowerInvariant() })

$total = $files.Count
$i = 0
$ok = 0
$errors = 0
$skipped = 0
$saved = [long]0
$failed = [System.Collections.Generic.List[string]]::new()

foreach ($f in $files) {
    $i++
    $d = [IO.Path]::ChangeExtension($f.FullName, '.avif')

    Write-Progress -Activity "Conversión a AVIF" `
        -Status "$i / $total | Correctos: $ok | Errores: $errors" `
        -PercentComplete (($i / [Math]::Max(1,$total)) * 100)

    if (Test-Path -LiteralPath $d) {
        $skipped++
        continue
    }

    $originalSize = $f.Length

    & ffmpeg -hide_banner -loglevel error -n -i $f.FullName `
        -map 0:v:0 -frames:v 1 `
        -map_metadata -1 -map_chapters -1 `
        -c:v libsvtav1 -preset 8 -crf $crf `
        "$d" 2>$null

    if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $d)) {
        $errors++
        $failed.Add($f.FullName)
        Remove-Item -LiteralPath $d -Force -ErrorAction SilentlyContinue
        continue
    }

    $avif = Get-Item -LiteralPath $d -ErrorAction SilentlyContinue

    if (!$avif -or $avif.Length -eq 0) {
        $errors++
        $failed.Add($f.FullName)
        Remove-Item -LiteralPath $d -Force -ErrorAction SilentlyContinue
        continue
    }

    # Verificar que el AVIF puede decodificarse
    & ffmpeg -hide_banner -v error -i $d -f null NUL 2>$null

    if ($LASTEXITCODE -ne 0) {
        $errors++
        $failed.Add($f.FullName)
        Remove-Item -LiteralPath $d -Force -ErrorAction SilentlyContinue
        continue
    }

    # No sustituir si el AVIF ocupa más espacio
    if ($avif.Length -ge $originalSize) {
        $skipped++
        Remove-Item -LiteralPath $d -Force
        continue
    }

    $saved += ($originalSize - $avif.Length)

    Remove-Item -LiteralPath $f.FullName -Force
    $ok++
}

Write-Progress -Activity "Conversión a AVIF" -Completed

if ($failed.Count -gt 0) {
    $failed | Set-Content -LiteralPath $log -Encoding UTF8
}

Write-Host "Convertidos: $ok | Conservados: $skipped | Errores: $errors | Ahorrado: $([Math]::Round($saved / 1GB, 3)) GB"

if ($failed.Count -gt 0) {
    Write-Host "Registro de errores: $log"
}
