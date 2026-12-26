# Verifies the x64 KaihongOS test-kit files against SHA256SUMS on Windows PowerShell.
$ErrorActionPreference = 'Stop'
$kit = $PSScriptRoot
$sums = Join-Path $kit 'SHA256SUMS'
if (-not (Test-Path -LiteralPath $sums)) { throw "SHA256SUMS missing in $kit" }
$bad = 0
Get-Content -LiteralPath $sums | ForEach-Object {
    if ($_ -match '^([0-9a-fA-F]{64})  (.+)$') {
        $expected = $matches[1].ToLowerInvariant()
        $name = $matches[2]
        $path = Join-Path $kit $name
        if (-not (Test-Path -LiteralPath $path)) { Write-Host "MISSING $name"; $bad++; return }
        $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash.ToLowerInvariant()
        if ($actual -ne $expected) { Write-Host "MISMATCH $name"; $bad++ }
        else { Write-Host "OK $name" }
    }
}
if ($bad -ne 0) { Write-Error "$bad checksum failure(s)"; exit 1 }
Write-Host 'x64 kit checksums OK'
