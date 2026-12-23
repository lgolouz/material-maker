# Повторный экспорт на реальном графическом устройстве с отдельным профилем для каждого запуска.
param(
    [ValidateRange(1, 100)][int]$Runs = 10,
    [string]$PackagePath
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/WindowsTools.ps1"
$package = Get-MaterialMakerPackage $PackagePath
$directory = New-MaterialMakerRun 'checks/renderer'
$reference = @{}
$maps = 'albedo.png', 'displace.exr', 'metal.exr', 'normal.png', 'occlusion.exr', 'rough.exr'
Write-Output "Сборка $package"
Write-Output "Результаты $directory"

for ($index = 1; $index -le $Runs; $index++) {
    $output = (New-Item -ItemType Directory -Path "$directory/$index").FullName
    $material = Join-Path $output 'bricks.ptex'
    Copy-Item -LiteralPath "$package/examples/bricks.ptex" -Destination $material
    $options = @(
        '--verbose', '--export-material', '--target', 'Blender', '--size', '256'
        '-o', $output.Replace('\', '/'), $material.Replace('\', '/')
    )
    Invoke-MaterialMakerProcess "$package/material_maker.exe" $package $output $options

    $stdout = Join-Path $output 'stdout.log'
    $ready = (Select-String -LiteralPath $stdout -SimpleMatch 'Material Maker: local RenderingDevice ready' |
        Select-Object -First 1).LineNumber
    $export = (Select-String -LiteralPath $stdout -Pattern '^Exporting' | Select-Object -First 1).LineNumber
    if (!$ready -or !$export -or $ready -ge $export) {
        throw "Готовность устройства до начала экспорта не подтверждена. Журнал в $stdout"
    }
    foreach ($map in $maps) {
        $file = Join-Path $output "bricks_$map"
        if ((Get-Item -LiteralPath $file).Length -eq 0) { throw "Пустая карта $file" }
        $hash = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
        if ($index -eq 1) {
            $reference[$map] = $hash
        } elseif ($hash -ne $reference[$map]) {
            throw "Карта отличается от первого экспорта $file"
        }
    }
    Write-Output "Проверено $index из $Runs"
}
