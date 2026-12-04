param([switch]$SelfTest, [string]$Shot = '')

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

$script:AppVer   = '1.0.3'
$script:KernelVer = 'v2026.12.03.01'   # 随包 darner 内核的上游标签
$script:Root     = Split-Path $PSScriptRoot -Parent
$script:CfgDir   = Join-Path $env:LOCALAPPDATA 'Victory-CN'
$script:CfgFile  = Join-Path $script:CfgDir 'launcher.json'
$script:dest     = ''
$script:jogo     = ''
$script:proc     = $null
$script:logPos   = 0
$script:errPos   = 0
$script:logFile  = ''
$script:errFile  = ''
$script:controles = [ordered]@{}
$script:originais = @{}
$script:regrasAtivas = $true

function Pincel([string]$hex) {
    $c = New-Object Windows.Media.ColorConverter
    New-Object Windows.Media.SolidColorBrush ($c.ConvertFromString($hex))
}

# ---------------------------------------------------------------- 配置
function Carregar-Config {
    if (Test-Path -LiteralPath $script:CfgFile) {
        try {
            $j = Get-Content -LiteralPath $script:CfgFile -Raw | ConvertFrom-Json
            if ($j.Install) { $script:dest = [string]$j.Install }
            if ($j.Game) { $script:jogo = [string]$j.Game }
        } catch {}
    }
    if (-not $script:dest) {
        if (Test-Path -LiteralPath (Join-Path $script:Root 'target\release\darner.exe')) { $script:dest = $script:Root }
        else { $script:dest = 'D:\GTA6\Darner\Darner' }
    }
    if (-not $script:jogo) {
        foreach ($p in @('D:\GTA6', 'D:\', 'E:\', 'C:\GTA6')) {
            if (Test-Path -LiteralPath (Join-Path $p 'game_scarlett_master.exe')) { $script:jogo = $p; break }
        }
        if (-not $script:jogo) { $script:jogo = 'D:\GTA6' }
    }
}
function Salvar-Config {
    New-Item -ItemType Directory -Force $script:CfgDir | Out-Null
    $o = [ordered]@{ Install = $script:dest; Game = $script:jogo; Version = $script:AppVer }
    [IO.File]::WriteAllText($script:CfgFile, ($o | ConvertTo-Json), (New-Object Text.UTF8Encoding($false)))
}

# ---------------------------------------------------------------- 硬件
function Detectar-PC {
    $r = @{ Gpu = '未知'; Serie = 0; VramGB = 0; Cpu = '未知'; RamGB = 0; Windows = '未知'; Build = 0 }
    try {
        $gpus = @(Get-CimInstance Win32_VideoController -ErrorAction Stop)
        $g = $gpus | Sort-Object { if ($_.AdapterRAM) { $_.AdapterRAM } else { 0 } } -Descending | Select-Object -First 1
        if ($g) {
            $r.Gpu = [string]$g.Name
            if ($r.Gpu -match 'RTX\s*(\d{4})') {
                $n = [int]$Matches[1]
                $r.Serie = [int]([math]::Floor($n / 1000) * 10)
            }
        }
        # 显存：注册表 qwMemorySize 比 AdapterRAM 准
        $base = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
        $best = 0
        if (Test-Path $base) {
            foreach ($k in Get-ChildItem $base -ErrorAction SilentlyContinue) {
                $p = Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue
                if ($p -and $p.'HardwareInformation.qwMemorySize') {
                    $v = [double]$p.'HardwareInformation.qwMemorySize'
                    if ($v -gt $best) { $best = $v }
                }
            }
        }
        if ($best -gt 0) { $r.VramGB = [int][math]::Round($best / 1GB) }
    } catch {}
    try {
        $r.Cpu = [string](Get-CimInstance Win32_Processor | Select-Object -First 1).Name
        $r.Cpu = $r.Cpu -replace '  +', ' '
        $r.RamGB = [int][math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
    } catch {}
    $r.Build = [int](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').CurrentBuildNumber
    $r.Windows = if ($r.Build -ge 22000) { 'Windows 11 · build ' + $r.Build } else { 'Windows 10 · build ' + $r.Build }
    $r
}
$pc = Detectar-PC

# ---------------------------------------------------------------- 选项（与 F1 菜单同一份文件）
$definicoes = @(
    @{ G = '画面' }
    @{ K = 'VICTORY_MENU_CONSOLE'; L = '主机模式'; V = @('series-s', 'Series S', 'series-x', 'Series X'); D = 'series-x'
       T = 'Series S：内部 720p，显存占用低得多。Series X：1440p，需要 8 GB 以上显存。' }
    @{ K = 'VICTORY_MENU_RES'; L = '分辨率'; V = @('1440', '1440p', '1080to1440', '1080p→1440p', '4k', '4K'); D = '1440'
       T = '仅 Series X 可用。Series S 下分辨率跟随 DLSS 模式。' }
    @{ K = 'VICTORY_MENU_DLSS'; L = 'DLSS'; V = @('quality', '质量', 'balanced', '均衡', 'performance', '性能', 'dlaa', 'DLAA', 'off', '关'); D = 'quality' }
    @{ K = 'VICTORY_DLSS_PRESET'; L = 'DLSS 模型'; V = @('', '默认', 'k', 'K', 'j', 'J', 'm', 'M', 'l', 'L'); D = '' }
    @{ G = '帧生成' }
    @{ K = 'VICTORY_MENU_FRAMEGEN'; L = '倍率'; V = @('0', '关', '2', '2x', '3', '3x', '4', '4x', '6', '6x'); D = '0'
       T = 'DLSS 帧生成：需要 RTX 40 以上；超过 2 倍需要 RTX 50。' }
    @{ K = 'VICTORY_MENU_FPS'; L = '帧率上限'; V = @('1000', '不限', '120', '120', '60', '60', '30', '30'); D = '1000' }
    @{ G = '光照（无光追）' }
    @{ K = 'VICTORY_AMBIENT'; L = '估算光照'; V = @('0.5', '0.5', '0.8', '0.8', '1', '1', '', '关'); D = '0.8'
       T = '估算光照在光追照亮区域的强度，1 更亮。' }
    @{ K = 'VICTORY_AMBIENT_AIR'; L = '雾上限'; V = @('1', '1', '1.5', '1.5', '2', '2', '', '不限'); D = '1.5' }
    @{ C = @(
        @{ K = 'VICTORY_AMBIENT_SPECULAR'; L = '估算反射'; On = '1'; Off = ''; D = '1' }
        @{ K = 'VICTORY_WATER_LIGHT'; L = '水面反光'; On = ''; Off = '0'; D = '' }
        @{ K = 'VICTORY_BVH_BUILDER'; L = '光线追踪（较慢）'; On = '1'; Off = ''; D = '' }
    ) }
    @{ G = '显示' }
    @{ C = @(
        @{ K = 'VICTORY_FULLSCREEN'; L = '全屏'; On = '1'; Off = ''; D = '' }
        @{ K = 'VICTORY_FPS_LINE'; L = '顶部显示 FPS'; On = '1'; Off = '0'; D = '1' }
        @{ K = 'VICTORY_PANEL'; L = 'F3 面板'; On = '1'; Off = '0'; D = '0' }
        @{ K = 'VICTORY_MOUSE_CAPTURE'; L = '锁定鼠标'; On = '1'; Off = ''; D = '' }
        @{ K = 'VICTORY_IME_ENGLISH'; L = '英文键盘'; On = '1'; Off = ''; D = '' }
    ) }
    @{ G = '显存' }
    @{ C = @(
        @{ K = 'VICTORY_POOL_SMALL'; L = '紧凑纹理'; On = '1'; Off = '0'; D = '0'
           T = '64 KB 以内的纹理只占所需空间。3060 Ti 8 GB 上约省 1 GB 显存。' }
        @{ K = 'VICTORY_SLOT_EVICT_PERCENT'; L = '提前释放显存'; On = '75'; Off = ''; D = ''
           X = @{ VICTORY_SLOT_EVICT_LOW_PERCENT = '60'; VICTORY_SLOT_EVICT_MB = '512' } }
        @{ K = 'VICTORY_LEVELS_ON_DEMAND'; L = '按需加载纹理层级'; On = 'auto'; Off = '0'; D = 'auto' }
        @{ K = 'VICTORY_LIBRARY_KEEP_MB'; L = '保留全部管线'; On = '0'; Off = ''; D = '0' }
        @{ K = 'VICTORY_POOL_STATS'; L = '日志输出统计'; On = '1'; Off = ''; D = '' }
    ) }
)

function Definir-Opcao([string]$k, [string]$v) {
    $c = $script:controles[$k]
    if (-not $c) { return }
    if ($c.Tipo -eq 'seg') {
        if ($c.Botoes.Contains($v)) { $c.Botoes[$v].IsChecked = $true; $script:originais.Remove($k) }
        else { foreach ($b in $c.Botoes.Values) { $b.IsChecked = $false }; $script:originais[$k] = $v }
    } else {
        $c.Caixa.IsChecked = ($v -eq $c.On)
    }
}
function Valor-Opcao([string]$k) {
    $c = $script:controles[$k]
    if ($c.Tipo -eq 'seg') {
        foreach ($v in $c.Botoes.Keys) { if ($c.Botoes[$v].IsChecked) { return $v } }
        if ($script:originais.ContainsKey($k)) { return $script:originais[$k] }
        return $c.D
    }
    if ($c.Caixa.IsChecked) { return $c.On } else { return $c.Off }
}
function Regras {
    if (-not $script:regrasAtivas) { return }
    $script:regrasAtivas = $false
    try {
        $con = Valor-Opcao 'VICTORY_MENU_CONSOLE'
        $dl = $script:controles['VICTORY_MENU_DLSS'].Botoes
        $dl['dlaa'].IsEnabled = ($con -ne 'series-s') -and $pc.Serie -ge 20
        if ($con -eq 'series-s' -and $dl['dlaa'].IsChecked) { $dl['quality'].IsChecked = $true }
        foreach ($m in 'quality', 'balanced', 'performance') { $dl[$m].IsEnabled = $pc.Serie -ge 20 }
        $script:controles['VICTORY_MENU_RES'].Linha.IsEnabled = ($con -ne 'series-s')
        $usaDlssFg = $pc.Serie -ge 40
        $q = $script:controles['VICTORY_MENU_FRAMEGEN'].Botoes
        $script:controles['VICTORY_MENU_FRAMEGEN'].Linha.IsEnabled = $usaDlssFg
        $varios = $pc.Serie -ge 50
        foreach ($n in '3', '4', '6') {
            $q[$n].IsEnabled = $varios
            if (-not $varios -and $q[$n].IsChecked) { $q['2'].IsChecked = $true }
        }
        if (-not $usaDlssFg -and $q['0']) { $q['0'].IsChecked = $true }
        $script:controles['VICTORY_DLSS_PRESET'].Linha.IsEnabled = (Valor-Opcao 'VICTORY_MENU_DLSS') -ne 'off'
        $quadros = Valor-Opcao 'VICTORY_MENU_FRAMEGEN'
        $fgTxt = if ((-not $usaDlssFg) -or $quadros -eq '0') { '不开帧生成' } else { 'DLSS FG {0}x' -f $quadros }
        $script:ui.Resumo.Text = '配置：{0}、DLSS {1}、{2}。' -f $(if ($con -eq 'series-s') { 'Series S' } else { 'Series X' }), (Valor-Opcao 'VICTORY_MENU_DLSS'), $fgTxt
    } finally { $script:regrasAtivas = $true }
}
function Aplicar-Sugestao {
    $script:regrasAtivas = $false
    foreach ($k in $script:controles.Keys) { Definir-Opcao $k $script:controles[$k].D }
    $grande = $pc.Serie -ge 40 -and ($pc.VramGB -eq 0 -or $pc.VramGB -gt 8)
    Definir-Opcao 'VICTORY_MENU_CONSOLE' $(if ($grande) { 'series-x' } else { 'series-s' })
    Definir-Opcao 'VICTORY_MENU_FRAMEGEN' $(if ($pc.Serie -ge 40) { '2' } else { '0' })
    if ($pc.Serie -lt 40) { Definir-Opcao 'VICTORY_AMBIENT' '1' }
    if ($pc.Serie -lt 20) { Definir-Opcao 'VICTORY_MENU_DLSS' 'off' }
    if ($pc.VramGB -gt 0 -and $pc.VramGB -le 8) {
        Definir-Opcao 'VICTORY_POOL_SMALL' '1'
        Definir-Opcao 'VICTORY_SLOT_EVICT_PERCENT' '75'
        Definir-Opcao 'VICTORY_LEVELS_ON_DEMAND' '0'
    }
    $script:regrasAtivas = $true
    Regras
}
function Ler-Arquivo([string]$arq) {
    $m = [ordered]@{}
    if (Test-Path -LiteralPath $arq) {
        foreach ($l in Get-Content -LiteralPath $arq) {
            if ($l -match '^\s*(?:VICTORY|DARNER)_([A-Z0-9_]+)\s*=(.*)$') { $m['VICTORY_' + $Matches[1]] = $Matches[2].Trim() }
        }
    }
    $m
}
function Texto-Opcoes {
    $m = Ler-Arquivo (Join-Path $script:dest 'darner-settings.txt')
    foreach ($k in @('VICTORY_MENU_FG_TYPE', 'VICTORY_FSR_FRAMEGEN', 'VICTORY_FIDELITYFX_DIR', 'VICTORY_PC_FSR')) {
        if ($m.Contains($k)) { $m.Remove($k) }
    }
    foreach ($k in $script:controles.Keys) {
        $v = Valor-Opcao $k
        $m[$k] = $v
        $x = $script:controles[$k].X
        if ($x) { foreach ($xk in $x.Keys) { $m[$xk] = $(if ($v -eq $script:controles[$k].On) { $x[$xk] } else { '' }) } }
    }
    $t = "# Saved by the F1 menu; applied over the play settings at every start (an empty value: unset).`r`n"
    $t += "# 同时由 Victory-CN 启动器编辑。`r`n"
    foreach ($k in $m.Keys) { $t += ('{0}={1}' -f ($k -replace 'VICTORY_', 'DARNER_'), $m[$k]) + "`r`n" }
    $t
}
function Salvar-Opcoes {
    if (-not (Test-Path -LiteralPath (Join-Path $script:dest 'scripts\play-nvidia.ps1'))) { return $false }
    try {
        $arq = Join-Path $script:dest 'darner-settings.txt'
        [IO.File]::WriteAllText($arq, (Texto-Opcoes), (New-Object Text.UTF8Encoding($false)))
        $script:ui.OpNota.Text = '已保存，下次游戏生效。'
        return $true
    } catch { $script:ui.OpNota.Text = "保存失败：$($_.Exception.Message)"; return $false }
}

# ---------------------------------------------------------------- 界面
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Victory-CN" Width="920" Height="700" MinWidth="880" MinHeight="650"
        WindowStartupLocation="CenterScreen" Background="#19212D" Foreground="#E9EEF5"
        FontFamily="Microsoft YaHei UI, Segoe UI" FontSize="13" UseLayoutRounding="True">
  <Window.Resources>
    <SolidColorBrush x:Key="Painel" Color="#222C3B"/>
    <SolidColorBrush x:Key="Linha" Color="#2F3B4D"/>
    <SolidColorBrush x:Key="Suave" Color="#93A1B5"/>
    <SolidColorBrush x:Key="Ambar" Color="#3ECD8F"/>
    <SolidColorBrush x:Key="SobreAmbar" Color="#06251A"/>

    <Style x:Key="Titulo" TargetType="TextBlock">
      <Setter Property="FontSize" Value="14"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Margin" Value="0,0,0,8"/>
    </Style>
    <Style x:Key="Rotulo" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{StaticResource Suave}"/><Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
    <Style x:Key="Valor" TargetType="TextBlock">
      <Setter Property="VerticalAlignment" Value="Center"/><Setter Property="TextTrimming" Value="CharacterEllipsis"/>
    </Style>

    <Style x:Key="Seg" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#C9D3E0"/><Setter Property="Padding" Value="11,5"/>
      <Setter Property="Cursor" Value="Hand"/><Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="RadioButton">
          <Border x:Name="b" Background="Transparent" BorderBrush="{StaticResource Linha}" BorderThickness="1"
                  CornerRadius="6" Padding="{TemplateBinding Padding}" Margin="0,0,5,0">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#5A6B82"/></Trigger>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="b" Property="Background" Value="{StaticResource Ambar}"/>
              <Setter TargetName="b" Property="BorderBrush" Value="{StaticResource Ambar}"/>
              <Setter Property="Foreground" Value="{StaticResource SobreAmbar}"/>
            </Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style x:Key="SegP" TargetType="RadioButton" BasedOn="{StaticResource Seg}">
      <Setter Property="Padding" Value="8,3"/><Setter Property="FontSize" Value="12"/>
    </Style>

    <Style x:Key="Caixa" TargetType="CheckBox">
      <Setter Property="Foreground" Value="#E9EEF5"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="CheckBox">
          <StackPanel Orientation="Horizontal" Background="Transparent">
            <Border x:Name="q" Width="16" Height="16" CornerRadius="4" BorderThickness="1" BorderBrush="#5A6B82"
                    Background="Transparent" VerticalAlignment="Center">
              <Path x:Name="v" Data="M 3.5,8 L 6.5,11 L 12.5,4.5" Stroke="{StaticResource SobreAmbar}" StrokeThickness="2" Visibility="Collapsed"/>
            </Border>
            <ContentPresenter Margin="8,0,0,0" VerticalAlignment="Center"/>
          </StackPanel>
          <ControlTemplate.Triggers>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="q" Property="Background" Value="{StaticResource Ambar}"/>
              <Setter TargetName="q" Property="BorderBrush" Value="{StaticResource Ambar}"/>
              <Setter TargetName="v" Property="Visibility" Value="Visible"/>
            </Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>

    <Style x:Key="Campo" TargetType="TextBox">
      <Setter Property="Background" Value="#19212D"/><Setter Property="Foreground" Value="#E9EEF5"/>
      <Setter Property="BorderBrush" Value="{StaticResource Linha}"/><Setter Property="CaretBrush" Value="#E9EEF5"/>
      <Setter Property="Padding" Value="6,5"/><Setter Property="VerticalContentAlignment" Value="Center"/>
    </Style>

    <Style x:Key="Botao" TargetType="Button">
      <Setter Property="Foreground" Value="#E9EEF5"/><Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderBrush" Value="{StaticResource Linha}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/><Setter Property="Padding" Value="12,6"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                  BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#5A6B82"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value></Setter>
    </Style>
    <Style x:Key="Primario" TargetType="Button" BasedOn="{StaticResource Botao}">
      <Setter Property="Background" Value="{StaticResource Ambar}"/><Setter Property="BorderBrush" Value="{StaticResource Ambar}"/>
      <Setter Property="Foreground" Value="{StaticResource SobreAmbar}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="FontSize" Value="15"/><Setter Property="Padding" Value="14,10"/>
    </Style>
  </Window.Resources>

  <Grid Margin="16,12,16,10">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>

    <Grid Grid.Row="0" Margin="0,0,0,12">
      <StackPanel Orientation="Horizontal">
        <Grid Width="42" Height="42">
          <Grid x:Name="LogoDesenho">
            <Border CornerRadius="10" Background="{StaticResource Ambar}"/>
            <Viewbox Width="42" Height="42" HorizontalAlignment="Center" VerticalAlignment="Center">
              <Canvas Width="42" Height="42">
                <Polyline Points="11,11.5 21,29 31,11.5" Stroke="#F2FFF8" StrokeThickness="3.6"
                          StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
              </Canvas>
            </Viewbox>
          </Grid>
          <Image x:Name="ImgLogo" Visibility="Collapsed" Stretch="Uniform"/>
        </Grid>
        <StackPanel Margin="12,0,0,0" VerticalAlignment="Center">
          <TextBlock Text="Victory-CN" FontSize="20" FontWeight="SemiBold"/>
        </StackPanel>
      </StackPanel>
      <TextBlock x:Name="VerTxt" HorizontalAlignment="Right" VerticalAlignment="Center" Foreground="{StaticResource Suave}"/>
    </Grid>

    <Border Grid.Row="1" Background="{StaticResource Painel}" CornerRadius="10" Padding="18,14">
      <Grid>
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>

        <StackPanel Orientation="Horizontal" Margin="0,0,0,12">
          <RadioButton x:Name="AbaInst" GroupName="aba" Content="自检与启动" Style="{StaticResource Seg}" IsChecked="True"/>
          <RadioButton x:Name="AbaJogo" GroupName="aba" Content="游戏选项" Style="{StaticResource Seg}"/>
        </StackPanel>

        <Grid Grid.Row="1" x:Name="PainelInst">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/>
          </Grid.RowDefinitions>

          <Grid Grid.Row="0">
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="30"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <StackPanel Grid.Column="0">
              <TextBlock Text="你的电脑" Style="{StaticResource Titulo}"/>
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="86"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <Grid.RowDefinitions><RowDefinition Height="22"/><RowDefinition Height="22"/><RowDefinition Height="22"/><RowDefinition Height="22"/><RowDefinition Height="22"/></Grid.RowDefinitions>
                <TextBlock Grid.Row="0" Text="显卡" Style="{StaticResource Rotulo}"/>
                <TextBlock Grid.Row="0" Grid.Column="1" x:Name="PcGpu" Style="{StaticResource Valor}"/>
                <TextBlock Grid.Row="1" Text="处理器" Style="{StaticResource Rotulo}"/>
                <TextBlock Grid.Row="1" Grid.Column="1" x:Name="PcCpu" Style="{StaticResource Valor}"/>
                <TextBlock Grid.Row="2" Text="内存" Style="{StaticResource Rotulo}"/>
                <TextBlock Grid.Row="2" Grid.Column="1" x:Name="PcRam" Style="{StaticResource Valor}"/>
                <TextBlock Grid.Row="3" Text="Windows" Style="{StaticResource Rotulo}"/>
                <TextBlock Grid.Row="3" Grid.Column="1" x:Name="PcWin" Style="{StaticResource Valor}"/>
              </Grid>
            </StackPanel>

            <StackPanel Grid.Column="2">
              <TextBlock Text="游戏目录" Style="{StaticResource Titulo}"/>
              <Button x:Name="BtnGame" Content="选择游戏目录" Style="{StaticResource Primario}" Height="34" Padding="24,0" HorizontalAlignment="Left"/>
              <TextBox x:Name="TxtGame" Visibility="Collapsed"/>
              <TextBlock x:Name="GameInfo" Margin="0,8,0,0" FontSize="11" Foreground="{StaticResource Suave}" TextWrapping="Wrap"/>
              <TextBlock x:Name="Resumo" Foreground="{StaticResource Suave}" FontSize="12" TextWrapping="Wrap" Margin="0,10,0,0" Cursor="Hand"/>
              <WrapPanel Margin="0,10,0,0">
                <Button x:Name="BtnDirGame" Content="打开游戏目录" Style="{StaticResource Botao}" Margin="0,0,6,6" Padding="10,5" FontSize="12"/>
                <Button x:Name="BtnOpen" Content="打开内核目录" Style="{StaticResource Botao}" Margin="0,0,6,6" Padding="10,5" FontSize="12"/>
                <Button x:Name="BtnDirLog" Content="打开日志目录" Style="{StaticResource Botao}" Margin="0,0,6,6" Padding="10,5" FontSize="12"/>
                <Button x:Name="BtnDirSd" Content="打开着色目录" Style="{StaticResource Botao}" Margin="0,0,6,6" Padding="10,5" FontSize="12"/>
              </WrapPanel>
            </StackPanel>
          </Grid>

          <Rectangle Grid.Row="1" Height="1" Fill="{StaticResource Linha}" Margin="0,14,0,12"/>

          <Border Grid.Row="2" Background="#18202C" CornerRadius="8" Padding="16,12,16,10" Margin="0,0,0,10">
            <Grid>
              <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
              <Grid Grid.Row="0" Margin="0,0,0,10">
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                  <TextBlock Text="自检" FontWeight="SemiBold" FontSize="13" VerticalAlignment="Center"/>
                  <Button x:Name="BtnSc" Content="重新检测" Background="Transparent" BorderThickness="0"
                          Foreground="{StaticResource Suave}" FontSize="10" Padding="0" Margin="10,0,0,0" Cursor="Hand"/>
                </StackPanel>
              </Grid>

              <Grid Grid.Row="1">
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="*"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>
                <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>

                <StackPanel Grid.Row="0" Grid.Column="0" Margin="0,0,10,12">
                  <StackPanel Orientation="Horizontal">
                    <TextBlock Text="内核" FontSize="17" FontWeight="SemiBold"/>
                    <TextBlock x:Name="ScKernel" Text="✓" FontSize="17" FontWeight="SemiBold" Margin="6,0,0,0"/>
                  </StackPanel>
                  <TextBlock x:Name="ScKernelSub" FontSize="11" Foreground="{StaticResource Suave}" Margin="0,2,0,0"/>
                </StackPanel>
                <StackPanel Grid.Row="0" Grid.Column="1" Margin="0,0,10,12">
                  <StackPanel Orientation="Horizontal">
                    <TextBlock Text="Direct3D 12" FontSize="17" FontWeight="SemiBold"/>
                    <TextBlock x:Name="ScDx" Text="✓" FontSize="17" FontWeight="SemiBold" Margin="6,0,0,0"/>
                  </StackPanel>
                  <TextBlock x:Name="ScDxSub" Text="着色器模型 6.6+" FontSize="11" Foreground="{StaticResource Suave}" Margin="0,2,0,0"/>
                </StackPanel>
                <StackPanel Grid.Row="0" Grid.Column="2" Margin="0,0,0,12">
                  <StackPanel Orientation="Horizontal">
                    <TextBlock Text="DLSS" FontSize="17" FontWeight="SemiBold"/>
                    <TextBlock x:Name="ScDlss" Text="✓" FontSize="17" FontWeight="SemiBold" Margin="6,0,0,0"/>
                  </StackPanel>
                </StackPanel>

                <StackPanel Grid.Row="1" Grid.Column="0" Margin="0,0,10,0">
                  <TextBlock x:Name="ScShaders" FontSize="17" FontWeight="SemiBold"/>
                  <TextBlock x:Name="ScShadersSub" Text="已翻译着色器" FontSize="11" Foreground="{StaticResource Suave}" Margin="0,2,0,0"/>
                </StackPanel>
                <StackPanel Grid.Row="1" Grid.Column="1" Margin="0,0,10,0">
                  <TextBlock x:Name="ScPipes" FontSize="17" FontWeight="SemiBold"/>
                  <TextBlock x:Name="ScPipesSub" Text="已就绪管线" FontSize="11" Foreground="{StaticResource Suave}" Margin="0,2,0,0"/>
                </StackPanel>
                <StackPanel Grid.Row="1" Grid.Column="2">
                  <TextBlock x:Name="ScNv" FontSize="17" FontWeight="SemiBold"/>
                  <TextBlock Text="NVIDIA 驱动缓存" FontSize="11" Foreground="{StaticResource Suave}" Margin="0,2,0,0"/>
                </StackPanel>
              </Grid>
            </Grid>
          </Border>

          <StackPanel Grid.Row="3">
            <TextBlock Text="准备进度" Style="{StaticResource Titulo}"/>
            <UniformGrid Columns="3" x:Name="Etapas"/>
            <ProgressBar x:Name="Bar" Height="6" Minimum="0" Maximum="100" Value="0" Margin="0,12,0,0"
                         Background="#2F3B4D" Foreground="{StaticResource Ambar}" BorderThickness="0"/>
            <TextBlock x:Name="Status" Margin="0,10,0,0" TextWrapping="Wrap" Foreground="{StaticResource Suave}"/>
          </StackPanel>

          <Border Grid.Row="4" x:Name="LogBox" Visibility="Collapsed" Background="#151C26" CornerRadius="8" Padding="10" Margin="0,10,0,0">
            <ScrollViewer x:Name="LogScroll" VerticalScrollBarVisibility="Auto">
              <TextBlock x:Name="Log" FontFamily="Consolas, Microsoft YaHei UI" FontSize="12" TextWrapping="Wrap" Foreground="#B9C6D8"/>
            </ScrollViewer>
          </Border>

          <Grid Grid.Row="5" Margin="0,14,0,0">
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="12"/><ColumnDefinition Width="200"/></Grid.ColumnDefinitions>
            <Button Grid.Column="0" x:Name="BtnWarm" Content="预热着色器" Style="{StaticResource Botao}" Padding="12,9"/>
            <Button Grid.Column="2" x:Name="BtnPlay" Content="开始游戏" Style="{StaticResource Primario}"/>
          </Grid>
        </Grid>

        <Grid Grid.Row="1" x:Name="PainelJogo" Visibility="Hidden">
          <Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <ScrollViewer VerticalScrollBarVisibility="Auto" Padding="0,0,8,0">
            <StackPanel x:Name="Opcoes"/>
          </ScrollViewer>
          <Grid Grid.Row="1" Margin="0,10,0,0">
            <TextBlock x:Name="OpNota" Foreground="{StaticResource Suave}" FontSize="11" VerticalAlignment="Center"/>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
              <Button x:Name="BtnPadrao" Content="推荐值" Style="{StaticResource Botao}" Margin="0,0,8,0" Padding="10,4" FontSize="11"/>
              <Button x:Name="BtnSalvar" Content="保存选项" Style="{StaticResource Primario}" FontSize="12" Padding="12,5"/>
            </StackPanel>
          </Grid>
        </Grid>
      </Grid>
    </Border>

  </Grid>
</Window>
'@

$reader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
$win = [Windows.Markup.XamlReader]::Load($reader)
$ico = Join-Path $script:Root 'assets\Victory-CN.ico'; if (-not (Test-Path -LiteralPath $ico)) { $ico = Join-Path $script:Root 'Victory-CN.ico' }
if (Test-Path -LiteralPath $ico) {
    try {
        $dec = New-Object Windows.Media.Imaging.IconBitmapDecoder ([Uri]$ico), ([Windows.Media.Imaging.BitmapCreateOptions]::None), ([Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
        $maior = $dec.Frames | Sort-Object { $_.PixelWidth * $_.PixelHeight } | Select-Object -Last 1
        $win.Icon = $maior
    } catch {
        try { $win.Icon = [Windows.Media.Imaging.BitmapFrame]::Create([Uri]$ico) } catch { }
    }
}
$ui = @{}
foreach ($n in 'VerTxt', 'PcGpu', 'PcCpu', 'PcRam', 'PcWin', 'ScDx', 'ScDxSub', 'ScDlss', 'ScKernel', 'ScKernelSub', 'ScShaders', 'ScShadersSub', 'ScPipes', 'ScPipesSub', 'ScNv', 'BtnSc', 'TxtGame', 'GameInfo',
               'Resumo', 'BtnWarm', 'BtnPlay', 'AbaInst', 'AbaJogo', 'PainelInst', 'PainelJogo',
               'Opcoes', 'OpNota', 'BtnPadrao', 'BtnSalvar', 'Etapas', 'Bar', 'Status', 'Log', 'LogScroll', 'LogBox',
               'BtnOpen', 'BtnGame', 'BtnDirGame', 'BtnDirLog', 'BtnDirSd', 'ImgLogo', 'LogoDesenho') {
    $ui[$n] = $win.FindName($n)
}
$script:ui = $ui
# 品牌区图标：与程序图标保持一致
try { if ($win.Icon -and $ui.ImgLogo) { $ui.ImgLogo.Source = $win.Icon; $ui.ImgLogo.Visibility = 'Visible'; $ui.LogoDesenho.Visibility = 'Collapsed' } } catch {}
try { Set-Content -LiteralPath 'D:\GTA6\截图\logo-debug.txt' -Value ($script:logoDbg -join "
") -Encoding UTF8 } catch {}

$ui.VerTxt.Text = '免编译版 v' + $script:AppVer
$win.Title = 'Victory-CN ' + $script:AppVer

# ---------------------------------------------------------------- 日志与步骤
$nomesEtapas = @('内核文件', '着色器预热', '选项与快捷方式')
$etapaUi = @()
$ui.Etapas.Children.Clear()
for ($i = 0; $i -lt $nomesEtapas.Count; $i++) {
    $g = New-Object Windows.Controls.Grid
    $g.Margin = '0,0,8,0'
    $c0 = New-Object Windows.Controls.ColumnDefinition; $c0.Width = '24'
    $g.ColumnDefinitions.Add($c0)
    $g.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition))
    $num = New-Object Windows.Controls.TextBlock
    $num.Text = [string]($i + 1); $num.HorizontalAlignment = 'Left'; $num.VerticalAlignment = 'Center'
    $num.Foreground = Pincel '#93A1B5'
    $nm = New-Object Windows.Controls.TextBlock
    $nm.Text = $nomesEtapas[$i]; $nm.Margin = '6,0,0,0'; $nm.VerticalAlignment = 'Center'; $nm.FontSize = 12
    $nm.Foreground = Pincel '#93A1B5'
    [Windows.Controls.Grid]::SetColumn($nm, 1)
    $g.Children.Add($num) | Out-Null
    $g.Children.Add($nm) | Out-Null
    $ui.Etapas.Children.Add($g) | Out-Null
    $etapaUi += , @($num, $nm)
}
function Mostrar-Etapa([int]$i, [string]$estado) {
    $cor = switch ($estado) { 'ok' { '#3ECD8F' } 'run' { '#E9EEF5' } 'fail' { '#EF6B61' } default { '#93A1B5' } }
    $etapaUi[$i][0].Text = if ($estado -eq 'ok') { [string][char]0x2713 } elseif ($estado -eq 'fail') { '!' } else { [string]($i + 1) }
    $etapaUi[$i][0].Foreground = Pincel $cor
    $etapaUi[$i][1].Foreground = Pincel $(if ($estado -eq 'ok') { '#3ECD8F' } elseif ($estado -eq 'run') { '#E9EEF5' } elseif ($estado -eq 'fail') { '#EF6B61' } else { '#93A1B5' })
}
function Log([string]$t, [string]$tipo = '') {
    $ui.LogBox.Visibility = 'Visible'
    $hora = Get-Date -Format 'HH:mm:ss'
    $linha = "[$hora] $t`r`n"
    $ui.Log.Text = $ui.Log.Text + $linha
    $ui.LogScroll.ScrollToEnd()
}
function Status([string]$t) { $ui.Status.Text = $t }

# ---------------------------------------------------------------- 填充电脑信息
$ui.PcGpu.Text = $pc.Gpu
if ($pc.VramGB -gt 0) { $ui.PcGpu.Text = $pc.Gpu + ' · ' + $pc.VramGB + ' GB' }
$ui.PcCpu.Text = $pc.Cpu
$ui.PcRam.Text = $pc.RamGB.ToString() + ' GB'
$ui.PcWin.Text = $pc.Windows
if ($pc.Build -ge 22000) { $ui.ScDx.Foreground = Pincel '#57C891'; $ui.ScDxSub.Text = '着色器模型 6.6+' }
else { $ui.ScDx.Text = '—'; $ui.ScDx.Foreground = Pincel '#E7B24C'; $ui.ScDxSub.Text = 'Windows 10 · 需 Agility SDK' }

# ---------------------------------------------------------------- 选项控件搭建
function Montar-Opcoes {
    $segP = $win.FindResource('SegP'); $caixaSt = $win.FindResource('Caixa'); $rotuloSt = $win.FindResource('Rotulo')
    $script:controles = [ordered]@{}; $script:originais = @{}
    $grupo = 0
    foreach ($d in $definicoes) {
        if ($d.G) {
            $t = New-Object Windows.Controls.TextBlock
            $t.Text = $d.G; $t.FontWeight = 'SemiBold'; $t.FontSize = 12
            $t.Margin = $(if ($grupo -eq 0) { '0,0,0,3' } else { '0,10,0,3' })
            $ui.Opcoes.Children.Add($t) | Out-Null; $grupo++
        } elseif ($d.K) {
            $g = New-Object Windows.Controls.Grid; $g.Height = 29; $g.Margin = '0,0,0,1'
            $c1 = New-Object Windows.Controls.ColumnDefinition; $c1.Width = '82'; $g.ColumnDefinitions.Add($c1)
            $g.ColumnDefinitions.Add((New-Object Windows.Controls.ColumnDefinition))
            $l = New-Object Windows.Controls.TextBlock; $l.Text = $d.L; $l.Style = $rotuloSt; $l.FontSize = 12
            $sp = New-Object Windows.Controls.StackPanel; $sp.Orientation = 'Horizontal'; $sp.VerticalAlignment = 'Center'
            [Windows.Controls.Grid]::SetColumn($sp, 1)
            $botoes = [ordered]@{}
            for ($i = 0; $i -lt $d.V.Count; $i += 2) {
                $rb = New-Object Windows.Controls.RadioButton
                $rb.GroupName = $d.K; $rb.Content = $d.V[$i + 1]; $rb.Style = $segP; $rb.FontSize = 11
                if ($d.T) { $rb.ToolTip = $d.T }
                $sp.Children.Add($rb) | Out-Null
                $botoes[$d.V[$i]] = $rb
            }
            if ($d.T) { $l.ToolTip = $d.T }
            $g.Children.Add($l) | Out-Null; $g.Children.Add($sp) | Out-Null
            $ui.Opcoes.Children.Add($g) | Out-Null
            $script:controles[$d.K] = @{ Tipo = 'seg'; Botoes = $botoes; D = $d.D; Linha = $g }
        } elseif ($d.C) {
            $w = New-Object Windows.Controls.WrapPanel; $w.Margin = '82,4,0,4'
            foreach ($c in $d.C) {
                $cb = New-Object Windows.Controls.CheckBox
                $cb.Content = $c.L; $cb.Style = $caixaSt; $cb.Margin = '0,2,14,2'; $cb.FontSize = 12
                if ($c.T) { $cb.ToolTip = $c.T }
                $w.Children.Add($cb) | Out-Null
                $script:controles[$c.K] = @{ Tipo = 'caixa'; Caixa = $cb; On = $c.On; Off = $c.Off; D = $c.D; X = $c.X }
            }
            $ui.Opcoes.Children.Add($w) | Out-Null
        }
    }
    foreach ($c in $script:controles.Values) {
        if ($c.Tipo -eq 'seg') { foreach ($b in $c.Botoes.Values) { $b.Add_Checked({ Regras; $ui.OpNota.Text = '已修改：保存后生效。' }) } }
        else { $c.Caixa.Add_Click({ $ui.OpNota.Text = '已修改：保存后生效。' }) }
    }
}

function Carregar-Opcoes {
    if ($script:opcoesCarregadas) { return }
    $script:opcoesCarregadas = $true
    Aplicar-Sugestao
    $arq = Join-Path $script:dest 'darner-settings.txt'
    if (Test-Path -LiteralPath $arq) {
        $m = Ler-Arquivo $arq
        $script:regrasAtivas = $false
        foreach ($k in $script:controles.Keys) { if ($m.Contains($k)) { Definir-Opcao $k $m[$k] } }
        $script:regrasAtivas = $true
        Regras
        $ui.OpNota.Text = '已从内核目录读取（与 F1 菜单同一份）。'
    } else {
        $ui.OpNota.Text = '已按你的显卡推荐。保存后写入内核目录。'
    }
}

# ---------------------------------------------------------------- 自检
function Formatar-Tam([double]$bytes) {
    if ($bytes -ge 1GB) { return ('{0:N1} GB' -f ($bytes / 1GB)) }
    if ($bytes -ge 1MB) { return ('{0:N0} MB' -f ($bytes / 1MB)) }
    return ('{0:N0} KB' -f ($bytes / 1KB))
}
function Medir-Pasta([string]$pasta) {
    $n = 0; $tam = 0
    if (Test-Path -LiteralPath $pasta) {
        foreach ($f in (Get-ChildItem -LiteralPath $pasta -Recurse -File -Force -ErrorAction SilentlyContinue)) {
            $n++; $tam += $f.Length
        }
    }
    return [pscustomobject]@{ N = $n; Bytes = $tam }
}
function Checar-Kernel {
    $exe = Join-Path $script:dest 'target\release\darner.exe'
    $scr = Join-Path $script:dest 'scripts\play-nvidia.ps1'
    $sl = Join-Path $script:dest 'nvidia-sdk\Streamline\bin\x64\sl.interposer.dll'
    $dl = Join-Path $script:dest 'nvidia-sdk\Streamline\bin\x64\nvngx_dlss.dll'
    $ok = (Test-Path -LiteralPath $exe) -and (Test-Path -LiteralPath $scr)
    if ($ok) {
        $tam = (Get-Item -LiteralPath $exe).Length
        $ui.ScKernel.Text = '✓'
        $ui.ScKernel.Foreground = Pincel '#57C891'
        $ui.ScKernelSub.Text = (Formatar-Tam $tam) + ' · ' + $script:KernelVer
    } else {
        $ui.ScKernel.Text = '—'
        $ui.ScKernel.Foreground = Pincel '#E7B24C'
        $ui.ScKernelSub.Text = '未找到 darner.exe'
    }
    $dlssOk = (Test-Path -LiteralPath $sl) -and (Test-Path -LiteralPath $dl) -and ($script:pc.Gpu -match 'NVIDIA')
    if ($dlssOk) { $ui.ScDlss.Text = '✓'; $ui.ScDlss.Foreground = Pincel '#57C891' }
    else { $ui.ScDlss.Text = '—'; $ui.ScDlss.Foreground = Pincel '#E7B24C' }
    $cache = Join-Path $env:LOCALAPPDATA 'darner\cache'
    $sh = Medir-Pasta (Join-Path $cache 'shaders')
    $nv = Medir-Pasta (Join-Path $env:LOCALAPPDATA 'NVIDIA\DXCache')
    if ($sh.N -gt 0) {
        $ui.ScShaders.Text = '{0:N0}' -f $sh.N
        $ui.ScShadersSub.Text = '已翻译着色器 · ' + (Formatar-Tam $sh.Bytes)
    } else { $ui.ScShaders.Text = '0'; $ui.ScShadersSub.Text = '尚未翻译' }
    if (-not $script:pipeTotal -or -not $script:pipeDone) {
        $ui.ScPipes.Text = '统计中…'; $ui.ScPipesSub.Text = '已就绪管线'
    } else {
        $ui.ScPipes.Text = '{0:N0} / {1:N0}' -f $script:pipeDone, $script:pipeTotal
        if ([int]$script:pipeFalta -le 0) { $ui.ScPipesSub.Text = '已就绪管线 · 完整' }
        else { $ui.ScPipesSub.Text = ('已就绪管线 · 待生成 {0:N0} 条' -f [int]$script:pipeFalta) }
    }
    if ($nv.N -gt 0) { $ui.ScNv.Text = Formatar-Tam $nv.Bytes; $ui.ScNv.Foreground = Pincel '#C9D6E6' }
    else { $ui.ScNv.Text = '无缓存'; $ui.ScNv.Foreground = Pincel '#E7B24C' }
    return $ok
}
# 管线就绪数/总数：让内核自己数（warm --limit 0 只统计、不生成），几分钟内返回
function Contar-Pipelines {
    $exe = Join-Path $script:dest 'target\release\darner.exe'
    if (-not (Test-Path -LiteralPath $exe)) { return }
    $saida = Join-Path $env:TEMP 'victory-cn-pipes.txt'
    $erro = $saida + '.err'
    try {
        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName = $exe
        $psi.Arguments = 'warm --limit 0'
        $psi.WorkingDirectory = $script:dest
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        $psi.EnvironmentVariables['DARNER_LOG'] = 'error'
        $psi.EnvironmentVariables['VICTORY_LOG'] = 'error'
        $p = [Diagnostics.Process]::Start($psi)
        $so = $p.StandardOutput.ReadToEndAsync()
        $se = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit(90000)) { try { $p.Kill() } catch {}; return }
        $txt = $so.Result + "`n" + $se.Result
        $m = [regex]::Match($txt, '(\d+) pipelines known[^\n]*?(\d+) made before[^\n]*?, (\d+) the same as another, (\d+) bad; (\d+) to make')
        if ($m.Success) {
            $script:pipeTotal = [int]$m.Groups[1].Value
            $script:pipeDone  = [int]$m.Groups[2].Value + [int]$m.Groups[3].Value
            $script:pipeFalta = [int]$m.Groups[5].Value
        } else {
            $m = [regex]::Match($txt, '(\d+) pipelines known[^\n]*?(\d+) made before[^\n]*?(\d+) bad; (\d+) to make')
            if ($m.Success) {
                $script:pipeTotal = [int]$m.Groups[1].Value
                $script:pipeDone  = [int]$m.Groups[2].Value
                $script:pipeFalta = [int]$m.Groups[4].Value
            }
        }
    } catch {}
}
function Achar-Jogo {
    $j = $ui.TxtGame.Text.Trim().Trim('"')
    $exe = Join-Path $j 'game_scarlett_master.exe'
    if (Test-Path -LiteralPath $exe) { $ui.GameInfo.Text = "已找到：$exe"; $ui.GameInfo.Foreground = Pincel '#57C891'; return $exe }
    $ui.GameInfo.Text = '未找到 game_scarlett_master.exe（只影响启动游戏）'; $ui.GameInfo.Foreground = Pincel '#E7B24C'
    return $null
}

function Atualizar-Estado2 {
    $script:jogo = $ui.TxtGame.Text.Trim().Trim('"')
    $ok = Checar-Kernel
    if ($ok) { Mostrar-Etapa 0 'ok' } else { Mostrar-Etapa 0 'fail' }
    $jogoExe = Achar-Jogo
    $ui.BtnPlay.IsEnabled = [bool]($ok -and $jogoExe -and (-not $script:proc))
    $ui.BtnWarm.IsEnabled = [bool]($ok -and $jogoExe -and (-not $script:proc))
    if ($ok -and -not $script:proc) { $ui.Bar.Value = 33 }
}

# ---------------------------------------------------------------- 预热着色器
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(900)

function Ler-Novo([string]$f, [ref]$pos) {
    if (-not (Test-Path -LiteralPath $f)) { return '' }
    try {
        $fs = New-Object IO.FileStream($f, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
            if ($fs.Length -le $pos.Value) { return '' }
            [void]$fs.Seek($pos.Value, [IO.SeekOrigin]::Begin)
            $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)
            $t = $sr.ReadToEnd()
            $pos.Value = $fs.Position
            return $t
        } finally { $fs.Dispose() }
    } catch { return '' }
}

$timer.Add_Tick({
    if (-not $script:proc) { return }
    $t1 = Ler-Novo $script:logFile ([ref]$script:logPos)
    $t2 = Ler-Novo $script:errFile ([ref]$script:errPos)
    foreach ($t in @($t1, $t2)) {
        if ($t) {
            foreach ($l in ($t -split "`r?`n")) {
                if ($l.Trim()) { $ui.Log.Text = $ui.Log.Text + ($l.TrimEnd()) + "`r`n" }
            }
            $ui.LogScroll.ScrollToEnd()
        }
    }
    if ($script:proc.HasExited) {
        $cod = $script:proc.ExitCode
        $timer.Stop()
        $script:proc = $null
        if ($cod -eq 0) {
            Mostrar-Etapa 1 'ok'
            $ui.Bar.Value = 100
            Status '着色器预热完成。以后进游戏基本不再卡顿。'
            Log '着色器预热完成（exit 0）' 'ok'
            try { [IO.File]::WriteAllText((Join-Path $script:dest '.preload-done'), (Get-Date -Format s)) } catch {}
            Salvar-Opcoes | Out-Null
            Mostrar-Etapa 2 'ok'
        } else {
            Mostrar-Etapa 1 'fail'
            Status "着色器预热结束，退出码 $cod。可以再次点击「预热着色器」续跑。"
            Log "着色器预热结束，退出码 $cod；已完成的部分会保留，可重复运行。" 'warn'
        }
        Atualizar-Estado2
    }
})

function Iniciar-Preload {
    $exe = Join-Path $script:dest 'target\release\darner.exe'
    $jogoExe = Achar-Jogo
    if (-not $jogoExe) { Status '先选择正确的游戏目录（里面要有 game_scarlett_master.exe）。'; return }
    if ($script:proc) { return }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $logDir = Join-Path $env:LOCALAPPDATA 'darner\logs'
    try { New-Item -ItemType Directory -Path $logDir -Force | Out-Null } catch {}
    $script:logFile = Join-Path $logDir "victory-cn-preload-$stamp.log"
    $script:errFile = $script:logFile + '.err'
    $script:logPos = 0; $script:errPos = 0
    Mostrar-Etapa 1 'run'
    Mostrar-Etapa 2 ''
    $ui.Bar.Value = 45
    Status '正在预热着色器：首次可能需要 30 分钟以上，中途关闭可续跑。'
    Log 'darner.exe preload --all（独立进程，日志实时显示）'
    $ui.Log.Text = ''
    try {
        $script:proc = Start-Process -FilePath $exe -ArgumentList @('preload', '--all', ('"' + $jogoExe + '"')) `
            -WorkingDirectory $script:dest -RedirectStandardOutput $script:logFile -RedirectStandardError $script:errFile `
            -WindowStyle Hidden -PassThru
    } catch {
        $script:proc = $null; Mostrar-Etapa 1 'fail'; Status "启动失败：$($_.Exception.Message)"; return
    }
    $ui.BtnPlay.IsEnabled = $false; $ui.BtnWarm.IsEnabled = $false
    $timer.Start()
}

function Iniciar-Jogo {
    $jogoExe = Achar-Jogo
    if (-not $jogoExe) { Status '未找到游戏：请先选择含 game_scarlett_master.exe 的目录。'; return }
    $arq = Join-Path $script:dest 'darner-settings.txt'
    if (-not (Test-Path -LiteralPath $arq)) { Salvar-Opcoes | Out-Null }
    $ps = Join-Path $script:dest 'scripts\play-nvidia.ps1'
    if (-not (Test-Path -LiteralPath $ps)) { Status '内核脚本缺失，请重新运行安装包修复。'; return }
    if (-not (Test-Path -LiteralPath (Join-Path $script:dest '.preload-done'))) {
        $r = [Windows.MessageBox]::Show("还没有预热着色器，第一次进入游戏可能长时间卡顿。`n现在预热吗？首次约 30 分钟，可中途关闭，之后再点会续跑。", 'Victory-CN', 'YesNo', 'Question')
        if ($r -eq 'Yes') { Iniciar-Preload; return }
    }
    Status '正在启动游戏（首次加载会慢一些）…'
    Log '启动 scripts\play-nvidia.ps1'
    Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ps, '-Exe', $jogoExe) `
        -WorkingDirectory $script:dest -WindowStyle Minimized | Out-Null
}

# ---------------------------------------------------------------- 事件绑定
$ui.AbaInst.Add_Checked({ $ui.PainelInst.Visibility = 'Visible'; $ui.PainelJogo.Visibility = 'Hidden' })
$ui.AbaJogo.Add_Checked({ $ui.PainelInst.Visibility = 'Hidden'; $ui.PainelJogo.Visibility = 'Visible'; Carregar-Opcoes })
$ui.BtnGame.Add_Click({
    $d = New-Object Windows.Forms.FolderBrowserDialog
    if ($d.ShowDialog() -eq 'OK') { $ui.TxtGame.Text = $d.SelectedPath; Atualizar-Estado2 }
})
$ui.TxtGame.Add_LostFocus({ Atualizar-Estado2 })
$ui.BtnWarm.Add_Click({ Iniciar-Preload })
$ui.BtnPlay.Add_Click({ Iniciar-Jogo })
function Abrir-Pasta([string]$caminho) {
    if ([string]::IsNullOrWhiteSpace($caminho)) { return }
    if (-not (Test-Path -LiteralPath $caminho)) {
        try { New-Item -ItemType Directory -Path $caminho -Force | Out-Null } catch { return }
    }
    Start-Process explorer.exe $caminho
}
$ui.BtnSc.Add_Click({
    $ui.BtnSc.IsEnabled = $false
    try { [void](Checar-Kernel) } finally { $ui.BtnSc.IsEnabled = $true }
})
$ui.BtnOpen.Add_Click({ Abrir-Pasta $script:dest })
$ui.BtnDirGame.Add_Click({ Abrir-Pasta $script:jogo })
$ui.BtnDirLog.Add_Click({ Abrir-Pasta (Join-Path $env:LOCALAPPDATA 'darner\logs') })
$ui.BtnDirSd.Add_Click({ Abrir-Pasta (Join-Path $env:LOCALAPPDATA 'darner\cache') })
$ui.BtnPadrao.Add_Click({ Aplicar-Sugestao; $ui.OpNota.Text = '已恢复推荐值：保存后生效。' })
$ui.BtnSalvar.Add_Click({ [void](Salvar-Opcoes) })
$ui.Resumo.Add_MouseLeftButtonUp({ $ui.AbaJogo.IsChecked = $true })

# ---------------------------------------------------------------- 启动
Carregar-Config
$ui.TxtGame.Text = $script:jogo
Montar-Opcoes
if ($SelfTest -or $Shot) { Contar-Pipelines; Atualizar-Estado2 } else { Atualizar-Estado2 }
if ($script:proc) { $timer.Start() }
Status '点「开始游戏」直接进游戏；首次建议先点「预热着色器」。'

if ($SelfTest) {
    $ok = Checar-Kernel
    Write-Output ('SELFTEST OK dest=' + $script:dest + ' game=' + $script:jogo + ' kernel=' + $ok + ' options=' + $script:controles.Count)
    return
}

function Salvar-Tela([string]$arquivo) {
    $w = [int][Math]::Ceiling($win.ActualWidth)
    $h2 = [int][Math]::Ceiling($win.ActualHeight)
    if ($w -lt 10 -or $h2 -lt 10) { return }
    $dpi = 144.0
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int]($w * $dpi / 96)), ([int]($h2 * $dpi / 96)), $dpi, $dpi, ([Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($win.Content)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create($arquivo); $enc.Save($fs); $fs.Close()
}

if ($Shot) {
    $win.Show()
    $pump = { param($n) for ($i = 0; $i -lt $n; $i++) { $win.Dispatcher.Invoke([Windows.Threading.DispatcherPriority]::ApplicationIdle, [System.Action]{}) ; Start-Sleep -Milliseconds 110 } }
    & $pump 8
    Salvar-Tela (Join-Path $Shot 'ui-main.png')
    $ui.AbaJogo.IsChecked = $true
    & $pump 10
    Salvar-Tela (Join-Path $Shot 'ui-options.png')
    $win.Close()
    return
}

if (-not ($SelfTest -or $Shot)) {
    # 窗口先出来，管线统计在内核里跑（约 5 秒），跑完自动刷新那一格
    $win.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Action]{
        try { Contar-Pipelines; Checar-Kernel | Out-Null } catch {}
    }) | Out-Null
}

[void]$win.ShowDialog()
