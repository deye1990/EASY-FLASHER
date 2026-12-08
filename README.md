# 一键刷固件 · MicroPython 板子图形化烧录工具

不用装 Thonny、不用记 esptool 命令，插上 USB，双击就能把 `.py` 文件刷进板子。

给 ESP32 / RP2040 这类跑 MicroPython 的板子用：自动认出插的是哪块板子、检查固件和板子对不对得上、写完逐个文件核对字节数、刷完抓开机日志做自检。

![Windows](https://img.shields.io/badge/Windows-10%20%2F%2011-0078D4?logo=windows)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE?logo=powershell)
![License](https://img.shields.io/badge/license-MIT-green)

---

## 环境要求

| 项目 | 要求 |
| --- | --- |
| 系统 | Windows 10 / 11 |
| 运行环境 | 系统自带的 PowerShell 5.1 + .NET Framework，**不用装 Python、不用装 .NET SDK** |
| 驱动 | ESP32-C3 / S3 的原生 USB 免驱；CH340、CP2102 之类的板子要先装对应驱动 |
| 板子 | 里面必须已经有 MicroPython（见「支持范围」） |

整个文件夹拷到别的电脑就能用，路径带中文也没问题。Mac / Linux 不支持。

## 界面

窗口从上到下四块：

```
① 端口          [COM5 - ESP32-C3        ▾]  [重新检测]
② 固件包        [示例-闪灯 (1 个文件)    ▾]  [导入固件…]
③ 匹配提示      √ 匹配：ESP32C3 的固件 → ESP32C3 的板子
④ 日志区        （逐行显示识别、写入、自检的结果）
                [ 开始刷写 ]  ← 右侧大按钮
```

③ 那行有三种状态：

- `√ 匹配：ESP32C3 的固件 → ESP32C3 的板子`（绿）
- `× 不匹配：这块是 ESP32S3 的固件`（红，点了也会被拦下）
- `? 未标注`（灰，不做型号检查）

## 为什么要有这个东西

给 MicroPython 板子刷固件的常规办法是：打开 Thonny → 连上 → 在文件管理器里一个个拖 `.py` 文件 → 改错了再来一遍。板子多了、文件多了，很容易漏传、传错板子。

这个工具把这件事变成三步：**插线 → 选端口 → 点刷写**。并且会在写之前拦住"固件和板子对不上"这种错。

## 怎么用

1. 把固件放进 `firmware\<名字>\`（见下节「固件包」）；
2. 双击 **一键刷固件.cmd**；
3. 点「重新检测」，下拉框里选端口，型号会写在后面，例如 `COM5 - ESP32-C3`；
4. 点「开始刷写」，等进度条跑完。

日志框会逐行显示：识别到的芯片 → 型号比对结果 → 每个文件的字节数 → 复位后的开机日志。

## 固件包

`firmware\` 下每个子文件夹就是一个固件包：

```
firmware/
└── 我的固件/
    ├── main.py
    ├── config.py
    └── manifest.json
```

`manifest.json` 是可选但强烈建议的：

```json
{
  "name": "我的固件",
  "chip": "ESP32C3",
  "expect": ["CPU", "启动完成"]
}
```

| 字段 | 作用 |
| --- | --- |
| `name` | 列表里显示的名字 |
| `chip` | 这块固件是给哪种芯片的。写 `ESP32C3`、`ESP32S3`、`ESP32C6`、`ESP32`、`RP2040` 等 |
| `expect` | 刷完后开机日志里必须出现的关键词，用来做自检；不写就跳过自检 |

**不写 manifest 也能用**：列表里会标「未标注」，这种情况下不做型号检查，照样能刷；刷成功后工具会按**实测到的芯片**自动补一份 manifest，下次就准了。代码里明写了 `ESP32-S3` / `ESP32-C3` 的，也会被认出来。

导入别人的固件：点「导入固件…」选文件夹，会复制进 `firmware\` 并生成 manifest；重名自动加 `-2` 后缀。

## 刷写时发生了什么

```
枚举串口 → 按 VID/PID 认板子 → 进 raw REPL
    → 读芯片型号 → 和 manifest.chip 比对
        ├─ 不一致：复位板子，停手，一个文件都不写
        └─ 一致：逐文件 base64 写入 → 回读字节数核对
                  → 软复位 → 抓 2.8 秒开机日志 → 检查 expect 关键词
```

几个细节：

- **不会把板子写坏**：型号不对直接停；写入中途出错也停，但已经写进去的文件是完整的（每个文件都是整体写入 + 校验）；
- **卡住能自愈**：连续发 Ctrl-C 打断正在跑的程序；两轮没反应就发复位脉冲再来；
- **DTR/RTS 不会乱拉**：同时拉这两个信号会把 ESP32-C3 按进下载模式，工具只用 RTS 单脉冲做复位。

## 命令行

```powershell
.\flash.ps1                     # 图形界面
.\flash.ps1 -List               # 列出串口 + 固件包
.\flash.ps1 -Probe              # 只识别板子，不刷
.\flash.ps1 -Port COM5          # 刷写（自动挑匹配的固件包）
.\flash.ps1 -Port COM5 -Fw firmware\我的固件
.\flash.ps1 -Port COM5 -Force   # 忽略型号检查强刷
.\flash.ps1 -Import "D:\某固件"  # 导入固件包
```

## 支持范围

| 板子 | 状态 |
| --- | --- |
| ESP32-C3 / S3（原生 USB） | ✅ 插上直接认（`303A:1001` / `303A:4001`） |
| ESP32-C6 / S2 / H2 / 经典 ESP32 / RP2040 | ⚠️ 认不出芯片但能刷：加个 `firmware\xxx\` 固件包即可，工具会连上去问 `os.uname().machine` |
| CH340 / CP2102 串口芯片的板子 | ⚠️ 要先装对应驱动 |
| Arduino / STM32（非 MicroPython） | ❌ 没有 raw REPL，用不了 |

**板子里必须先有 MicroPython**。出厂就带的（合宙、微雪、DFRobot 等）可以直接刷；空白板或装的是 Arduino 固件的，要先用 Thonny「安装或更新 MicroPython」烧一次，之后就一直能用这个工具了。

## 常见问题

**提示「被别的程序占用了」**
Thonny、串口助手、或者另一个刷写窗口还开着，关掉再点「重新检测」。

**提示「还停在 USB 下载模式」**
板子里没有可运行的 MicroPython。用 Thonny 装一次。

**刷完没反应**
看日志里有没有「自检通过」。没通过的话，多半是固件包的 `expect` 写错了，或者这块固件的 `main.py` 启动就崩了——此时接串口助手看完整报错。

**Mac / Linux 能用吗**
不能，脚本是 PowerShell + WinForms 写的。Mac 上用 `mpremote` 或 Thonny。

## 原理

MicroPython 有一个 raw REPL 模式：发 `Ctrl-A` 进去，把代码发过去，发 `Ctrl-D` 执行，返回 `OK + 标准输出 + \x04 + 错误输出 + \x04 + >`。

写文件就是把这段"代码"换成：

```python
f = open('main.py', 'wb')
f.write(ubinascii.a2b_base64(b'...分块...'))
f.close()
print(os.stat('main.py')[6])
```

最后打印的字节数就是校验依据。

## 目录

```
esp32-mpy-flasher/
├── 一键刷固件.cmd          ← 双击入口
├── flash.ps1               ← 全部逻辑（界面 + 命令行）
├── firmware/               ← 固件包，一个子目录一个包
│   ├── README.md           ← 固件包格式
│   └── 示例-闪灯/          ← 验证用，刷进去只打印一行字 + 闪灯
├── LICENSE
└── README.md
```

## 想改它

`flash.ps1` 是一个文件，按功能分了这些函数，改的时候按名字找：

| 函数 | 干什么 |
| --- | --- |
| `Get-EspPorts` | 枚举串口，按 VID/PID 标出芯片型号 |
| `Open-Port` / `Send-Bytes` / `Read-All` | 串口读写，带 300 ms 预热和 3 次重试 |
| `Enter-Raw` | 打断程序、切进 raw REPL、失败时复位重来 |
| `Raw-Exec` | 发一段代码、把 stdout 和 stderr 分开取回 |
| `Put-File` | base64 分块写文件，回读字节数核对 |
| `Get-ChipId` | 问板子要芯片型号 |
| `Get-Manifest` / `Get-FwPacks` / `Import-FwPack` | 固件包的读取与导入 |
| `Flash-Port` | 主流程：识别 → 比对 → 写入 → 自检 |
| `Build-Form` | 界面 |

加一个新芯片的识别，只要在 `Get-ChipId` 里加一条映射。

## 更新日志

**v1.0**
- 自动识别 C3 / S3，蓝牙虚拟串口自动过滤
- 刷前型号比对，不匹配一个文件都不写
- 逐文件写入 + 字节数校验
- 刷后软复位并做启动自检
- 固件包导入，自动生成 manifest
- 图形界面 + 命令行两套入口

## License

MIT，见 [LICENSE](LICENSE)。
