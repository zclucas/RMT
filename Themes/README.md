# Themes

```
Themes/
  builtin/   # 随版内置主题：打包进发行包，更新可覆盖，运行时只读
  user/      # 用户自建主题：不打包、更新不覆盖（本机目录）
```

当前选中主题 ID 仍写在 `Setting/MainSettings.toml` 的 `[ThemeColors].AppTheme`：

- 内置：`Default`、`DarkNight` …
- 用户：`user:<文件名>`（旧版唯一 `Custom` 会迁到 `user:Custom`）

若本机还有旧目录 `Setting/Themes/user/`，启动时会把其中的 `.toml` 迁到 `Themes/user/`。
