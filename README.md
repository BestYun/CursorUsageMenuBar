# Cursor 用量（菜单栏）

macOS 菜单栏原型：展示 Cursor 自家模型、其他模型、Grok Bot 三环用量与重置时间。
从本机已登录的 Cursor 读取会话（state.vscdb + Keychain「Cursor Safe Storage」），不落盘 token。

## 运行

```bash
./scripts/build_app.sh
open dist/CursorUsageMenuBar.app
```

菜单栏会出现「用量」图标；点击打开面板。退出请用面板底部「退出」。


## 说明

- 非官方 API，可能变更
- 无 App Sandbox（需读 Cursor Application Support）
- 不会把 token 写入日志或源码
