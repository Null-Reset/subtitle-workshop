# 字幕工坊 · 主界面（PowerShell 7 + WPF，扁平化风格）
param([switch]$SelfTest, [string]$AutoTest)

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Security

$ErrorActionPreference = 'Continue'
$AppRoot = Split-Path -Parent $PSCommandPath
. (Join-Path $AppRoot 'core\engine.ps1')
$ErrorActionPreference = 'Continue'

$ConfigPath = Join-Path $AppRoot 'config.json'
$VideoExt = @('.mp4', '.mkv', '.mov', '.avi', '.flv', '.wmv', '.ts', '.m4v', '.webm', '.mpg', '.mpeg', '.rmvb', '.3gp')

function New-DefaultConfig {
    $model = 'C:\Program Files\DAUM\PotPlayer\Module\Whisper\ggml-small.bin'
    if (-not (Test-Path -LiteralPath $model)) { $model = '' }
    return [ordered]@{
        engine          = 'local'
        modelPath       = $model
        language        = 'zh'
        threads         = 0
        concurrency     = 0
        useGpu          = $true
        simplified      = $true
        skipExisting    = $true
        maxChars        = 18
        apiKeyEnc       = ''
        apiModel        = 'qwen-audio-3.1-asr-flash-filetrans'
        apiEndpoint     = 'https://dashscope.aliyuncs.com/api/v1/services/aigc/multimodal-generation/generation'
        apiChunkMinutes = 4
        fileTransEndpoint = 'https://dashscope.aliyuncs.com/api/v1/services/audio/asr/transcription'
        ossEndpoint     = ''
        ossBucket       = ''
        ossAccessKeyId  = ''
        ossAccessKeySecretEnc = ''
        ossPrefix       = 'subtitle-temp'
        ossDeleteAfter  = $true
    }
}

function Load-Config {
    if (Test-Path -LiteralPath $ConfigPath) {
        try {
            $raw = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $cfg = New-DefaultConfig
            foreach ($p in $raw.PSObject.Properties) { if ($cfg.Contains($p.Name)) { $cfg[$p.Name] = $p.Value } }
            return $cfg
        } catch { }
    }
    return (New-DefaultConfig)
}

function Save-Config($cfg) {
    $json = $cfg | ConvertTo-Json -Depth 5
    [IO.File]::WriteAllText($ConfigPath, $json, (New-Object System.Text.UTF8Encoding($false)))
}

