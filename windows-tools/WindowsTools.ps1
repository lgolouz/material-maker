# Общие функции сборки и проверок Windows. Подключаются из соседних сценариев.
$windowsLocal = Join-Path $PSScriptRoot '.local'

function Get-MaterialMakerPackage([string]$PackagePath) {
    if (!$PackagePath) {
        $pointer = Join-Path $windowsLocal 'current.txt'
        if (!(Test-Path -LiteralPath $pointer -PathType Leaf)) {
            throw 'Сначала запустите Build-Windows.ps1 или укажите каталог готовой сборки через -PackagePath.'
        }
        $name = (Get-Content -LiteralPath $pointer -Raw).Trim()
        if ($name -notmatch '^[a-zA-Z0-9_-]+$') { throw "Некорректное имя сборки в $pointer" }
        $PackagePath = Join-Path $windowsLocal "releases/$name"
    }
    $folder = (Resolve-Path -LiteralPath $PackagePath).Path
    foreach ($file in 'material_maker.exe', 'examples/bricks.ptex', 'examples/floor2.ptex') {
        if (!(Test-Path -LiteralPath (Join-Path $folder $file) -PathType Leaf)) {
            throw "Неполная сборка в $folder. Отсутствует $file."
        }
    }
    return $folder
}

function New-MaterialMakerRun([string]$Group) {
    $name = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
    return (New-Item -ItemType Directory -Path "$windowsLocal/$Group/$name").FullName
}

function Invoke-MaterialMakerProcess {
    param(
        [string]$Program,
        [string]$WorkingDirectory,
        [string]$Output,
        [string[]]$Options,
        [int]$TimeoutSeconds = 90
    )

    $stdout = Join-Path $Output 'stdout.log'
    $stderr = Join-Path $Output 'stderr.log'
    $profileDir = New-Item -ItemType Directory -Path (Join-Path $Output 'profile')
    $roaming = $env:APPDATA
    $localData = $env:LOCALAPPDATA
    try {
        # Материалы восстановления и настройки одного запуска не влияют на остальные.
        $env:APPDATA = $profileDir.FullName
        $env:LOCALAPPDATA = $profileDir.FullName
        $quoted = foreach ($option in $Options) { '"' + $option + '"' }
        $parameters = @{
            FilePath = $Program
            WorkingDirectory = $WorkingDirectory
            ArgumentList = $quoted
            WindowStyle = 'Hidden'
            PassThru = $true
            RedirectStandardOutput = $stdout
            RedirectStandardError = $stderr
        }
        $process = Start-Process @parameters
        if (!$process.WaitForExit($TimeoutSeconds * 1000)) {
            $process.Kill()
            $process.WaitForExit()
            'TIMEOUT' | Set-Content -LiteralPath "$Output/exit.txt"
            throw "Превышено время ожидания. Журналы в $Output"
        }
        $process.WaitForExit()
        $process.ExitCode | Set-Content -LiteralPath "$Output/exit.txt"
        # Godot иногда возвращает 0 даже после ошибки скрипта или утечки.
        $errors = 'SCRIPT ERROR|^ERROR:|SHADER ERROR|buffer is invalid|Failed to update buffer|Could not export'
        $errors += '|leaked|^Leaked instance:|resources still in use|^Resource still in use:|without its completion|destroyed while'
        if ($process.ExitCode -ne 0 -or (Select-String -LiteralPath $stdout,$stderr -Pattern $errors -Quiet)) {
            throw "Код выхода $($process.ExitCode). Проверьте журналы в $Output"
        }
    } finally {
        $env:APPDATA = $roaming
        $env:LOCALAPPDATA = $localData
        if ($process) { $process.Dispose() }
    }
}
