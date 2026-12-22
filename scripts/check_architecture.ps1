$ErrorActionPreference = 'Stop'

$violations = [System.Collections.Generic.List[string]]::new()

# 1. Mobile/lib/presentation must never import dart:io or dart:isolate directly
$presFiles = Get-ChildItem "Mobile\lib\presentation" -Recurse -Filter "*.dart"
foreach ($f in $presFiles) {
    $hits = Select-String -Path $f.FullName -Pattern "import\s+'dart:(io|isolate)';"
    foreach ($h in $hits) {
        $violations.Add("Presentation layer IO violation: $($f.FullName):$($h.LineNumber) -> $($h.Line.Trim())")
    }
}

# 2. Mobile/lib/data and pure core/protocol + core/security must stay free of Flutter UI widgets
$pureDirs = @("Mobile\lib\data", "Mobile\lib\core\protocol", "Mobile\lib\core\security")
foreach ($d in $pureDirs) {
    if (Test-Path $d) {
        $files = Get-ChildItem $d -Recurse -Filter "*.dart"
        foreach ($f in $files) {
            $hits = Select-String -Path $f.FullName -Pattern "package:flutter/(material|widgets|cupertino)\.dart"
            foreach ($h in $hits) {
                $violations.Add("Pure core/data UI leak: $($f.FullName):$($h.LineNumber) -> $($h.Line.Trim())")
            }
        }
    }
}

# 3. PC/ must contain zero public static volatile policy globals
$pcFiles = Get-ChildItem "PC" -Recurse -Filter "*.cs" | Where-Object { $_.FullName -notmatch '\\(bin|obj)\\' }
foreach ($f in $pcFiles) {
    $hits = Select-String -Path $f.FullName -Pattern "public\s+static\s+volatile\s+"
    foreach ($h in $hits) {
        $violations.Add("PC static volatile global violation: $($f.FullName):$($h.LineNumber) -> $($h.Line.Trim())")
    }
}

# 4. PC/Tests must keep full parallelization enabled
$testFiles = Get-ChildItem "PC\Tests" -Recurse -Filter "*.cs" | Where-Object { $_.FullName -notmatch '\\(bin|obj)\\' }
foreach ($f in $testFiles) {
    $hits = Select-String -Path $f.FullName -Pattern "DisableTestParallelization\s*=\s*true"
    foreach ($h in $hits) {
        $violations.Add("PC parallelization disabled: $($f.FullName):$($h.LineNumber)")
    }
}

if ($violations.Count -gt 0) {
    Write-Host "ARCHITECTURE CHECK FAILED ($($violations.Count) violations):" -ForegroundColor Red
    foreach ($v in $violations) {
        Write-Host "  - $v" -ForegroundColor Red
    }
    exit 1
}

Write-Host "Architecture fitness check passed cleanly (0 violations across PC & Mobile)." -ForegroundColor Green
exit 0
