$ErrorActionPreference = 'Continue'
$root = $PSScriptRoot
Set-Location -LiteralPath $root

function Achar-Jogo {
    if ($env:VICTORY_CN_GAME) { return $env:VICTORY_CN_GAME }
    $cfg = Join-Path $env:LOCALAPPDATA 'Victory-CN\launcher.json'
    if (Test-Path -LiteralPath $cfg) {
        try {
            $g = (Get-Content -LiteralPath $cfg -Raw -Encoding UTF8 | ConvertFrom-Json).Game
            if ($g) { return [string]$g }
        } catch {}
    }
    foreach ($p in @('D:\GTA6', 'D:\', 'E:\')) {
        if (Test-Path -LiteralPath (Join-Path $p 'game_scarlett_master.exe')) { return $p }
    }
    return $null
}

$jogo = Achar-Jogo
if (-not $jogo -or -not (Test-Path -LiteralPath (Join-Path $jogo 'game_scarlett_master.exe'))) {
    Add-Type -AssemblyName PresentationFramework
    [Windows.MessageBox]::Show("未找到游戏目录（里面要有 game_scarlett_master.exe）。`n请先打开「Victory-CN 设置」，在里面选好游戏目录。", 'Victory-CN', 'OK', 'Warning') | Out-Null
    exit 1
}

$play = Join-Path $root 'scripts\play-nvidia.ps1'
if (-not (Test-Path -LiteralPath $play)) {
    Add-Type -AssemblyName PresentationFramework
    [Windows.MessageBox]::Show('内核文件不完整，请重新运行 Victory-CN 安装包修复。', 'Victory-CN', 'OK', 'Error') | Out-Null
    exit 2
}

& $play -Exe (Join-Path $jogo 'game_scarlett_master.exe')
