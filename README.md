# Victory-CN-S

GTA6 启动器 **Victory-CN** 的源码仓库（中文界面 / 完全离线 / 免编译版）。

安装包不放在仓库里，统一发布在 [Releases](https://github.com/ajufeng/Victory-CN-S/releases)；
下载 `Victory-CN-Setup-x.y.z.exe` 双击安装，装完点桌面快捷方式即可进游戏。

## 界面

主界面（自检与启动）：

![主界面](assets/preview-main.png)

游戏选项（21 组）：

![游戏选项](assets/preview-options.png)

## 目录结构

```
src/                 启动器与打包脚本
  Victory-CN.ps1     WPF 设置界面（PowerShell 5.1，UTF-8 BOM）
  Victory-CN.iss     Inno Setup 打包脚本
  jogar.ps1 / jogar.cmd          启动入口
  Victory-CN 设置.cmd            设置界面入口
  说明.txt
payload/             随包内核载荷（repo 布局，脚本按相对路径反推）
  target\release\darner.exe     预编译内核
  scripts\play-nvidia.ps1
  nvidia-sdk\Streamline\bin\x64\...
assets/              图标与预览图
构建安装包.cmd        双击重新编译安装包
```

## 构建

需要 [Inno Setup 6](https://jrsoftware.org/isdl.php)（`ISCC.exe`）。
双击 `构建安装包.cmd`，或：

```powershell
& "C:\Program Files (x86)\Inno Setup 6\ISCC.exe" "src\Victory-CN.iss"
```

产物在 `out\Victory-CN-Setup-<版本>.exe`（`out/` 不入库）。

## 说明

- 完全离线：无网络请求，不检测 Git / Rust / Visual Studio。
- 内核随包提供，无需本机编译。
- 仅 NVIDIA / DLSS，不包含 AMD / FSR 相关内容。
