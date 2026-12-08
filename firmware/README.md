# 固件包放这里

每个子文件夹是一个固件包，里面的 `.py` 文件会被原样写进板子根目录。

```
firmware/
├── 我的固件/
│   ├── main.py
│   ├── config.py
│   └── manifest.json     ← 可选
```

## manifest.json 格式

```json
{
  "name": "我的固件",
  "chip": "ESP32C3",
  "expect": ["CPU", "启动完成"]
}
```

- `name`：列表里显示的名字（不写就用文件夹名）；
- `chip`：`ESP32C3` / `ESP32S3` / `ESP32C6` / `ESP32` / `RP2040`，用来在刷之前和板子比对；
- `expect`：刷完后开机日志里必须出现的字符串，用来做自检，可以写多个。

不写 manifest 也能刷，工具会扫代码猜芯片，成功后再自动补一份。

> 注意：包里不要放 `boot.py`，除非你确实想改启动流程。
