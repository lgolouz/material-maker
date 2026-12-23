# Отдельные копии исключают влияние файлов восстановления на следующий запуск.
param(
    [ValidateRange(1, 20)][int]$Repeats = 3,
    [string]$PackagePath
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/WindowsTools.ps1"
$package = Get-MaterialMakerPackage $PackagePath
$directory = New-MaterialMakerRun 'checks/shutdown'
Write-Output "Сборка $package"
Write-Output "Результаты $directory"

function Test-MaterialShutdown([string]$Name, [int]$Frames, [string]$Material, [switch]$Splash) {
    $output = (New-Item -ItemType Directory -Path "$directory/$Name").FullName
    $options = @('--verbose', '--max-fps', '20', '--quit-after', $Frames)
    if (!$Splash) { $options += '--no-splash' }
    if ($Material) {
        $copy = Join-Path $output "$Material.ptex"
        Copy-Item -LiteralPath "$package/examples/$Material.ptex" -Destination $copy
        $options += $copy.Replace('\', '/')
    }
    Invoke-MaterialMakerProcess "$package/material_maker.exe" $package $output $options
    if (Select-String -LiteralPath "$output/stdout.log","$output/stderr.log" -Pattern '^Orphan StringName' -Quiet) {
        throw "В журнале остались ссылки StringName. Проверьте $output"
    }
    if ($Frames -ge 90 -and !(Select-String -LiteralPath "$output/stdout.log" -Pattern '^Top generator: .*<Node' -Quiet)) {
        throw "Материал не загружен в $output"
    }
    Write-Output "Проверено $Name"
}

foreach ($frame in 1, 5, 30, 90) {
    Test-MaterialShutdown "frame-$frame" $frame 'bricks'
}
foreach ($frame in 3, 10) {
    Test-MaterialShutdown "empty-$frame" $frame ''
}
Test-MaterialShutdown 'splash-early' 10 'floor2' -Splash
for ($index = 1; $index -le $Repeats; $index++) {
    Test-MaterialShutdown "bricks-$index" 270 'bricks'
}
Test-MaterialShutdown 'splash' 400 'floor2' -Splash