function Protect-Key([string]$key) {
    if (-not $key) { return '' }
    $bytes = [Text.Encoding]::UTF8.GetBytes($key)
    $enc = [Security.Cryptography.ProtectedData]::Protect($bytes, $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
    return [Convert]::ToBase64String($enc)
}

function Unprotect-Key([string]$b64) {
    if (-not $b64) { return '' }
    try {
        $enc = [Convert]::FromBase64String($b64)
        $bytes = [Security.Cryptography.ProtectedData]::Unprotect($enc, $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
        return [Text.Encoding]::UTF8.GetString($bytes)
    } catch { return '' }
}

$script:Cfg = Load-Config

# ---------------------------------------------------------------- XAML
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="字幕工坊" Width="1020" Height="724" WindowStartupLocation="CenterScreen"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        FontFamily="Microsoft YaHei UI" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Window.Resources>
    <Style x:Key="PrimaryBtn" TargetType="Button">
      <Setter Property="Foreground" Value="White"/><Setter Property="Background" Value="#0071E3"/>
      <Setter Property="FontSize" Value="14"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="10" Padding="24,10">
              <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#0A7BEA"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Background" Value="#0062C4"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Background" Value="#A9D3F5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="GhostBtn" TargetType="Button">
      <Setter Property="Foreground" Value="#1D1D1F"/><Setter Property="Background" Value="#FFFFFF"/>
      <Setter Property="FontSize" Value="14"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="10" Padding="20,10"
                    BorderBrush="#DCDCE1" BorderThickness="1">
              <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#F2F2F5"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Background" Value="#E8E8EC"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="SegBtn" TargetType="Button">
      <Setter Property="Foreground" Value="#6E6E73"/><Setter Property="Background" Value="Transparent"/>
      <Setter Property="FontSize" Value="13"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="8" Padding="18,6">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#E4E4E9"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="FlatBar" TargetType="ProgressBar">
      <Setter Property="Height" Value="4"/><Setter Property="Background" Value="#EDEDF1"/>
      <Setter Property="Foreground" Value="#0071E3"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ProgressBar">
            <Grid>
              <Border x:Name="PART_Track" Background="{TemplateBinding Background}" CornerRadius="2"/>
              <Border x:Name="PART_Indicator" Background="{TemplateBinding Foreground}" CornerRadius="2" HorizontalAlignment="Left"/>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Field" TargetType="TextBox">
      <Setter Property="Height" Value="34"/><Setter Property="FontSize" Value="13"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Border x:Name="b" Background="#F5F5F7" CornerRadius="8" BorderBrush="#E3E3E8" BorderThickness="1" Padding="10,0">
              <ScrollViewer x:Name="PART_ContentHost" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#0071E3"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="FieldPassword" TargetType="PasswordBox">
      <Setter Property="Height" Value="34"/><Setter Property="FontSize" Value="13"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="PasswordBox">
            <Border x:Name="b" Background="#F5F5F7" CornerRadius="8" BorderBrush="#E3E3E8" BorderThickness="1" Padding="10,0">
              <ScrollViewer x:Name="PART_ContentHost" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#0071E3"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="WinBtn" TargetType="Button">
      <Setter Property="Width" Value="34"/><Setter Property="Height" Value="34"/>
      <Setter Property="Foreground" Value="#6E6E73"/><Setter Property="FontSize" Value="13"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="Transparent" CornerRadius="17">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#E8E8EC"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Border x:Name="RootCard" Background="#F5F5F7" CornerRadius="14" BorderBrush="#E2E2E7" BorderThickness="1">
    <Border.Effect><DropShadowEffect BlurRadius="30" ShadowDepth="2" Opacity="0.22" Color="#000000"/></Border.Effect>
    <Grid>
      <Grid.RowDefinitions>
        <RowDefinition Height="64"/>
        <RowDefinition Height="*"/>
        <RowDefinition Height="80"/>
      </Grid.RowDefinitions>

      <!-- 标题栏 -->
      <Grid Grid.Row="0" x:Name="TitleBar" Background="Transparent">
        <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="26,0,0,0">
          <Border Width="30" Height="30" CornerRadius="9" Background="#1D1D1F">
            <TextBlock Text="字" Foreground="White" FontSize="15" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <StackPanel Margin="12,0,0,0" VerticalAlignment="Center">
            <TextBlock Text="字幕工坊" FontSize="15" FontWeight="SemiBold" Foreground="#1D1D1F"/>
            <TextBlock Text="Whisper 本地识别 · 百炼云端识别" FontSize="11" Foreground="#8E8E93" Margin="0,1,0,0"/>
          </StackPanel>
        </StackPanel>
        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,14,0">
          <Button x:Name="BtnMin" Style="{StaticResource WinBtn}" Content="—" ToolTip="最小化"/>
          <Button x:Name="BtnClose" Style="{StaticResource WinBtn}" Content="✕" ToolTip="关闭" Margin="4,0,0,0"/>
        </StackPanel>
        <Border VerticalAlignment="Bottom" Height="1" Background="#E7E7EB" Margin="20,0,20,0"/>
      </Grid>

      <!-- 主体 -->
      <Grid Grid.Row="1" Margin="26,0,26,0">
        <Grid.RowDefinitions>
          <RowDefinition Height="118"/>
          <RowDefinition Height="54"/>
          <RowDefinition Height="*"/>
        </Grid.RowDefinitions>

        <!-- 拖放区 -->
        <Border x:Name="DropZone" Grid.Row="0" Background="#FFFFFF" CornerRadius="12" AllowDrop="True" Cursor="Hand">
          <Grid>
            <Rectangle RadiusX="12" RadiusY="12" Stroke="#D3D3DA" StrokeThickness="1.2" StrokeDashArray="5 3" IsHitTestVisible="False"/>
            <StackPanel HorizontalAlignment="Center" VerticalAlignment="Center">
              <TextBlock Text="⬇" FontSize="22" Foreground="#0071E3" HorizontalAlignment="Center"/>
              <TextBlock Text="把视频拖到这里，或点击选择文件" FontSize="14" Foreground="#1D1D1F" HorizontalAlignment="Center" Margin="0,6,0,0"/>
              <TextBlock Text="mp4 · mkv · mov · avi · flv · wmv · ts · m4v · webm" FontSize="11" Foreground="#A1A1A6" HorizontalAlignment="Center" Margin="0,4,0,0"/>
            </StackPanel>
          </Grid>
        </Border>

        <!-- 工具条 -->
        <Grid Grid.Row="1">
          <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
            <Button x:Name="BtnAddFiles" Style="{StaticResource GhostBtn}" Content="添加文件" Padding="18,8"/>
            <Button x:Name="BtnAddFolder" Style="{StaticResource GhostBtn}" Content="添加文件夹" Padding="18,8" Margin="10,0,0,0"/>
            <Button x:Name="BtnClear" Style="{StaticResource GhostBtn}" Content="清空列表" Padding="18,8" Margin="10,0,0,0"/>
            <Button x:Name="BtnT2S" Style="{StaticResource GhostBtn}" Content="繁转简字幕" Padding="18,8" Margin="10,0,0,0" ToolTip="把已有 .srt 里的繁体中文就地转成简体"/>
          </StackPanel>
          <Border HorizontalAlignment="Right" VerticalAlignment="Center" Background="#ECECF0" CornerRadius="9" Padding="3">
            <StackPanel Orientation="Horizontal">
              <Button x:Name="BtnSegLocal" Style="{StaticResource SegBtn}" Content="本地 Whisper"/>
              <Button x:Name="BtnSegApi" Style="{StaticResource SegBtn}" Content="百炼云 ASR"/>
            </StackPanel>
          </Border>
        </Grid>

        <!-- 列表 -->
        <Border Grid.Row="2" Background="#FFFFFF" CornerRadius="12" BorderBrush="#ECECF0" BorderThickness="1">
          <Grid>
            <Grid.RowDefinitions>
              <RowDefinition Height="36"/>
              <RowDefinition Height="*"/>
            </Grid.RowDefinitions>
            <Grid Grid.Row="0" Margin="18,0,18,0">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/><ColumnDefinition Width="86"/>
                <ColumnDefinition Width="96"/><ColumnDefinition Width="152"/>
              </Grid.ColumnDefinitions>
              <TextBlock Text="文件名" FontSize="11" Foreground="#8E8E93" VerticalAlignment="Center"/>
              <TextBlock Grid.Column="1" Text="时长" FontSize="11" Foreground="#8E8E93" VerticalAlignment="Center"/>
              <TextBlock Grid.Column="2" Text="状态" FontSize="11" Foreground="#8E8E93" VerticalAlignment="Center"/>
              <TextBlock Grid.Column="3" Text="进度" FontSize="11" Foreground="#8E8E93" VerticalAlignment="Center"/>
            </Grid>
            <Border Grid.Row="0" VerticalAlignment="Bottom" Background="#F0F0F3" Height="1"/>
            <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Padding="0,2,0,8">
              <StackPanel x:Name="ListPanel" Margin="0,2,0,0"/>
            </ScrollViewer>
            <TextBlock x:Name="EmptyHint" Grid.Row="1" Text="列表为空 · 先添加要生成字幕的视频"
                       FontSize="13" Foreground="#B0B0B6" HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Grid>
        </Border>
      </Grid>

      <!-- 底部 -->
      <Grid Grid.Row="2" Margin="26,0,26,0">
        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
          <TextBlock x:Name="StatusText" Text="就绪" FontSize="12" Foreground="#8E8E93" VerticalAlignment="Center"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
          <Button x:Name="BtnSettings" Style="{StaticResource GhostBtn}" Content="设置" Padding="20,10"/>
          <Button x:Name="BtnCancel" Style="{StaticResource GhostBtn}" Content="取消" Padding="20,10" Margin="10,0,0,0" Visibility="Collapsed"/>
          <Button x:Name="BtnStart" Style="{StaticResource PrimaryBtn}" Content="开始生成" Margin="10,0,0,0"/>
        </StackPanel>
      </Grid>

      <!-- 设置浮层 -->
      <Grid x:Name="SettingsMask" Grid.RowSpan="3" Background="#66000000" Visibility="Collapsed">
        <Border Width="600" MaxHeight="640" Background="#FFFFFF" CornerRadius="16" VerticalAlignment="Center" HorizontalAlignment="Center">
          <Grid Margin="28,22,28,20">
            <Grid.RowDefinitions>
              <RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>
            <StackPanel>
              <TextBlock Text="设置" FontSize="18" FontWeight="SemiBold" Foreground="#1D1D1F"/>
              <TextBlock Text="配置两条识别链路，密钥仅保存在本机（Windows DPAPI 加密）" FontSize="11" Foreground="#8E8E93" Margin="0,4,0,0"/>
            </StackPanel>
            <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,16,0,0" Padding="0,0,18,0">
              <StackPanel>
                <TextBlock Text="本地 Whisper" FontSize="12" FontWeight="SemiBold" Foreground="#1D1D1F"/>
                <TextBlock Text="模型文件（.bin）" FontSize="11" Foreground="#8E8E93" Margin="0,10,0,4"/>
                <Grid>
                  <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                  <TextBox x:Name="TxtModel" Style="{StaticResource Field}"/>
                  <Button Grid.Column="1" x:Name="BtnBrowseModel" Style="{StaticResource GhostBtn}" Content="浏览" Padding="14,6" Margin="8,0,0,0" Height="34"/>
                </Grid>
                <Grid Margin="0,10,0,0">
                  <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                  <StackPanel>
                    <TextBlock Text="语言" FontSize="11" Foreground="#8E8E93" Margin="0,0,0,4"/>
                    <Button x:Name="BtnLang" Style="{StaticResource GhostBtn}" Content="中文 ▾" Padding="14,6" Height="34" HorizontalContentAlignment="Left"/>
                  </StackPanel>
                  <StackPanel Grid.Column="1" Margin="12,0,0,0">
                    <TextBlock Text="线程/任务（0=自动）" FontSize="11" Foreground="#8E8E93" Margin="0,0,0,4"/>
                    <TextBox x:Name="TxtThreads" Style="{StaticResource Field}"/>
                  </StackPanel>
                  <StackPanel Grid.Column="2" Margin="12,0,0,0">
                    <TextBlock Text="并发任务（0=自动）" FontSize="11" Foreground="#8E8E93" Margin="0,0,0,4"/>
                    <TextBox x:Name="TxtConc" Style="{StaticResource Field}"/>
                  </StackPanel>
                </Grid>

                <Border Height="1" Background="#EFEFF2" Margin="0,18,0,14"/>
                <TextBlock Text="阿里云百炼 ASR" FontSize="12" FontWeight="SemiBold" Foreground="#1D1D1F"/>
                <TextBlock Text="API Key（sk- 开头）" FontSize="11" Foreground="#8E8E93" Margin="0,10,0,4"/>
                <PasswordBox x:Name="PwdKey" Style="{StaticResource FieldPassword}"/>
                <Grid Margin="0,10,0,0">
                  <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                  <StackPanel>
                    <TextBlock Text="模型" FontSize="11" Foreground="#8E8E93" Margin="0,0,0,4"/>
                    <TextBox x:Name="TxtApiModel" Style="{StaticResource Field}"/>
                  </StackPanel>
                  <StackPanel Grid.Column="1" Margin="12,0,0,0">
                    <TextBlock Text="分片时长（分钟）" FontSize="11" Foreground="#8E8E93" Margin="0,0,0,4"/>
                    <TextBox x:Name="TxtChunk" Style="{StaticResource Field}"/>
                  </StackPanel>
                </Grid>
                <TextBlock Text="短音频接口（asr-flash）" FontSize="11" Foreground="#8E8E93" Margin="0,10,0,4"/>
                <TextBox x:Name="TxtApiEndpoint" Style="{StaticResource Field}" FontSize="11"/>
                <TextBlock Text="长音频接口（filetrans）" FontSize="11" Foreground="#8E8E93" Margin="0,10,0,4"/>
                <TextBox x:Name="TxtFileTransEndpoint" Style="{StaticResource Field}" FontSize="11"/>

                <Border Height="1" Background="#EFEFF2" Margin="0,18,0,14"/>
                <TextBlock Text="阿里云 OSS 临时音频中转" FontSize="12" FontWeight="SemiBold" Foreground="#1D1D1F"/>
                <TextBlock Text="只上传抽取后的 MP3，不上传原视频；密钥使用 DPAPI 加密" FontSize="10.5" Foreground="#8E8E93" Margin="0,4,0,0"/>
                <Grid Margin="0,10,0,0">
                  <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                  <StackPanel>
                    <TextBlock Text="Endpoint" FontSize="11" Foreground="#8E8E93" Margin="0,0,0,4"/>
                    <TextBox x:Name="TxtOssEndpoint" Style="{StaticResource Field}" FontSize="11"/>
                  </StackPanel>
                  <StackPanel Grid.Column="1" Margin="12,0,0,0">
                    <TextBlock Text="Bucket" FontSize="11" Foreground="#8E8E93" Margin="0,0,0,4"/>
                    <TextBox x:Name="TxtOssBucket" Style="{StaticResource Field}"/>
                  </StackPanel>
                </Grid>
                <TextBlock Text="AccessKeyId" FontSize="11" Foreground="#8E8E93" Margin="0,10,0,4"/>
                <TextBox x:Name="TxtOssAccessKeyId" Style="{StaticResource Field}"/>
                <TextBlock Text="AccessKeySecret" FontSize="11" Foreground="#8E8E93" Margin="0,10,0,4"/>
                <PasswordBox x:Name="PwdOssSecret" Style="{StaticResource FieldPassword}"/>
                <TextBlock Text="临时目录前缀" FontSize="11" Foreground="#8E8E93" Margin="0,10,0,4"/>
                <TextBox x:Name="TxtOssPrefix" Style="{StaticResource Field}"/>
                <CheckBox x:Name="ChkOssDelete" Content="识别结束后删除 OSS 临时音频" FontSize="12" Foreground="#1D1D1F" Margin="0,12,0,0"/>

                <Border Height="1" Background="#EFEFF2" Margin="0,18,0,14"/>
                <TextBlock Text="通用" FontSize="12" FontWeight="SemiBold" Foreground="#1D1D1F"/>
                <Grid Margin="0,10,0,0">
                  <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                  <StackPanel>
                    <TextBlock Text="单行最多字数" FontSize="11" Foreground="#8E8E93" Margin="0,0,0,4"/>
                    <TextBox x:Name="TxtMaxChars" Style="{StaticResource Field}"/>
                  </StackPanel>
                </Grid>
                <CheckBox x:Name="ChkSimple" Content="中文自动繁转简" FontSize="12" Foreground="#1D1D1F" Margin="0,14,0,0"/>
                <CheckBox x:Name="ChkSkip" Content="已存在同名 .srt 时跳过" FontSize="12" Foreground="#1D1D1F" Margin="0,10,0,0"/>
                <CheckBox x:Name="ChkGpu" Content="使用 GPU（Vulkan，NVIDIA / AMD / Intel 均可）" FontSize="12" Foreground="#1D1D1F" Margin="0,10,0,0"/>
                <TextBlock Text="需 ≥3GB 空闲显存；不足或出错会自动回落 CPU" FontSize="10.5" Foreground="#A1A1A6" Margin="0,4,0,0"/>
              </StackPanel>
            </ScrollViewer>
            <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,16,0,0">
              <Button x:Name="BtnSettingsCancel" Style="{StaticResource GhostBtn}" Content="取消" Padding="20,8"/>
              <Button x:Name="BtnSettingsSave" Style="{StaticResource PrimaryBtn}" Content="保存" Padding="24,8" Margin="10,0,0,0"/>
            </StackPanel>
          </Grid>
        </Border>
      </Grid>
    </Grid>
  </Border>
</Window>
'@

$reader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
$win = [Windows.Markup.XamlReader]::Load($reader)

try {
    $icoPath = Join-Path $AppRoot '字幕工坊.ico'
    if (Test-Path -LiteralPath $icoPath) {
        $decoder = [Windows.Media.Imaging.BitmapDecoder]::Create([Uri]::new($icoPath), 'None', 'OnLoad')
        $win.Icon = $decoder.Frames[0]
    }
} catch { }

if ($SelfTest) {
    "XAML 解析成功，窗口标题=" + $win.Title + " 尺寸=" + $win.Width + "x" + $win.Height
    return
}

$ui = @{}
foreach ($n in 'TitleBar', 'BtnMin', 'BtnClose', 'DropZone', 'BtnAddFiles', 'BtnAddFolder', 'BtnClear', 'BtnT2S',
    'BtnSegLocal', 'BtnSegApi', 'ListPanel', 'EmptyHint', 'StatusText', 'BtnSettings', 'BtnCancel', 'BtnStart',
    'SettingsMask', 'TxtModel', 'BtnBrowseModel', 'BtnLang', 'TxtThreads', 'TxtConc', 'PwdKey', 'TxtApiModel', 'TxtChunk',
    'TxtApiEndpoint', 'TxtFileTransEndpoint', 'TxtOssEndpoint', 'TxtOssBucket', 'TxtOssAccessKeyId', 'PwdOssSecret',
    'TxtOssPrefix', 'ChkOssDelete', 'TxtMaxChars', 'ChkSimple', 'ChkSkip', 'ChkGpu', 'BtnSettingsCancel', 'BtnSettingsSave') {
    $ui[$n] = $win.FindName($n)
}

# ---------------------------------------------------------------- 状态
$script:Items = New-Object System.Collections.Generic.List[object]
$script:Rows = @{}
$script:Worker = $null
$script:JobFile = $null
$script:LogFile = $null
$script:LogIndex = 0
$script:Running = $false
$script:CancelRequested = $false
$script:Conc = 0
$script:ThreadsPerJob = 0
$script:TotalItems = 0
$script:Finished = @{}
$script:Timer = New-Object Windows.Threading.DispatcherTimer
$script:Timer.Interval = [TimeSpan]::FromMilliseconds(350)

function Format-Duration([double]$sec) {
    if ($sec -le 0) { return '—' }
    $ts = [TimeSpan]::FromSeconds($sec)
    if ($ts.TotalHours -ge 1) { return ('{0}:{1:00}:{2:00}' -f [int][Math]::Floor($ts.TotalHours), $ts.Minutes, $ts.Seconds) }
    return ('{0}:{1:00}' -f $ts.Minutes, $ts.Seconds)
}

function Brush([string]$hex) {
    return [Windows.Media.BrushConverter]::new().ConvertFromString($hex)
}

function Set-EngineUI {
    $isLocal = ($script:Cfg.engine -eq 'local')
    $ui['BtnSegLocal'].Background = $(if ($isLocal) { [Windows.Media.Brushes]::White } else { [Windows.Media.Brushes]::Transparent })
    $ui['BtnSegLocal'].Foreground = $(if ($isLocal) { Brush '#1D1D1F' } else { Brush '#6E6E73' })
    $ui['BtnSegApi'].Background = $(if ($isLocal) { [Windows.Media.Brushes]::Transparent } else { [Windows.Media.Brushes]::White })
    $ui['BtnSegApi'].Foreground = $(if ($isLocal) { Brush '#6E6E73' } else { Brush '#1D1D1F' })
}

function New-Row($index, $item) {
    $g = New-Object Windows.Controls.Grid
    $g.Height = 46
    $g.Background = [Windows.Media.Brushes]::White
    foreach ($w in 1, 86, 96, 152) {
        $cd = New-Object Windows.Controls.ColumnDefinition
        if ($w -eq 1) { $cd.Width = New-Object Windows.GridLength(1, [Windows.GridUnitType]::Star) }
        else { $cd.Width = New-Object Windows.GridLength($w) }
        $g.ColumnDefinitions.Add($cd)
    }
    $g.Margin = New-Object Windows.Thickness(18, 0, 18, 0)

    $name = New-Object Windows.Controls.TextBlock
    $name.Text = $item.Name
    $name.FontSize = 13
    $name.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#1D1D1F')
    $name.VerticalAlignment = 'Center'
    $name.TextTrimming = 'CharacterEllipsis'
    $name.ToolTip = $item.Path
    $g.Children.Add($name) | Out-Null

    $dur = New-Object Windows.Controls.TextBlock
    $dur.Text = $item.DurationText
    $dur.FontSize = 12
    $dur.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#8E8E93')
    $dur.VerticalAlignment = 'Center'
    [Windows.Controls.Grid]::SetColumn($dur, 1)
    $g.Children.Add($dur) | Out-Null

    $pill = New-Object Windows.Controls.Border
    $pill.CornerRadius = 9
    $pill.Padding = New-Object Windows.Thickness(9, 3, 9, 3)
    $pill.HorizontalAlignment = 'Left'
    $pill.VerticalAlignment = 'Center'
    $pill.Background = [Windows.Media.BrushConverter]::new().ConvertFromString('#F0F0F3')
    $pillText = New-Object Windows.Controls.TextBlock
    $pillText.Text = '等待'
    $pillText.FontSize = 11
    $pillText.Foreground = [Windows.Media.BrushConverter]::new().ConvertFromString('#6E6E73')
    $pill.Child = $pillText
    [Windows.Controls.Grid]::SetColumn($pill, 2)
    $g.Children.Add($pill) | Out-Null

    $bar = New-Object Windows.Controls.ProgressBar
    $bar.Style = $win.Resources['FlatBar']
    $bar.Width = 132
    $bar.Height = 4
    $bar.Value = 0
    $bar.HorizontalAlignment = 'Left'
    $bar.VerticalAlignment = 'Center'
    [Windows.Controls.Grid]::SetColumn($bar, 3)
    $g.Children.Add($bar) | Out-Null

    $g.Add_MouseDown({
            param($s, $e)
            if ($e.ClickCount -eq 2 -and $item.Path) {
                Start-Process explorer.exe "/select,`"$($item.Path)`""
            }
        }.GetNewClosure())

    $script:Rows[$index] = @{ Status = $pillText; Pill = $pill; Bar = $bar; Row = $g }
    return $g
}

function Set-RowStatus($index, [string]$state, [double]$progress, [string]$msg) {
    $r = $script:Rows[$index]
    if (-not $r) { return }
    $map = @{
        pending = @('等待', '#6E6E73', '#F0F0F3'); running = @('识别中', '#0071E3', '#E7F1FC')
        done    = @('完成', '#1E8E3E', '#E6F5EA'); error = @('失败', '#C62828', '#FDECEC')
        skipped = @('跳过', '#B26A00', '#FFF4E0')
    }
    $m = $map[$state]
    if ($m) {
        $bc = [Windows.Media.BrushConverter]::new()
        $r.Status.Text = $m[0]
        $r.Status.Foreground = $bc.ConvertFromString($m[1])
        $r.Pill.Background = $bc.ConvertFromString($m[2])
    }
    if ($progress -ge 0) { $r.Bar.Value = [Math]::Min(100, [Math]::Max(0, $progress)) }
    $r.Row.ToolTip = $msg
}

function Update-EmptyHint {
    $vis = if ($script:Items.Count -eq 0) { 'Visible' } else { 'Collapsed' }
    $ui['EmptyHint'].Visibility = $vis
}

function Add-VideoFile([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return }
    $ext = [IO.Path]::GetExtension($path).ToLowerInvariant()
    if ($VideoExt -notcontains $ext) { return }
    if ($script:Items | Where-Object { $_.Path -eq $path }) { return }
    $dur = 0
    try { $dur = Get-MediaDuration -Path $path } catch { }
    $idx = $script:Items.Count
    $item = [pscustomobject]@{
        Path = $path; Name = [IO.Path]::GetFileName($path)
        Duration = $dur; DurationText = (Format-Duration $dur)
    }
    $script:Items.Add($item)
    $ui['ListPanel'].Children.Add((New-Row $idx $item)) | Out-Null
    Update-EmptyHint
}

function Add-Paths([string[]]$paths) {
    foreach ($p in $paths) {
        if (Test-Path -LiteralPath $p -PathType Container) {
            Get-ChildItem -LiteralPath $p -File | Where-Object { $VideoExt -contains $_.Extension.ToLowerInvariant() } | ForEach-Object { Add-VideoFile $_.FullName }
        } else { Add-VideoFile $p }
    }
}

# ---------------------------------------------------------------- 交互
$ui['TitleBar'].Add_MouseLeftButtonDown({ try { $win.DragMove() } catch { } })
$ui['BtnMin'].Add_Click({ $win.WindowState = 'Minimized' })
$ui['BtnClose'].Add_Click({
        if ($script:Running) {
            try { [IO.File]::WriteAllText("$($script:JobFile).cancel", 'x') } catch { }
            try { & taskkill /T /F /PID $script:Worker.Id 2>&1 | Out-Null } catch { }
        }
        $win.Close()
    })

$ui['DropZone'].Add_MouseLeftButtonUp({
        $dlg = New-Object Windows.Forms.OpenFileDialog
        $dlg.Multiselect = $true
        $dlg.Filter = '视频文件|*.mp4;*.mkv;*.mov;*.avi;*.flv;*.wmv;*.ts;*.m4v;*.webm;*.mpg;*.mpeg;*.rmvb;*.3gp|所有文件|*.*'
        if ($dlg.ShowDialog() -eq 'OK') { Add-Paths $dlg.FileNames }
    })

$ui['BtnAddFiles'].Add_Click({
        $dlg = New-Object Windows.Forms.OpenFileDialog
        $dlg.Multiselect = $true
        $dlg.Filter = '视频文件|*.mp4;*.mkv;*.mov;*.avi;*.flv;*.wmv;*.ts;*.m4v;*.webm;*.mpg;*.mpeg;*.rmvb;*.3gp|所有文件|*.*'
        if ($dlg.ShowDialog() -eq 'OK') { Add-Paths $dlg.FileNames }
    })

$ui['BtnAddFolder'].Add_Click({
        $dlg = New-Object Windows.Forms.FolderBrowserDialog
        $dlg.Description = '选择包含视频的文件夹'
        if ($dlg.ShowDialog() -eq 'OK') { Add-Paths @($dlg.SelectedPath) }
    })

$ui['BtnClear'].Add_Click({
        if ($script:Running) { return }
        $script:Items.Clear(); $script:Rows = @{}
        $ui['ListPanel'].Children.Clear()
        Update-EmptyHint
        $ui['StatusText'].Text = '就绪'
    })

$ui['BtnT2S'].Add_Click({
        $dlg = New-Object Windows.Forms.FolderBrowserDialog
        $dlg.Description = '选择包含 .srt 字幕的文件夹（会包含子文件夹）'
        if ($dlg.ShowDialog() -ne 'OK') { return }
        $files = @(Get-ChildItem -LiteralPath $dlg.SelectedPath -Filter '*.srt' -Recurse -File -ErrorAction SilentlyContinue)
        if ($files.Count -eq 0) {
            [Windows.MessageBox]::Show('该文件夹里没有 .srt 字幕文件。', '繁转简', 'OK', 'Information') | Out-Null
            return
        }
        $answer = [Windows.MessageBox]::Show("找到 $($files.Count) 个字幕文件，就地转换为简体（覆盖原文件）？", '繁转简', 'YesNo', 'Question')
        if ($answer -ne 'Yes') { return }
        $changed = 0; $failed = 0
        $dataDir = Join-Path $AppRoot 'data'
        foreach ($f in $files) {
            try { if (Convert-SubtitleFile -Path $f.FullName -DataDir $dataDir) { $changed++ } }
            catch { $failed++ }
        }
        $ui['StatusText'].Text = "繁转简完成：$changed 个已更新，$failed 个失败"
    })

$ui['DropZone'].Add_Drop({
        param($s, $e)
        if ($e.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) {
            Add-Paths ([string[]]$e.Data.GetData([Windows.DataFormats]::FileDrop))
        }
    })
$ui['DropZone'].Add_DragOver({
        param($s, $e)
        if ($e.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { $e.Effects = 'Copy' } else { $e.Effects = 'None' }
        $e.Handled = $true
    })

$ui['BtnSegLocal'].Add_Click({ $script:Cfg.engine = 'local'; Set-EngineUI; Save-Config $script:Cfg })
$ui['BtnSegApi'].Add_Click({ $script:Cfg.engine = 'api'; Set-EngineUI; Save-Config $script:Cfg })

# ---------------------------------------------------------------- 设置
$script:LangMap = @(@('zh', '中文'), @('en', '英语'), @('ja', '日语'), @('ko', '韩语'), @('auto', '自动检测'))

function Update-LangButton {
    $hit = $script:LangMap | Where-Object { $_[0] -eq $script:Cfg.language } | Select-Object -First 1
    $label = if ($hit) { $hit[1] } else { '中文' }
    $ui['BtnLang'].Content = "$label ▾"
}

$langMenu = New-Object Windows.Controls.ContextMenu
foreach ($pair in $script:LangMap) {
    $mi = New-Object Windows.Controls.MenuItem
    $mi.Header = $pair[1]
    $mi.Tag = $pair[0]
    $mi.Add_Click({
            param($s, $e)
            $script:Cfg.language = [string]$s.Tag
            Update-LangButton
        })
    $langMenu.Items.Add($mi) | Out-Null
}
$langMenu.PlacementTarget = $ui['BtnLang']
$langMenu.Placement = 'Bottom'
$ui['BtnLang'].ContextMenu = $langMenu
$ui['BtnLang'].Add_Click({ $ui['BtnLang'].ContextMenu.IsOpen = $true })

function Open-Settings {
    $ui['TxtModel'].Text = [string]$script:Cfg.modelPath
    Update-LangButton
    $ui['TxtThreads'].Text = [string]$script:Cfg.threads
    $ui['TxtConc'].Text = [string]$script:Cfg.concurrency
    $ui['PwdKey'].Password = Unprotect-Key ([string]$script:Cfg.apiKeyEnc)
    $ui['TxtApiModel'].Text = [string]$script:Cfg.apiModel
    $ui['TxtApiEndpoint'].Text = [string]$script:Cfg.apiEndpoint
    $ui['TxtFileTransEndpoint'].Text = [string]$script:Cfg.fileTransEndpoint
    $ui['TxtOssEndpoint'].Text = [string]$script:Cfg.ossEndpoint
    $ui['TxtOssBucket'].Text = [string]$script:Cfg.ossBucket
    $ui['TxtOssAccessKeyId'].Text = [string]$script:Cfg.ossAccessKeyId
    $ui['PwdOssSecret'].Password = Unprotect-Key ([string]$script:Cfg.ossAccessKeySecretEnc)
    $ui['TxtOssPrefix'].Text = [string]$script:Cfg.ossPrefix
    $ui['ChkOssDelete'].IsChecked = [bool]$script:Cfg.ossDeleteAfter
    $ui['TxtChunk'].Text = [string]$script:Cfg.apiChunkMinutes
    $ui['TxtMaxChars'].Text = [string]$script:Cfg.maxChars
    $ui['ChkSimple'].IsChecked = [bool]$script:Cfg.simplified
    $ui['ChkSkip'].IsChecked = [bool]$script:Cfg.skipExisting
$ui['ChkGpu'].IsChecked = [bool]$script:Cfg.useGpu
    $ui['SettingsMask'].Visibility = 'Visible'
}

$ui['BtnSettings'].Add_Click({ Open-Settings })
$ui['BtnSettingsCancel'].Add_Click({ $ui['SettingsMask'].Visibility = 'Collapsed' })
$ui['BtnBrowseModel'].Add_Click({
        $dlg = New-Object Windows.Forms.OpenFileDialog
        $dlg.Filter = 'Whisper 模型|*.bin|所有文件|*.*'
        $dlg.InitialDirectory = 'C:\Program Files\DAUM\PotPlayer\Module\Whisper'
        if ($dlg.ShowDialog() -eq 'OK') { $ui['TxtModel'].Text = $dlg.FileName }
    })

$ui['BtnSettingsSave'].Add_Click({
        $script:Cfg.modelPath = $ui['TxtModel'].Text.Trim()
        $n = 0
        if ([int]::TryParse($ui['TxtThreads'].Text, [ref]$n)) { $script:Cfg.threads = $n }
        $cc = 0
        if ([int]::TryParse($ui['TxtConc'].Text, [ref]$cc) -and $cc -ge 0) { $script:Cfg.concurrency = $cc }
        $script:Cfg.apiKeyEnc = Protect-Key $ui['PwdKey'].Password
        $script:Cfg.apiModel = $ui['TxtApiModel'].Text.Trim()
        $script:Cfg.apiEndpoint = $ui['TxtApiEndpoint'].Text.Trim()
        $script:Cfg.fileTransEndpoint = $ui['TxtFileTransEndpoint'].Text.Trim()
        $script:Cfg.ossEndpoint = $ui['TxtOssEndpoint'].Text.Trim()
        $script:Cfg.ossBucket = $ui['TxtOssBucket'].Text.Trim()
        $script:Cfg.ossAccessKeyId = $ui['TxtOssAccessKeyId'].Text.Trim()
        $script:Cfg.ossAccessKeySecretEnc = Protect-Key $ui['PwdOssSecret'].Password
        $script:Cfg.ossPrefix = $ui['TxtOssPrefix'].Text.Trim().Trim('/')
        $script:Cfg.ossDeleteAfter = [bool]$ui['ChkOssDelete'].IsChecked
        $c = 4
        if ([int]::TryParse($ui['TxtChunk'].Text, [ref]$c) -and $c -gt 0) { $script:Cfg.apiChunkMinutes = $c }
        $mc = 18
        if ([int]::TryParse($ui['TxtMaxChars'].Text, [ref]$mc) -and $mc -ge 8) { $script:Cfg.maxChars = $mc }
        $script:Cfg.simplified = [bool]$ui['ChkSimple'].IsChecked
        $script:Cfg.skipExisting = [bool]$ui['ChkSkip'].IsChecked
$script:Cfg.useGpu = [bool]$ui['ChkGpu'].IsChecked
        Save-Config $script:Cfg
        $ui['SettingsMask'].Visibility = 'Collapsed'
        $ui['StatusText'].Text = '设置已保存'
    })

# ---------------------------------------------------------------- 运行
function Start-JobRun {
    $apiKey = Unprotect-Key ([string]$script:Cfg.apiKeyEnc)
    $ossSecret = Unprotect-Key ([string]$script:Cfg.ossAccessKeySecretEnc)
    if ($script:Cfg.engine -eq 'api' -and -not $apiKey) {
        [Windows.MessageBox]::Show('请先在“设置”里填写百炼 API Key。', '字幕工坊', 'OK', 'Information') | Out-Null
        Open-Settings
        return
    }
    if ($script:Cfg.engine -eq 'api' -and [string]$script:Cfg.apiModel -like '*-filetrans') {
        if (-not $script:Cfg.ossEndpoint -or -not $script:Cfg.ossBucket -or -not $script:Cfg.ossAccessKeyId -or -not $ossSecret) {
            [Windows.MessageBox]::Show('filetrans 需要公网音频 URL，请先在“设置”里完整填写 OSS 配置。', '字幕工坊', 'OK', 'Information') | Out-Null
            Open-Settings
            return
        }
    }
    if ($script:Cfg.engine -eq 'local') {
        if (-not $script:Cfg.modelPath -or -not (Test-Path -LiteralPath $script:Cfg.modelPath)) {
            [Windows.MessageBox]::Show('未找到 Whisper 模型文件，请在“设置”里指定。', '字幕工坊', 'OK', 'Information') | Out-Null
            Open-Settings
            return
        }
    }

    $script:JobFile = Join-Path ([IO.Path]::GetTempPath()) ('subjob_' + [Guid]::NewGuid().ToString('N') + '.json')
    $script:LogFile = "$($script:JobFile).log"
    $script:LogIndex = 0
    New-Item -ItemType File -Path $script:LogFile -Force | Out-Null

    $payload = @{
        log         = $script:LogFile
        concurrency = [int]$script:Cfg.concurrency
        items       = @($script:Items | ForEach-Object { $_.Path })
        config = @{
            engine = $script:Cfg.engine; modelPath = $script:Cfg.modelPath; language = $script:Cfg.language
            threads = $script:Cfg.threads; simplified = $script:Cfg.simplified; skipExisting = $script:Cfg.skipExisting; useGpu = $script:Cfg.useGpu
            maxChars = $script:Cfg.maxChars; apiKey = $apiKey; apiModel = $script:Cfg.apiModel
            apiEndpoint = $script:Cfg.apiEndpoint; apiChunkMinutes = $script:Cfg.apiChunkMinutes
            fileTransEndpoint = $script:Cfg.fileTransEndpoint; ossEndpoint = $script:Cfg.ossEndpoint
            ossBucket = $script:Cfg.ossBucket; ossAccessKeyId = $script:Cfg.ossAccessKeyId; ossAccessKeySecret = $ossSecret
            ossPrefix = $script:Cfg.ossPrefix; ossDeleteAfter = $script:Cfg.ossDeleteAfter
        }
    }
    $json = $payload | ConvertTo-Json -Depth 6
    [IO.File]::WriteAllText($script:JobFile, $json, (New-Object System.Text.UTF8Encoding($false)))

    $pwsh = (Get-Process -Id $PID).Path
    if (-not $pwsh) { $pwsh = 'pwsh.exe' }
    $worker = Join-Path $AppRoot 'core\worker.ps1'
    $argStr = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Job "{1}"' -f $worker, $script:JobFile
    $script:Worker = Start-Process -FilePath $pwsh -ArgumentList $argStr -WindowStyle Hidden -PassThru

    $script:Running = $true
    $script:CancelRequested = $false
    $script:Timer.Start()
    $ui['BtnStart'].IsEnabled = $false
    $ui['BtnCancel'].Visibility = 'Visible'
    $script:Finished = @{}
    $ui['StatusText'].Text = "正在生成 0/$($script:Items.Count)"
}

function Stop-JobRun {
    $script:CancelRequested = $true
    try { [IO.File]::WriteAllText("$($script:JobFile).cancel", 'x') } catch { }
    Start-Sleep -Milliseconds 200
    if ($script:Worker -and -not $script:Worker.HasExited) {
        try { & taskkill /T /F /PID $script:Worker.Id 2>&1 | Out-Null } catch { }
    }
}

function Finish-JobRun([string]$text) {
    $script:Running = $false
    $script:Timer.Stop()
    $ui['BtnStart'].IsEnabled = $true
    $ui['BtnCancel'].Visibility = 'Collapsed'
    if ($text) { $ui['StatusText'].Text = $text }
    try { Remove-Item -LiteralPath $script:JobFile, $script:LogFile -Force -ErrorAction SilentlyContinue } catch { }
}

$ui['BtnStart'].Add_Click({
        if ($script:Running) { return }
        if ($script:Items.Count -eq 0) {
            [Windows.MessageBox]::Show('请先添加视频文件。', '字幕工坊', 'OK', 'Information') | Out-Null
            return
        }
        foreach ($i in 0..($script:Items.Count - 1)) { Set-RowStatus $i 'pending' 0 '' }
        Start-JobRun
    })

$ui['BtnCancel'].Add_Click({
        if (-not $script:Running) { return }
        $ui['StatusText'].Text = '正在取消…'
        Stop-JobRun
    })

$script:Timer.Add_Tick({
        if (-not $script:LogFile -or -not (Test-Path -LiteralPath $script:LogFile)) { return }
        $lines = @()
        try { $lines = [IO.File]::ReadAllLines($script:LogFile) } catch { return }
        for ($k = $script:LogIndex; $k -lt $lines.Count; $k++) {
            $line = $lines[$k]
            if (-not $line) { continue }
            try { $ev = $line | ConvertFrom-Json } catch { continue }
            if ($ev.PSObject.Properties.Name -contains 'finished') {
                $script:LogIndex = $lines.Count
                if ($script:CancelRequested) { Finish-JobRun '已取消' }
                else {
                    $skip = 0
                    if ($null -ne $ev.skipped) { $skip = [int]$ev.skipped }
                    Finish-JobRun "完成：成功 $($ev.ok)，失败 $($ev.fail)，跳过 $skip · 并发 $($script:Conc)"
                }
                return
            }
            if ($null -ne $ev.conc) { $script:Conc = [int]$ev.conc }
            if ($null -ne $ev.threads) { $script:ThreadsPerJob = [int]$ev.threads }
            if ($null -ne $ev.total) { $script:TotalItems = [int]$ev.total }
            if ($null -ne $ev.i) {
                $idx = [int]$ev.i
                $p = if ($null -ne $ev.p) { [double]$ev.p } else { -1 }
                Set-RowStatus $idx ([string]$ev.s) $p ([string]$ev.m)
                if ($ev.PSObject.Properties.Name -contains 'end' -and $ev.end) {
                    if (-not $script:Finished.ContainsKey($idx)) { $script:Finished[$idx] = $true }
                    $ui['StatusText'].Text = "已完成 $($script:Finished.Count)/$($script:Items.Count) · 并发 $($script:Conc) · 每任务 $($script:ThreadsPerJob) 线程"
                }
            }
        }
        $script:LogIndex = $lines.Count

        if ($script:Worker -and $script:Worker.HasExited -and $script:Running) {
            $finished = $false
            try {
                $tail = [IO.File]::ReadAllLines($script:LogFile) | Select-Object -Last 1
                if ($tail -match 'finished') { $finished = $true }
            } catch { }
            if (-not $finished) { Finish-JobRun '任务进程已退出（可能被中断），请查看结果' }
        }
    })

$win.Add_Closed({
        if ($script:Running) { Stop-JobRun }
    })

Set-EngineUI
Update-EmptyHint
$ui['StatusText'].Text = '就绪 · ' + $(if ($script:Cfg.engine -eq 'local') { '本地 Whisper' } else { '百炼云 ASR' })

if ($AutoTest) {
    $autoLog = Join-Path $AppRoot 'logs\autotest.txt'
    Add-VideoFile $AutoTest
    Start-JobRun
    $script:autoTimer = New-Object Windows.Threading.DispatcherTimer
    $script:autoTimer.Interval = [TimeSpan]::FromMilliseconds(800)
    $script:autoTimer.Add_Tick({
            $lines = @()
            $lines += 'status=' + $ui['StatusText'].Text
            foreach ($k in ($script:Rows.Keys | Sort-Object)) {
                $lines += ("row[{0}]={1} bar={2}" -f $k, $script:Rows[$k].Status.Text, $script:Rows[$k].Bar.Value)
            }
            [IO.File]::WriteAllText($autoLog, ($lines -join "`r`n"), (New-Object Text.UTF8Encoding($false)))
            if (-not $script:Running) {
                $script:autoTimer.Stop()
                $win.Close()
            }
        })
    $script:autoTimer.Start()
}

$win.ShowDialog() | Out-Null
