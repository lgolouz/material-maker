# Сборка из зафиксированного состояния HEAD в новой папке без локальных кэшей Godot.
param(
    [string]$GodotPath,
    [string]$DocumentationPath
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/WindowsTools.ps1"
$repository = Split-Path -Parent $PSScriptRoot
if (!$GodotPath) {
    $GodotPath = Join-Path $windowsLocal 'toolchain/Godot_v4.7.2-stable_win64.exe'
}
if (!(Test-Path -LiteralPath $GodotPath -PathType Leaf)) {
    throw "Не найден Godot. Укажите путь к редактору через -GodotPath. Проверен путь $GodotPath"
}
$engine = (Resolve-Path -LiteralPath $GodotPath).Path
if ($DocumentationPath -and !(Test-Path -LiteralPath "$DocumentationPath/index.html" -PathType Leaf)) {
    throw "Не найдена HTML-справка в $DocumentationPath"
}
$revision = git -C $repository rev-parse --verify HEAD
if ($LASTEXITCODE -ne 0 -or !$revision) { throw 'Не удалось определить коммит HEAD' }

$run = New-MaterialMakerRun 'build'
$name = $revision.Substring(0, 8) + '-' + (Split-Path -Leaf $run)
$project = (New-Item -ItemType Directory -Path "$run/project").FullName
$package = (New-Item -ItemType Directory -Path "$windowsLocal/releases/$name").FullName
$revision | Set-Content -LiteralPath "$run/revision.txt" -Encoding ascii
Write-Output "Собирается коммит $revision. Журналы в $run"

# В снимок не попадают локальные файлы, включая сам каталог сборки.
git -C $repository -c core.autocrlf=false archive --format=tar -o "$run/source.tar" $revision
if ($LASTEXITCODE -ne 0) { throw 'Не удалось подготовить архив исходников' }
tar.exe -xf "$run/source.tar" -C $project
if ($LASTEXITCODE -ne 0) { throw 'Не удалось распаковать исходники' }

$theme = Join-Path $project 'material_maker/theme'
Copy-Item -LiteralPath "$theme/default_theme_icons.svg" -Destination "$theme/default_theme_icons_export.svg" -Force
# Внешние данные копируются до импорта, пока Godot не добавил свои служебные файлы.
$folders = @(
    'addons/material_maker/nodes'
    'material_maker/environments'
    'material_maker/examples'
    'material_maker/library'
    'material_maker/meshes'
    'material_maker/misc/export'
)
foreach ($folder in $folders) {
    Copy-Item -LiteralPath "$project/$folder" -Destination $package -Recurse
}
Copy-Item -LiteralPath "$project/LICENSE.md" -Destination $package
if ($DocumentationPath) {
    Copy-Item -LiteralPath $DocumentationPath -Destination "$package/doc" -Recurse
}

$options = @('--path', $project.Replace('\', '/'), '--rendering-driver', 'vulkan', '--verbose')
Invoke-MaterialMakerProcess $engine $project "$run/import" ($options + '--import') 300
$program = Join-Path $package 'material_maker.exe'
$export = $options + @('--export-release', 'Windows', $program.Replace('\', '/'))
Invoke-MaterialMakerProcess $engine $project "$run/export" $export 300
if ((Get-Item -LiteralPath $program).Length -eq 0) { throw 'Получен пустой EXE' }

# Предыдущая сборка сохраняется. Тесты переключаются только после успешного экспорта.
$package = Get-MaterialMakerPackage $package
$name | Set-Content -LiteralPath "$windowsLocal/current.txt" -Encoding ascii
Write-Output "Готовая сборка $package"
