# -*- coding: utf-8 -*-
# 示例固件：校验用。刷进去会覆盖板子上的 main.py，别对着正在用的板子刷。
#
# 作用只有两个：串口打印一行字、板载灯闪烁。
# 用来验证「工具能不能正常识别这块板子、能不能把文件写进去」。

import time
from machine import Pin

led = None
for _n in (8, 2, 4):          # 常见板载灯引脚：C3 SuperMini=8，很多 ESP32 板=2
    try:
        led = Pin(_n, Pin.OUT)
        break
    except Exception:
        led = None

print("hello flasher")
state = False
while True:
    if led is not None:
        state = not state
        led.value(state)
    time.sleep_ms(400)
