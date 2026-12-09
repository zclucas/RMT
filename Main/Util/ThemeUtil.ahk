#Requires AutoHotkey v2.0

; =============================================================================
; AppThemeUtil — 统一主题调色板（窗口、节点、轮盘与运行浮层共用）
;
; 存储：MainSettings.toml [ThemeColors]
; 运行时：同步到 MainSoftData.ThemeColors，以及各消费字段（UIPanel* / CMD*）
; 通用窗口色：经 ApplyXamlTheme(..., useAppWinTheme:=true) 覆盖到 XAML Resource
;
; ---------- 扩展约定（增删改颜色 / 预设时请遵守）----------
; 1. 新增颜色项：
;    - 在 ColorDefs 增加 {Key, Group, Label}；Group/Label 用于调色板提示，不再生成分组标题
;    - 至少在默认主题（DefaultThemeKey）Preset 上写上同名属性；其它预设建议一并补齐
;    - 若该色需驱动运行时字段，在 ApplyToRuntime / ApplyWinThemeToXaml 增加映射
;    - 主题设置 UI 按 ColorDefs.Length 展开双列调色板，一般不必改 ThemeSettingGui
; 2. 删除颜色项：从 ColorDefs（及各 Preset 属性、ApplyToRuntime）移除即可；
;    旧 ini 残留键会被忽略，不影响加载
; 3. 颜色键直接使用固定的语义主题槽位，不迁移旧版本的颜色设置。
; 4. 缺省回退规则（兼容自定义主题与版本升级）：
;    任意路径取不到某 Key（未保存 / 预设未写 / Map 残缺）时，
;    一律使用默认主题（DefaultThemeKey）对应色，禁止用纯黑凑数（纯黑仅作开发兜底）
; 5. 自定义主题（AppTheme=Custom）：
;    以默认主题为底图，再叠加 ini 中已保存的逐项颜色；新增 Key 自动得默认色
; 6. 预设增删：只改 Presets；未知 Key 在 LoadFromToml 因 IsPresetKey 失败而回退到默认主题
; 7. ColorDefs 的 Group/Label 只描述颜色用途，不再作为主题设置页分组标题；
;    主题设置页按 ColorDefs 展示语义槽位，修改一个槽位会同步其全部用途键。
; 8. 蒙层 / 禁用面等由窗口底或内容面派生，不占独立槽位。
; =============================================================================

class AppThemeUtil {
    ; Canonical theme palette. Every preset exposes these slots in the same order.
    static ColorDefs := [
        {Key: "Theme_Color01", Source: "Theme_Color01", Group: "控件", Label: "主色", Uses: ["操作按钮背景", "图形选中边框", "进度条", "菜单轮盘划线", "界面浮窗按钮"]},
        {Key: "Theme_Color02", Source: "Theme_Color02", Group: "控件", Label: "主色悬停", Uses: ["操作按钮悬停", "输入框悬停边框"]},
        {Key: "Theme_Color03", Source: "Theme_Color03", Group: "控件", Label: "浅色强调", Uses: ["输入框悬停背景", "菜单轮盘悬停填充", "指令运行背景"]},
        {Key: "Theme_Color04", Source: "Theme_Color04", Group: "背景", Label: "标题背景", Uses: ["通用窗口标题", "界面浮窗标题"]},
        {Key: "Theme_Color05", Source: "Theme_Color05", Group: "文字", Label: "标题文字", Uses: ["通用窗口标题文字", "界面浮窗标题文字"]},
        {Key: "Theme_Color06", Source: "Theme_Color06", Group: "背景", Label: "窗口背景", Uses: ["通用窗口背景", "宏监视器背景"]},
        {Key: "Theme_Color07", Source: "Theme_Color07", Group: "背景", Label: "内容背景", Uses: ["输入框", "编辑框", "菜单轮盘普通填充", "界面浮窗内容"]},
        {Key: "Theme_Color08", Source: "Theme_Color08", Group: "控件", Label: "普通边框", Uses: ["输入框边框", "编辑框边框", "菜单轮盘普通边框"]},
        {Key: "Theme_Color09", Source: "Theme_Color09", Group: "控件", Label: "强调边框", Uses: ["内容框选边框", "窗口外框"]},
        {Key: "Theme_Color10", Source: "Theme_Color10", Group: "文字", Label: "主文字", Uses: ["标签文字", "指令文字", "菜单轮盘普通文字"]},
        {Key: "Theme_Color11", Source: "Theme_Color11", Group: "文字", Label: "输入文字", Uses: ["输入框文字", "编辑框文字"]},
        {Key: "Theme_Color12", Source: "Theme_Color12", Group: "控件", Label: "图形线", Uses: ["图形节点网格线"]},
        {Key: "Theme_Color13", Source: "Theme_Color13", Group: "控件", Label: "图形连接面", Uses: ["图形节点连接线"]},
        {Key: "Theme_Color14", Source: "Theme_Color14", Group: "文字", Label: "主色文字", Uses: ["操作按钮文字", "界面浮窗按钮文字"]},
        {Key: "Theme_Color15", Source: "Theme_Color15", Group: "状态", Label: "警告色", Uses: ["待重启提示与徽章", "警告类通知与气泡"]},
        {Key: "Theme_Color16", Source: "Theme_Color16", Group: "状态", Label: "错误色", Uses: ["危险操作按钮", "错误类通知与日志标记"]},
        {Key: "Theme_Color17", Source: "Theme_Color17", Group: "状态", Label: "通知色", Uses: ["普通通知与提示", "信息类徽章"]},
        {Key: "Theme_Color18", Source: "Theme_Color18", Group: "文字", Label: "链接文字", Uses: ["可点击文字", "链接图标", "帮助页外链"]},
        {Key: "Theme_Color19", Source: "Theme_Color19", Group: "背景", Label: "浮层背景", Uses: ["下拉菜单", "弹出层", "工具提示"]},
        {Key: "Theme_Color20", Source: "Theme_Color20", Group: "状态", Label: "成功色", Uses: ["成功通知", "完成状态"]},
        {Key: "Theme_Color21", Source: "Theme_Color21", Group: "背景", Label: "侧栏背景", Uses: ["侧栏面板", "大纲栏", "工具条衬底"]}
    ]

    ; All runtime color keys resolve to the same canonical slot for every preset.
    static ColorAliases := Map(
        "Win_ActionBg", "Theme_Color01", "Win_ActionStroke", "Theme_Color01",
        "Win_GraphConnSel", "Theme_Color01", "Win_ProgressBar", "Theme_Color01",
        "Wheel_HoverText", "Theme_Color01", "Wheel_HoverStroke", "Theme_Color01",
        "Wheel_SwipeLineColor", "Theme_Color01", "Panel_BtnColor", "Theme_Color01",
        "Win_ActionHoverBg", "Theme_Color02", "Win_ActionHoverStroke", "Theme_Color02",
        "Win_EditHoverStroke", "Theme_Color02",
        "Win_EditHoverBg", "Theme_Color03", "Wheel_HoverFill", "Theme_Color03",
        "CMD_RunBGColor", "Theme_Color03",
        "Win_TitleBg", "Theme_Color04", "Panel_TitleBg", "Theme_Color04",
        "Win_TitleText", "Theme_Color05", "Panel_TitleText", "Theme_Color05",
        "Win_WindowBg", "Theme_Color06", "CMD_BGColor", "Theme_Color06",
        "Win_InputBg", "Theme_Color07", "Win_EditBg", "Theme_Color07",
        "Wheel_NormalFill", "Theme_Color07", "Panel_BgColor", "Theme_Color07",
        "Win_InputStroke", "Theme_Color08", "Win_EditStroke", "Theme_Color08",
        "Wheel_NormalStroke", "Theme_Color08",
        "Win_GroupStroke", "Theme_Color09",
        "Win_LabelColor", "Theme_Color10", "CMD_FontColor", "Theme_Color10",
        "Wheel_NormalText", "Theme_Color10",
        "Win_InputText", "Theme_Color11", "Win_EditText", "Theme_Color11",
        "Win_GraphLine", "Theme_Color12",
        "Win_GraphConn", "Theme_Color13",
        "Win_ActionText", "Theme_Color14", "Panel_BtnText", "Theme_Color14",
        ; 语义色：警告 / 错误 / 通知 / 成功，供提示文字、徽章、危险按钮等消耗
        "Win_WarnColor", "Theme_Color15", "Win_ErrorColor", "Theme_Color16",
        "Win_NoticeColor", "Theme_Color17",
        "Win_TextLink", "Theme_Color18",
        "Win_ElevatedBg", "Theme_Color19", "Win_DropdownBg", "Theme_Color19",
        "Win_SuccessColor", "Theme_Color20",
        "Win_SidebarColor", "Theme_Color21"
    )
    ; 颜色权威清单：UI 编辑项、ini 读写、完整 Map 均以此为准
    ; 分组顺序即主题选项页展示顺序；「通用窗口」置于菜单轮盘之上
    ; 预设只存固定语义槽位；用途资源由 ColorAliases 映射，避免再出现可配置的旧颜色字段。
    ; Fluent 2 克制版：窗底 / 内容面分层、边框降饱和、主色点缀；状态色跨主题统一语义。
    static Presets := [
        {Key: "Default", Name: "默认",
            Theme_Color01: "#FF0078D4",
            Theme_Color02: "#FF106EBE",
            Theme_Color03: "#FFEFF6FC",
            Theme_Color04: "#FFF7F7F7",
            Theme_Color05: "#FF242424",
            Theme_Color06: "#FFEBEBEB",
            Theme_Color07: "#FFFFFFFF",
            Theme_Color08: "#FFE0E0E0",
            Theme_Color09: "#FFC7C7C7",
            Theme_Color10: "#FF242424",
            Theme_Color11: "#FF242424",
            Theme_Color12: "#FFBDBDBD",
            Theme_Color13: "#FF5B8DEF",
            Theme_Color14: "#FFFFFFFF",
            Theme_Color15: "#FFC19C00",
            Theme_Color16: "#FFD13438",
            Theme_Color17: "#FF0078D4",
            Theme_Color18: "#FF0066BF",
            Theme_Color19: "#FFFFFFFF",
            Theme_Color20: "#FF107C10",
            Theme_Color21: "#FFE5E5E5"},
        {Key: "FrostGray", Name: "霜灰",
            Theme_Color01: "#FF475569",
            Theme_Color02: "#FF334155",
            Theme_Color03: "#FFF1F5F9",
            Theme_Color04: "#FFF8FAFC",
            Theme_Color05: "#FF0F172A",
            Theme_Color06: "#FFE8EEF4",
            Theme_Color07: "#FFFFFFFF",
            Theme_Color08: "#FFE2E8F0",
            Theme_Color09: "#FFCBD5E1",
            Theme_Color10: "#FF0F172A",
            Theme_Color11: "#FF0F172A",
            Theme_Color12: "#FFCBD5E1",
            Theme_Color13: "#FF64748B",
            Theme_Color14: "#FFFFFFFF",
            Theme_Color15: "#FFC19C00",
            Theme_Color16: "#FFD13438",
            Theme_Color17: "#FF475569",
            Theme_Color18: "#FF2563EB",
            Theme_Color19: "#FFFFFFFF",
            Theme_Color20: "#FF107C10",
            Theme_Color21: "#FFDEE5ED"},
        {Key: "DarkNight", Name: "暗夜",
            Theme_Color01: "#FF6B7280",
            Theme_Color02: "#FF9CA3AF",
            Theme_Color03: "#FF374151",
            Theme_Color04: "#FF1F1F1F",
            Theme_Color05: "#FFF3F4F6",
            Theme_Color06: "#FF141414",
            Theme_Color07: "#FF2A2A2A",
            Theme_Color08: "#FF3F3F46",
            Theme_Color09: "#FF52525B",
            Theme_Color10: "#FFE5E7EB",
            Theme_Color11: "#FFF3F4F6",
            Theme_Color12: "#FF2A2A2A",
            Theme_Color13: "#FF9CA3AF",
            Theme_Color14: "#FFFFFFFF",
            Theme_Color15: "#FFE3B341",
            Theme_Color16: "#FFFF6B6B",
            Theme_Color17: "#FF60A5FA",
            Theme_Color18: "#FF93C5FD",
            Theme_Color19: "#FF303030",
            Theme_Color20: "#FF3FB950",
            Theme_Color21: "#FF1A1A1A"},
        {Key: "WarmSun", Name: "暖阳",
            Theme_Color01: "#FFE67E22",
            Theme_Color02: "#FFD35400",
            Theme_Color03: "#FFFFF4E5",
            Theme_Color04: "#FFFFF7ED",
            Theme_Color05: "#FF7C2D12",
            Theme_Color06: "#FFFFFBF5",
            Theme_Color07: "#FFFFFFFF",
            Theme_Color08: "#FFF0DFC8",
            Theme_Color09: "#FFE8C9A0",
            Theme_Color10: "#FF7C2D12",
            Theme_Color11: "#FF7C2D12",
            Theme_Color12: "#FFD6C7B0",
            Theme_Color13: "#FFC2410C",
            Theme_Color14: "#FFFFFFFF",
            Theme_Color15: "#FFB45309",
            Theme_Color16: "#FFB91C1C",
            Theme_Color17: "#FFC2410C",
            Theme_Color18: "#FF9A3412",
            Theme_Color19: "#FFFFFFFF",
            Theme_Color20: "#FF107C10",
            Theme_Color21: "#FFFFF5EB"},
        {Key: "Ocean", Name: "海洋",
            Theme_Color01: "#FF0284C7",
            Theme_Color02: "#FF0369A1",
            Theme_Color03: "#FFF0F9FF",
            Theme_Color04: "#FFE0F2FE",
            Theme_Color05: "#FF0C4A6E",
            Theme_Color06: "#FFF8FBFF",
            Theme_Color07: "#FFFFFFFF",
            Theme_Color08: "#FFBAE6FD",
            Theme_Color09: "#FF7DD3FC",
            Theme_Color10: "#FF0C4A6E",
            Theme_Color11: "#FF0C4A6E",
            Theme_Color12: "#FFBAE6FD",
            Theme_Color13: "#FF0284C7",
            Theme_Color14: "#FFFFFFFF",
            Theme_Color15: "#FFC19C00",
            Theme_Color16: "#FFD13438",
            Theme_Color17: "#FF0284C7",
            Theme_Color18: "#FF0369A1",
            Theme_Color19: "#FFFFFFFF",
            Theme_Color20: "#FF107C10",
            Theme_Color21: "#FFF0F7FC"},
        {Key: "PinkSakura", Name: "绯樱",
            Theme_Color01: "#FFDB2777",
            Theme_Color02: "#FFBE185D",
            Theme_Color03: "#FFFFF1F5",
            Theme_Color04: "#FFFFE4EC",
            Theme_Color05: "#FF9F1239",
            Theme_Color06: "#FFFFF7FA",
            Theme_Color07: "#FFFFFFFF",
            Theme_Color08: "#FFFBCFE8",
            Theme_Color09: "#FFF9A8D4",
            Theme_Color10: "#FF9F1239",
            Theme_Color11: "#FF9F1239",
            Theme_Color12: "#FFF9A8D4",
            Theme_Color13: "#FFDB2777",
            Theme_Color14: "#FFFFFFFF",
            Theme_Color15: "#FFC19C00",
            Theme_Color16: "#FFD13438",
            Theme_Color17: "#FFDB2777",
            Theme_Color18: "#FFBE185D",
            Theme_Color19: "#FFFFFFFF",
            Theme_Color20: "#FF107C10",
            Theme_Color21: "#FFFFF0F5"},
        {Key: "Matcha", Name: "抹茶",
            Theme_Color01: "#FF65A30D",
            Theme_Color02: "#FF4D7C0F",
            Theme_Color03: "#FFF7FEE7",
            Theme_Color04: "#FFECFCCB",
            Theme_Color05: "#FF365314",
            Theme_Color06: "#FFFBFDF4",
            Theme_Color07: "#FFFFFFFF",
            Theme_Color08: "#FFD9E2C5",
            Theme_Color09: "#FFBECDA0",
            Theme_Color10: "#FF365314",
            Theme_Color11: "#FF365314",
            Theme_Color12: "#FFBECDA0",
            Theme_Color13: "#FF4D7C0F",
            Theme_Color14: "#FFFFFFFF",
            Theme_Color15: "#FFC19C00",
            Theme_Color16: "#FFD13438",
            Theme_Color17: "#FF4D7C0F",
            Theme_Color18: "#FF3F6212",
            Theme_Color19: "#FFFFFFFF",
            Theme_Color20: "#FF4D7C0F",
            Theme_Color21: "#FFF5F9EC"},
        {Key: "Celadon", Name: "青瓷",
            Theme_Color01: "#FF0F766E",
            Theme_Color02: "#FF0D9488",
            Theme_Color03: "#FFF0FDFA",
            Theme_Color04: "#FFCCFBF1",
            Theme_Color05: "#FF134E4A",
            Theme_Color06: "#FFF7FFFD",
            Theme_Color07: "#FFFFFFFF",
            Theme_Color08: "#FF99F6E4",
            Theme_Color09: "#FF5EEAD4",
            Theme_Color10: "#FF134E4A",
            Theme_Color11: "#FF134E4A",
            Theme_Color12: "#FF99F6E4",
            Theme_Color13: "#FF0F766E",
            Theme_Color14: "#FFFFFFFF",
            Theme_Color15: "#FFC19C00",
            Theme_Color16: "#FFD13438",
            Theme_Color17: "#FF0F766E",
            Theme_Color18: "#FF0E7490",
            Theme_Color19: "#FFFFFFFF",
            Theme_Color20: "#FF107C10",
            Theme_Color21: "#FFF0FAF8"},
        {Key: "DuskPurple", Name: "暮紫",
            Theme_Color01: "#FF7C3AED",
            Theme_Color02: "#FF6D28D9",
            Theme_Color03: "#FFFAF5FF",
            Theme_Color04: "#FFF3E8FF",
            Theme_Color05: "#FF4C1D95",
            Theme_Color06: "#FFFCFAFF",
            Theme_Color07: "#FFFFFFFF",
            Theme_Color08: "#FFE9D5FF",
            Theme_Color09: "#FFD8B4FE",
            Theme_Color10: "#FF4C1D95",
            Theme_Color11: "#FF4C1D95",
            Theme_Color12: "#FFD8B4FE",
            Theme_Color13: "#FF7C3AED",
            Theme_Color14: "#FFFFFFFF",
            Theme_Color15: "#FFC19C00",
            Theme_Color16: "#FFD13438",
            Theme_Color17: "#FF7C3AED",
            Theme_Color18: "#FF6D28D9",
            Theme_Color19: "#FFFFFFFF",
            Theme_Color20: "#FF107C10",
            Theme_Color21: "#FFF7F5FC"},
        ; ---- 彩色主色的暗色主题：背景分层 + 高对比强调色 ----
        {Key: "NeonBlue", Name: "霓虹蓝",
            Theme_Color01: "#FF3B9EFF",
            Theme_Color02: "#FF60B4FF",
            Theme_Color03: "#FF1E3A5F",
            Theme_Color04: "#FF1B2330",
            Theme_Color05: "#FFE8F2FF",
            Theme_Color06: "#FF11151A",
            Theme_Color07: "#FF1A222C",
            Theme_Color08: "#FF334155",
            Theme_Color09: "#FF475569",
            Theme_Color10: "#FFE2E8F0",
            Theme_Color11: "#FFF1F5F9",
            Theme_Color12: "#FF1E293B",
            Theme_Color13: "#FF7DD3FC",
            Theme_Color14: "#FF06121F",
            Theme_Color15: "#FFE3B341",
            Theme_Color16: "#FFFF6B6B",
            Theme_Color17: "#FF38BDF8",
            Theme_Color18: "#FF7DD3FC",
            Theme_Color19: "#FF1E2732",
            Theme_Color20: "#FF3FB950",
            Theme_Color21: "#FF161B22"},
        {Key: "NeonGreen", Name: "霓虹绿",
            Theme_Color01: "#FF34D399",
            Theme_Color02: "#FF6EE7B7",
            Theme_Color03: "#FF14532D",
            Theme_Color04: "#FF1A2420",
            Theme_Color05: "#FFE4F7EC",
            Theme_Color06: "#FF101612",
            Theme_Color07: "#FF18201B",
            Theme_Color08: "#FF365314",
            Theme_Color09: "#FF4D7C0F",
            Theme_Color10: "#FFE2E8E4",
            Theme_Color11: "#FFF0FDF4",
            Theme_Color12: "#FF1A2E22",
            Theme_Color13: "#FF86EFAC",
            Theme_Color14: "#FF052E16",
            Theme_Color15: "#FFE3B341",
            Theme_Color16: "#FFFF6B6B",
            Theme_Color17: "#FF34D399",
            Theme_Color18: "#FF6EE7B7",
            Theme_Color19: "#FF1B241F",
            Theme_Color20: "#FF3FB950",
            Theme_Color21: "#FF141A16"},
        {Key: "AmberDark", Name: "琥珀夜",
            Theme_Color01: "#FFF59E0B",
            Theme_Color02: "#FFFBBF24",
            Theme_Color03: "#FF451A03",
            Theme_Color04: "#FF241C14",
            Theme_Color05: "#FFFFF7ED",
            Theme_Color06: "#FF14100C",
            Theme_Color07: "#FF1C1610",
            Theme_Color08: "#FF44403C",
            Theme_Color09: "#FF78716C",
            Theme_Color10: "#FFF5E6D3",
            Theme_Color11: "#FFFFF7ED",
            Theme_Color12: "#FF292524",
            Theme_Color13: "#FFFCD34D",
            Theme_Color14: "#FF1C0A00",
            Theme_Color15: "#FFFBBF24",
            Theme_Color16: "#FFFF6B6B",
            Theme_Color17: "#FF38BDF8",
            Theme_Color18: "#FFFBBF24",
            Theme_Color19: "#FF201910",
            Theme_Color20: "#FF3FB950",
            Theme_Color21: "#FF18140F"},
        {Key: "RoseDark", Name: "玫瑰夜",
            Theme_Color01: "#FFF472B6",
            Theme_Color02: "#FFF9A8D4",
            Theme_Color03: "#FF4C0519",
            Theme_Color04: "#FF24151C",
            Theme_Color05: "#FFFFF1F5",
            Theme_Color06: "#FF140E12",
            Theme_Color07: "#FF1C1418",
            Theme_Color08: "#FF4C1D3A",
            Theme_Color09: "#FF9D174D",
            Theme_Color10: "#FFFCE7F3",
            Theme_Color11: "#FFFFF1F5",
            Theme_Color12: "#FF2A1620",
            Theme_Color13: "#FFF9A8D4",
            Theme_Color14: "#FF2B0A16",
            Theme_Color15: "#FFE3B341",
            Theme_Color16: "#FFFF6B6B",
            Theme_Color17: "#FF38BDF8",
            Theme_Color18: "#FFF9A8D4",
            Theme_Color19: "#FF20171C",
            Theme_Color20: "#FF3FB950",
            Theme_Color21: "#FF181215"}
    ]

    ; 程序默认主题（缺键 / 废弃预设 / Custom 底图均回退到此）
    static DefaultThemeKey := "Default"

    ; ---------- 预设查找 ----------

    static GetDefaultPreset() {
        for item in AppThemeUtil.Presets {
            if (item.Key == AppThemeUtil.DefaultThemeKey)
                return item
        }
        ; 开发期保底：Presets 首项应与 DefaultThemeKey 保持一致
        return AppThemeUtil.Presets[1]
    }

    static IsPresetKey(key) {
        if (key == "Custom")
            return true
        for item in AppThemeUtil.Presets {
            if (item.Key == key)
                return true
        }
        return false
    }

    static FindPreset(key) {
        for item in AppThemeUtil.Presets {
            if (item.Key == key)
                return item
        }
        return AppThemeUtil.GetDefaultPreset()
    }

    static FindPresetByName(name) {
        for item in AppThemeUtil.Presets {
            if (item.Name == name || GetLang(item.Name) == name)
                return item
        }
        return ""
    }

    ; ColorDefs 中 Group 去重顺序（兼容旧调用；主题设置页现在使用 BuildPalette）
    static GetGroupNames() {
        names := []
        seen := Map()
        for def in AppThemeUtil.ColorDefs {
            if (!seen.Has(def.Group)) {
                seen[def.Group] := true
                names.Push(def.Group)
            }
        }
        return names
    }

    ; 将主题语义颜色键按固定槽位顺序展开，保证不同主题的颜色 X 用途一致。
    static BuildPalette(colors) {
        complete := AppThemeUtil.BuildCompleteColorMap(colors)
        palette := []
        for defIndex, def in AppThemeUtil.ColorDefs {
            color := AppThemeUtil.ResolveColor(complete, def.Key)
            uses := def.HasProp("Uses") ? def.Uses : [def.Group " · " def.Label]
            entry := {Color: color, Keys: [def.Key], Uses: uses, DefIndex: defIndex}
            entry.SortInfo := AppThemeUtil.PaletteColorInfo(entry.Color)
            palette.Push(entry)
        }
        return palette
    }
    ; 主题色优先，白/黑/灰等低饱和通用色放在末尾；同一色相按明度、饱和度相邻排列。
    static PaletteColorInfo(color) {
        c := AppThemeUtil.NormalizeArgb(color)
        r := Integer("0x" SubStr(c, 4, 2)) / 255.0
        g := Integer("0x" SubStr(c, 6, 2)) / 255.0
        b := Integer("0x" SubStr(c, 8, 2)) / 255.0
        maxC := Max(r, g, b)
        minC := Min(r, g, b)
        delta := maxC - minC
        light := (maxC + minC) / 2.0
        if (delta == 0) {
            hue := 0.0
            sat := 0.0
        } else {
            sat := delta / (1 - Abs(2 * light - 1))
            if (maxC == r) {
                hue := 60.0 * ((g - b) / delta)
                if (hue < 0)
                    hue += 360.0
            } else if (maxC == g) {
                hue := 60.0 * ((b - r) / delta + 2)
            } else {
                hue := 60.0 * ((r - g) / delta + 4)
            }
        }
        alpha := Integer("0x" SubStr(c, 2, 2))
        return {Neutral: sat < 0.08 ? 1 : 0, Hue: hue, Light: light, Sat: sat, Alpha: alpha}
    }

    static ComparePaletteEntries(left, right) {
        a := left.SortInfo
        b := right.SortInfo
        if (a.Neutral != b.Neutral)
            return a.Neutral < b.Neutral ? -1 : 1
        if (a.Hue != b.Hue)
            return a.Hue < b.Hue ? -1 : 1
        if (a.Light != b.Light)
            return a.Light < b.Light ? -1 : 1
        if (a.Sat != b.Sat)
            return a.Sat > b.Sat ? -1 : 1
        if (a.Alpha != b.Alpha)
            return a.Alpha > b.Alpha ? -1 : 1
        if (a.DefIndex != b.DefIndex)
            return a.DefIndex < b.DefIndex ? -1 : 1
        return StrCompare(left.Color, right.Color)
    }

    static PaletteTooltip(entry) {
        if (!IsObject(entry) || !entry.HasProp("Uses") || entry.Uses.Length == 0)
            return ""
        tip := "常用位置："
        for i, useName in entry.Uses
            tip .= (i == 1 ? "" : "；") useName
        return tip
    }

    ; 色块与输入框描边相同会融为一体，依次尝试主题描边/文字色，最后使用对比色。
    static PaletteSwatchStroke(colors, fillColor) {
        fill := AppThemeUtil.NormalizeArgb(fillColor)
        stroke := AppThemeUtil.ResolveColor(colors, "Win_InputStroke")
        if (stroke != fill)
            return stroke
        for key in ["Win_GroupStroke", "Win_LabelColor", "Win_ActionStroke"] {
            candidate := AppThemeUtil.ResolveColor(colors, key)
            if (candidate != fill)
                return candidate
        }
        return AppThemeUtil.RgbLuma(fill) >= 150 ? "#FF4B5563" : "#FFE5E7EB"
    }

    static SetPaletteColor(colors, entry, newColor) {
        if (!IsObject(colors) || !IsObject(entry) || !entry.HasProp("Keys"))
            return false
        normalized := AppThemeUtil.NormalizeArgb(newColor)
        for colorKey in entry.Keys
            colors[colorKey] := normalized
        return true
    }

    ; ---------- 颜色解析与完整 Map（兼容核心）----------

    ; 默认主题上某 Key 的标准色；默认主题也未定义时才回退纯黑（应避免出现）
    static GetDefaultColor(key) {
        canonical := AppThemeUtil.CanonicalKey(key)
        slots := AppThemeUtil.GetPresetSlotMap(AppThemeUtil.GetDefaultPreset())
        if (slots.Has(canonical))
            return slots[canonical]
        return "#FF000000"
    }

    ; 从 colors Map 取色；缺键 / 空值 → 默认主题
    static ResolveColor(colors, key) {
        if (IsObject(colors) && colors.Has(key)) {
            val := colors[key]
            if (val != "")
                return AppThemeUtil.NormalizeArgb(val)
        }
        canonical := AppThemeUtil.CanonicalKey(key)
        if (IsObject(colors) && colors.Has(canonical)) {
            val := colors[canonical]
            if (val != "")
                return AppThemeUtil.NormalizeArgb(val)
        }
        return AppThemeUtil.GetDefaultColor(key)
    }

    ; 以默认主题为底，再叠加 overlay（Map 或 Preset 对象），保证含 ColorDefs 全部 Key
    ; 用于：选预设、加载自定义残缺配置、克隆后补齐新增项
    static BuildCompleteColorMap(overlay := "") {
        colors := Map()
        used := Map()
        baseSlots := AppThemeUtil.GetPresetSlotMap(AppThemeUtil.GetDefaultPreset())
        overlaySlots := (IsObject(overlay) && !(overlay is Map) && overlay.HasProp("Key"))
            ? AppThemeUtil.GetPresetSlotMap(overlay)
            : Map()
        for def in AppThemeUtil.ColorDefs {
            key := def.Key
            val := ""
            if (IsObject(overlay)) {
                if (overlay is Map) {
                    if (overlay.Has(key) && overlay[key] != "")
                        val := overlay[key]
                } else if (overlay.HasProp(key)) {
                    propVal := overlay.%key%
                    if (propVal != "")
                        val := propVal
                }
            }
            if (val == "")
                val := overlaySlots.Has(key) ? overlaySlots[key] : (baseSlots.Has(key) ? baseSlots[key] : "#FF000000")
            val := AppThemeUtil.MakeDistinctColor(val, used)
            colors[key] := val
            used[val] := true
        }
        ; ThemeColors 仅保留 ColorDefs 中的 Theme_Color 槽位。
        ; 旧用途名只在 ResolveColor 时临时映射，绝不再写入主题 Map 或 INI。
        return colors
    }

    static CanonicalKey(key) {
        return AppThemeUtil.ColorAliases.Has(key) ? AppThemeUtil.ColorAliases[key] : key
    }

    static GetPresetSlotMap(preset) {
        slots := Map()
        used := Map()
        base := AppThemeUtil.GetDefaultPreset()
        for def in AppThemeUtil.ColorDefs {
            val := ""
            if (IsObject(preset) && def.HasProp("Source") && preset.HasProp(def.Source))
                val := preset.%def.Source%
            if (val == "" && IsObject(base) && base.HasProp(def.Source))
                val := base.%def.Source%
            val := AppThemeUtil.MakeDistinctColor(val, used)
            slots[def.Key] := val
            used[val] := true
        }
        return slots
    }

    ; 由预设生成完整颜色 Map（预设缺属性时补默认主题色）
    static NewColorMapFromPreset(preset) {
        return AppThemeUtil.BuildCompleteColorMap(preset)
    }

    ; 克隆并补齐：旧自定义 / 内存残缺 Map 升级后自动带上新 Key（默认主题色）
    static CloneColorMap(src) {
        return AppThemeUtil.BuildCompleteColorMap(IsObject(src) ? src : "")
    }

    ; #AARRGGBB / AARRGGBB / RRGGBB -> 6 位 RGB（供 AHK Gui.BackColor）
    static ArgbToRgb6(color) {
        s := StrReplace(color, "#")
        if (StrLen(s) >= 8)
            return SubStr(s, 3, 6)
        if (StrLen(s) == 6)
            return s
        return "000000"
    }

    static NormalizeArgb(color) {
        s := StrUpper(StrReplace(String(color), "#"))
        if (StrLen(s) == 6)
            return "#FF" s
        if (StrLen(s) == 8)
            return "#" s
        return "#FF000000"
    }

    static MakeDistinctColor(color, used) {
        candidate := AppThemeUtil.NormalizeArgb(color)
        if (!used.Has(candidate))
            return candidate
        alpha := Integer("0x" SubStr(candidate, 2, 2))
        baseR := Integer("0x" SubStr(candidate, 4, 2))
        baseG := Integer("0x" SubStr(candidate, 6, 2))
        baseB := Integer("0x" SubStr(candidate, 8, 2))
        loop 255 {
            distance := Ceil(A_Index / 2)
            if (Mod(A_Index, 2) == 1)
                distance := -distance
            r := Max(0, Min(255, baseR + distance))
            g := Max(0, Min(255, baseG + distance))
            b := Max(0, Min(255, baseB + distance))
            candidate := Format("#{:02X}{:02X}{:02X}{:02X}", alpha, r, g, b)
            if (!used.Has(candidate))
                return candidate
        }
        return Format("#FF{:02X}{:02X}{:02X}", Mod(baseR + 1, 256), Mod(baseG + 3, 256), Mod(baseB + 5, 256))
    }

    static MapGet(colors, key, defaultVal) {
        if (IsObject(colors) && colors.Has(key) && colors[key] != "")
            return colors[key]
        return defaultVal
    }

    ; ---------- 运行时同步 ----------

    ; 将 ThemeColors 同步到各运行时字段（缺键走 ResolveColor → 默认主题）
    static ApplyToRuntime(colors) {
        if (!IsObject(colors))
            colors := Map()
        ; BuildComplete 只读取固定主题槽位，并重新生成运行时别名。
        colors := AppThemeUtil.BuildCompleteColorMap(colors)

        MainSoftData.UIPanelTitleBg := AppThemeUtil.ResolveColor(colors, "Panel_TitleBg")
        MainSoftData.UIPanelTitleText := AppThemeUtil.ResolveColor(colors, "Panel_TitleText")
        MainSoftData.UIPanelBtnColor := AppThemeUtil.ResolveColor(colors, "Panel_BtnColor")

        ; 按钮文本由固定的主题槽位提供。
        MainSoftData.UIPanelBtnText := AppThemeUtil.ResolveColor(colors, "Panel_BtnText")
        MainSoftData.UIPanelFontColor := MainSoftData.UIPanelBtnText  ; 兼容旧字段名

        MainSoftData.UIPanelBgColor := AppThemeUtil.ResolveColor(colors, "Panel_BgColor")
        MainSoftData.CMDFontColor := AppThemeUtil.ArgbToRgb6(AppThemeUtil.ResolveColor(colors, "CMD_FontColor"))
        MainSoftData.CMDBGColor := AppThemeUtil.ArgbToRgb6(AppThemeUtil.ResolveColor(colors, "CMD_BGColor"))
        MainSoftData.CMDRunBGColor := AppThemeUtil.ArgbToRgb6(AppThemeUtil.ResolveColor(colors, "CMD_RunBGColor"))
    }

    static ApplyPreset(key) {
        preset := AppThemeUtil.FindPreset(key)
        MainSoftData.AppTheme := preset.Key
        MainSoftData.ThemeColors := AppThemeUtil.NewColorMapFromPreset(preset)
        AppThemeUtil.ApplyToRuntime(MainSoftData.ThemeColors)
    }

    ; ---------- toml 读写 ----------

    static LoadFromToml() {
        static legacyTitleColors := Map(
            "Default", "#FFEBEBEB", "FrostGray", "#FFE2E8F0", "DarkNight", "#FF111111",
            "Ocean", "#FFD6EAF8", "PinkSakura", "#FFFFE4EC", "Matcha", "#FFECF4D3",
            "Celadon", "#FFCCFBF1", "DuskPurple", "#FFF3E8FF")
        static legacyGraphColors := Map(
            "Default", "#FFFFFFFF", "FrostGray", "#FFF8FAFC", "WarmSun", "#FFFFF8DC",
            "Ocean", "#FFF0F8FF", "PinkSakura", "#FFFFF0F5", "Matcha", "#FFF7FBEA",
            "Celadon", "#FFF0FDFA", "DuskPurple", "#FFFAF5FF")
        section := "ThemeColors"
        themeKey := CfgRead(SettingFile, section, "AppTheme", AppThemeUtil.DefaultThemeKey)
        ; 空值、未知 Key → 默认主题；Custom 是正式的可编辑主题键。
        if (themeKey == "" || (themeKey != "Custom" && !AppThemeUtil.IsPresetKey(themeKey)))
            themeKey := AppThemeUtil.DefaultThemeKey
        MainSoftData.AppTheme := themeKey

        ; Custom：底图=默认主题；具名预设：底图=该预设（缺属性仍补默认主题）
        baseKey := (themeKey == "Custom") ? AppThemeUtil.DefaultThemeKey : themeKey
        colors := AppThemeUtil.NewColorMapFromPreset(AppThemeUtil.FindPreset(baseKey))

        ; 逐项覆盖：ini 有值才覆盖；新增 ColorDefs Key 在 ini 中不存在时保留底图色
        for def in AppThemeUtil.ColorDefs {
            saved := CfgRead(SettingFile, section, def.Key, "")
            if (saved == "")
                continue
            color := AppThemeUtil.NormalizeArgb(saved)
            ; 旧预设保存过全部色值，只升级仍等于旧预设的标题色；Custom 与手调颜色保留。
            if (def.Key == "Theme_Color04" && color == legacyTitleColors.Get(themeKey, ""))
                continue
            ; 仅升级浅色预设的旧连线色，自定义主题按已保存值读取。
            if (def.Key == "Theme_Color13" && color == legacyGraphColors.Get(themeKey, ""))
                continue
            colors[def.Key] := color
        }

        colors := AppThemeUtil.CloneColorMap(colors)
        MainSoftData.ThemeColors := colors
        AppThemeUtil.ApplyToRuntime(colors)
    }

    static SaveToToml() {
        section := "ThemeColors"
        ; 保存前补齐，避免漏写新增 Key
        MainSoftData.ThemeColors := AppThemeUtil.CloneColorMap(MainSoftData.ThemeColors)
        CfgWrite(MainSoftData.AppTheme, SettingFile, section, "AppTheme")
        for def in AppThemeUtil.ColorDefs {
            val := AppThemeUtil.ResolveColor(MainSoftData.ThemeColors, def.Key)
            CfgWrite(val, SettingFile, section, def.Key)
        }
        ; 其他界面设置仍写入原有配置段；主题颜色只写入 ColorDefs 中的 Theme_Color 槽位。
        CfgWrite(MainSoftData.AppTheme, SettingFile, SettingSection, "AppTheme")
        if (MainSoftData.HasProp("UiScale"))
            CfgWrite(MainSoftData.UiScale, SettingFile, SettingSection, "UiScale")
    }

    ; 轮盘取色：ThemeColors → 默认主题；defaultVal 仅作额外兜底（调用方可省略）
    static GetWheelColor(name, defaultVal := "") {
        key := "Wheel_" name
        if (IsObject(MainSoftData.ThemeColors)
            && (MainSoftData.ThemeColors.Has(key) || MainSoftData.ThemeColors.Has(AppThemeUtil.CanonicalKey(key))))
            return AppThemeUtil.ResolveColor(MainSoftData.ThemeColors, key)
        warm := AppThemeUtil.GetDefaultColor(key)
        if (warm != "#FF000000")
            return warm
        return (defaultVal != "") ? defaultVal : warm
    }

    ; 将「通用窗口」色写入已打开的 XAML 窗口 Resource（及标题栏 DragArea）
    ; colors 可传编辑中的草稿 Map；省略则用 MainSoftData.ThemeColors
    static ApplyWinThemeToXaml(ui, colors := "", preserveUIPanelColors := false) {
        if (!IsObject(ui))
            return
        if (ui.HasOwnProp("_preserveUIPanelColors") && ui._preserveUIPanelColors)
            preserveUIPanelColors := true
        if (!IsObject(colors))
            colors := IsObject(MainSoftData.ThemeColors) ? MainSoftData.ThemeColors : Map()
        colors := AppThemeUtil.BuildCompleteColorMap(colors)

        ; 透明分层窗（AllowsTransparency="True" 且窗口自身底色为透明/Null，如菜单轮盘、Toast）
        ; 绝不能铺窗口底色：这条 Background 更新会在 LoadedHwnd 时才刷进引擎，
        ; 表现为轮盘先出现、几百毫秒后背后多出一个正方形白色底框。
        ; 注意 UIMacroGui 这类「AllowsTransparency=True 但自带实色底」的窗口不在其列。
        isLayeredWin := false
        if (ui.HasOwnProp("_noWinBackground") && ui._noWinBackground)
            isLayeredWin := true
        else if (ui.HasProp("xaml") && InStr(ui.xaml, 'AllowsTransparency="True"')) {
            winEnd := InStr(ui.xaml, ">")
            winHead := winEnd ? SubStr(ui.xaml, 1, winEnd) : ""
            if (InStr(winHead, 'Background="Transparent"') || InStr(winHead, 'Background="{x:Null}"'))
                isLayeredWin := true
        }

        titleBg := AppThemeUtil.ResolveColor(colors, "Win_TitleBg")
        titleText := AppThemeUtil.ResolveColor(colors, "Win_TitleText")
        windowBg := AppThemeUtil.ResolveColor(colors, "Win_WindowBg")
        groupStroke := AppThemeUtil.ResolveColor(colors, "Win_GroupStroke")
        graphLine := AppThemeUtil.ResolveColor(colors, "Win_GraphLine")
        graphConn := AppThemeUtil.ResolveColor(colors, "Win_GraphConn")
        graphConnSel := AppThemeUtil.ResolveColor(colors, "Win_GraphConnSel")
        labelColor := AppThemeUtil.ResolveColor(colors, "Win_LabelColor")
        ; 次要文字不再用「主文字 + 0x99 透明度」派生：那样叠在窗口底/底栏上只有
        ; 3.6~4.4:1，低于 AA 4.5:1（11px 小字最吃对比度）。改为对实际会落到的
        ; 两种底色（窗口底、底栏）取更难的那个，反算达标的同色相取值。
        textSub := AppThemeUtil.SecondaryTextColor(labelColor
            , [AppThemeUtil.ResolveColor(colors, "Win_WindowBg"), AppThemeUtil.ResolveColor(colors, "Win_TitleBg")])
        inputBg := AppThemeUtil.ResolveColor(colors, "Win_InputBg")
        inputStroke := AppThemeUtil.ResolveColor(colors, "Win_InputStroke")
        inputText := AppThemeUtil.ResolveColor(colors, "Win_InputText")
        editBg := AppThemeUtil.ResolveColor(colors, "Win_EditBg")
        editStroke := AppThemeUtil.ResolveColor(colors, "Win_EditStroke")
        editText := AppThemeUtil.ResolveColor(colors, "Win_EditText")
        editHoverBg := AppThemeUtil.ResolveColor(colors, "Win_EditHoverBg")
        editHoverStroke := AppThemeUtil.ResolveColor(colors, "Win_EditHoverStroke")
        actionBg := AppThemeUtil.ResolveColor(colors, "Win_ActionBg")
        actionStroke := AppThemeUtil.ResolveColor(colors, "Win_ActionStroke")
        actionText := AppThemeUtil.ResolveColor(colors, "Win_ActionText")
        actionHoverBg := AppThemeUtil.ResolveColor(colors, "Win_ActionHoverBg")
        actionHoverStroke := AppThemeUtil.ResolveColor(colors, "Win_ActionHoverStroke")
        progress := AppThemeUtil.ResolveColor(colors, "Win_ProgressBar")
        warnColor := AppThemeUtil.ResolveColor(colors, "Win_WarnColor")
        errorColor := AppThemeUtil.ResolveColor(colors, "Win_ErrorColor")
        noticeColor := AppThemeUtil.ResolveColor(colors, "Win_NoticeColor")
        textLink := AppThemeUtil.ResolveColor(colors, "Win_TextLink")
        successColor := AppThemeUtil.ResolveColor(colors, "Win_SuccessColor")
        sidebarColor := AppThemeUtil.ResolveColor(colors, "Win_SidebarColor")
        ; 状态色的叠加层由状态色本身派生，不占独立槽位：
        ; 同一个语义只需要一个颜色，深浅由透明度决定。
        dangerHoverBg := AppThemeUtil.WithAlpha(errorColor, "14")
        dangerPressBg := AppThemeUtil.WithAlpha(errorColor, "28")
        errorBtnHover := AppThemeUtil.AdjustRgbBrightness(errorColor, 0.88)
        errorBtnPress := AppThemeUtil.AdjustRgbBrightness(errorColor, 0.78)
        warnBadgeBg := AppThemeUtil.WithAlpha(warnColor, "18")
        warnHoverBg := AppThemeUtil.WithAlpha(warnColor, "28")
        warnPressBg := AppThemeUtil.WithAlpha(warnColor, "40")
        successBadgeBg := AppThemeUtil.WithAlpha(successColor, "18")
        successHoverBg := AppThemeUtil.WithAlpha(successColor, "28")
        successPressBg := AppThemeUtil.WithAlpha(successColor, "40")
        ; 小字号状态标签混入正文色，浅色主题下避免亮黄色文字难以辨认。
        warnBadgeText := AppThemeUtil.BlendRgb(labelColor, warnColor, 0.55)
        ; 图标徽章底色：由主色（强调色）派生淡底，与输入框底色区分开。
        ; 用主色而不是 InputBg，是因为徽章属于「内容标识」而非「可输入区域」，
        ; 借用输入框底色会让两者在视觉上混同。
        iconBadgeBg := AppThemeUtil.WithAlpha(progress, "1E")
        panelBtnColor := AppThemeUtil.ResolveColor(colors, "Panel_BtnColor")
        panelBtnText := AppThemeUtil.ResolveColor(colors, "Panel_BtnText")
        panelBg := AppThemeUtil.ResolveColor(colors, "Panel_BgColor")
        panelTitleBg := AppThemeUtil.ResolveColor(colors, "Panel_TitleBg")
        panelTitleText := AppThemeUtil.ResolveColor(colors, "Panel_TitleText")
        ; 页签选中背景：主题强调色低透明度（各主题自动适配，见主窗口 tabItemStyle 的 TabSelBg）
        tabSelBg := AppThemeUtil.WithAlpha(progress, "80")
        btnPressBg := AppThemeUtil.AdjustRgbBrightness(editHoverBg, 0.90)
        actionPressBg := AppThemeUtil.AdjustRgbBrightness(actionHoverBg, 0.92)
        ; 主界面主要轮廓描边沿用主题分组描边。
        outlineStroke := groupStroke
        ; 浮层优先用可配槽；缺省预设已按抬升面写好，MakeElevatedSurface 仅作兜底。
        elevatedBg := AppThemeUtil.ResolveColor(colors, "Win_ElevatedBg")
        if (elevatedBg == "" || elevatedBg == "#FF000000")
            elevatedBg := AppThemeUtil.MakeElevatedSurface(inputBg, windowBg)
        ; 蒙层 / 禁用面：由窗底明度派生，不占槽位。
        isDarkWin := AppThemeUtil.RgbLuma(windowBg) < 140
        modalScrim := AppThemeUtil.WithAlpha("#FF000000", isDarkWin ? "99" : "4D")
        disabledSurface := AppThemeUtil.WithAlpha(inputBg, isDarkWin ? "66" : "80")
        mainButtonColors := AppThemeUtil.MainButtonColors(windowBg, progress, labelColor, actionBg, actionText, errorColor, warnColor, groupStroke)
        ; 标题栏和底栏按钮以实际标题底色计算，确保悬停与底色有足够差异。
        mainButtonColors["MainChromeHoverBg"] := AppThemeUtil.ButtonStateBg(titleBg, progress, titleText, 0.26, 32)
        mainButtonColors["MainChromePressBg"] := AppThemeUtil.ButtonStateBg(titleBg, progress, titleText, 0.40, 48)
        mainButtonColors["MainNavSelectedHoverBg"] := AppThemeUtil.ButtonStateBg(editHoverBg, progress, labelColor, 0.28, 28)

        ; 合并为一次 BatchUpdate：~28 条资源逐条 Update 是 28 次同步 IPC 往返（拖慢开窗）
        if (ui.HasMethod("BatchUpdate")) {
            batch := [
                {ControlName: "Resource", PropertyName: "TitleBarColor", Value: titleBg},
                {ControlName: "Resource", PropertyName: "TitleBarForeground", Value: titleText},
                {ControlName: "Resource", PropertyName: "BgColor", Value: windowBg},
                {ControlName: "Resource", PropertyName: "TextMain", Value: labelColor},
                {ControlName: "Resource", PropertyName: "TextSub", Value: textSub},
                ; 内容面用输入底色抬升一层，避免 ControlBg ≡ BgColor 糊成一片。
                {ControlName: "Resource", PropertyName: "ControlBg", Value: inputBg},
                {ControlName: "Resource", PropertyName: "ControlBorder", Value: groupStroke},
                {ControlName: "Resource", PropertyName: "GroupStroke", Value: groupStroke},
                {ControlName: "Resource", PropertyName: "WindowBorderBrush", Value: groupStroke},
                {ControlName: "Resource", PropertyName: "GraphLine", Value: graphLine},
                {ControlName: "Resource", PropertyName: "GraphConn", Value: graphConn},
                {ControlName: "Resource", PropertyName: "GraphConnSel", Value: graphConnSel},
                {ControlName: "Resource", PropertyName: "InputBg", Value: inputBg},
                {ControlName: "Resource", PropertyName: "InputStroke", Value: inputStroke},
                {ControlName: "Resource", PropertyName: "InputText", Value: inputText},
                {ControlName: "Resource", PropertyName: "EditBg", Value: editBg},
                {ControlName: "Resource", PropertyName: "EditStroke", Value: editStroke},
                {ControlName: "Resource", PropertyName: "EditText", Value: editText},
                {ControlName: "Resource", PropertyName: "EditHoverBg", Value: editHoverBg},
                {ControlName: "Resource", PropertyName: "EditHoverStroke", Value: editHoverStroke},
                {ControlName: "Resource", PropertyName: "ActionBg", Value: actionBg},
                {ControlName: "Resource", PropertyName: "ActionStroke", Value: actionStroke},
                {ControlName: "Resource", PropertyName: "ActionText", Value: actionText},
                {ControlName: "Resource", PropertyName: "ActionHoverBg", Value: actionHoverBg},
                {ControlName: "Resource", PropertyName: "ActionHoverStroke", Value: actionHoverStroke},
                {ControlName: "Resource", PropertyName: "Accent", Value: progress},
                {ControlName: "Resource", PropertyName: "ProgressBar", Value: progress},
                ; 键盘焦点框跟随主色：组件库里是写死兜底值，这里刷成当前主题。
                {ControlName: "Resource", PropertyName: "FocusVisualBrush", Value: progress},
                ; 页签选中背景（主窗口 tabItemStyle 用）
                {ControlName: "Resource", PropertyName: "TabSelBg", Value: tabSelBg},
                {ControlName: "Resource", PropertyName: "BtnPressBg", Value: btnPressBg},
                {ControlName: "Resource", PropertyName: "ActionPressBg", Value: actionPressBg},
                {ControlName: "Resource", PropertyName: "OutlineStroke", Value: outlineStroke},
                {ControlName: "Resource", PropertyName: "ScrollBarHover", Value: progress},
                ; 语义色：警告 / 错误 / 通知 / 成功，随主题变化（提示文字、徽章、危险按钮等使用）
                {ControlName: "Resource", PropertyName: "WarnColor", Value: warnColor},
                {ControlName: "Resource", PropertyName: "ErrorColor", Value: errorColor},
                {ControlName: "Resource", PropertyName: "NoticeColor", Value: noticeColor},
                {ControlName: "Resource", PropertyName: "SuccessColor", Value: successColor},
                ; 可点击文字专用色：比图形强调色更亮，保证文字可读
                {ControlName: "Resource", PropertyName: "TextLink", Value: textLink},
                ; 状态叠加层：由 ErrorColor / WarnColor / SuccessColor 派生，随主题自动变化
                {ControlName: "Resource", PropertyName: "DangerHoverBg", Value: dangerHoverBg},
                {ControlName: "Resource", PropertyName: "DangerPressBg", Value: dangerPressBg},
                {ControlName: "Resource", PropertyName: "ErrorBtnHover", Value: errorBtnHover},
                {ControlName: "Resource", PropertyName: "ErrorBtnPress", Value: errorBtnPress},
                {ControlName: "Resource", PropertyName: "WarnBadgeBg", Value: warnBadgeBg},
                {ControlName: "Resource", PropertyName: "WarnBadgeText", Value: warnBadgeText},
                {ControlName: "Resource", PropertyName: "WarnHoverBg", Value: warnHoverBg},
                {ControlName: "Resource", PropertyName: "WarnPressBg", Value: warnPressBg},
                {ControlName: "Resource", PropertyName: "SuccessBadgeBg", Value: successBadgeBg},
                {ControlName: "Resource", PropertyName: "SuccessHoverBg", Value: successHoverBg},
                {ControlName: "Resource", PropertyName: "SuccessPressBg", Value: successPressBg},
                {ControlName: "Resource", PropertyName: "IconBadgeBg", Value: iconBadgeBg},
                ; 浮层 / 侧栏 / 蒙层 / 禁用面
                {ControlName: "Resource", PropertyName: "DropdownBg", Value: elevatedBg},
                {ControlName: "Resource", PropertyName: "SurfaceElevated", Value: elevatedBg},
                {ControlName: "Resource", PropertyName: "SidebarColor", Value: sidebarColor},
                {ControlName: "Resource", PropertyName: "ModalScrim", Value: modalScrim},
                {ControlName: "Resource", PropertyName: "DisabledSurface", Value: disabledSurface},
                ; 列表斑马纹：取标题色 RGB，降低透明度，随主题变化
                {ControlName: "Resource", PropertyName: "ListAltBg", Value: AppThemeUtil.MakeListAltBg(titleBg)},
                {ControlName: "Resource", PropertyName: "ListRowAltBg", Value: AppThemeUtil.MakeListRowAltBg(windowBg, actionBg)},
                {ControlName: "Resource", PropertyName: "ListRowForbidBg", Value: AppThemeUtil.MakeListRowForbidBg(windowBg, actionBg)},
                {ControlName: "Resource", PropertyName: "FoldHeaderBg", Value: AppThemeUtil.MakeFoldHeaderBg(windowBg, progress)},
                {ControlName: "Resource", PropertyName: "FoldAltBg", Value: AppThemeUtil.MakeFoldAltBg(windowBg, actionBg)},
                {ControlName: "DragArea", PropertyName: "Background", Value: titleBg},
                {ControlName: "Window", PropertyName: "Background", Value: windowBg}
            ]
            for key, value in mainButtonColors
                batch.Push({ControlName: "Resource", PropertyName: key, Value: value})
            if (!preserveUIPanelColors) {
                batch.Push({ControlName: "Resource", PropertyName: "UIPanelBtnColor", Value: panelBtnColor})
                batch.Push({ControlName: "Resource", PropertyName: "UIPanelBtnText", Value: panelBtnText})
                batch.Push({ControlName: "Resource", PropertyName: "UIPanelBgColor", Value: panelBg})
                batch.Push({ControlName: "Resource", PropertyName: "UIPanelTitleBg", Value: panelTitleBg})
                batch.Push({ControlName: "Resource", PropertyName: "UIPanelTitleText", Value: panelTitleText})
            }
            if (isLayeredWin) {
                kept := []
                for entry in batch {
                    if (entry.ControlName == "Window" && entry.PropertyName == "Background")
                        continue
                    kept.Push(entry)
                }
                batch := kept
            }
            ui.BatchUpdate(batch)
        } else {
            try ui.Update("Resource", "TitleBarColor", titleBg)
            try ui.Update("Resource", "TitleBarForeground", titleText)
            try ui.Update("Resource", "BgColor", windowBg)
            try ui.Update("Resource", "TextMain", labelColor)
            try ui.Update("Resource", "TextSub", textSub)
            try ui.Update("Resource", "ControlBg", inputBg)
            if (!preserveUIPanelColors) {
                try ui.Update("Resource", "UIPanelBtnColor", panelBtnColor)
                try ui.Update("Resource", "UIPanelBtnText", panelBtnText)
                try ui.Update("Resource", "UIPanelBgColor", panelBg)
                try ui.Update("Resource", "UIPanelTitleBg", panelTitleBg)
                try ui.Update("Resource", "UIPanelTitleText", panelTitleText)
            }
            try ui.Update("Resource", "ControlBorder", groupStroke)
            try ui.Update("Resource", "GroupStroke", groupStroke)
            try ui.Update("Resource", "WindowBorderBrush", groupStroke)
            try ui.Update("Resource", "GraphLine", graphLine)
            try ui.Update("Resource", "GraphConn", graphConn)
            try ui.Update("Resource", "GraphConnSel", graphConnSel)
            try ui.Update("Resource", "InputBg", inputBg)
            try ui.Update("Resource", "InputStroke", inputStroke)
            try ui.Update("Resource", "InputText", inputText)
            try ui.Update("Resource", "EditBg", editBg)
            try ui.Update("Resource", "EditStroke", editStroke)
            try ui.Update("Resource", "EditText", editText)
            try ui.Update("Resource", "EditHoverBg", editHoverBg)
            try ui.Update("Resource", "EditHoverStroke", editHoverStroke)
            try ui.Update("Resource", "ActionBg", actionBg)
            try ui.Update("Resource", "ActionStroke", actionStroke)
            try ui.Update("Resource", "ActionText", actionText)
            try ui.Update("Resource", "ActionHoverBg", actionHoverBg)
            try ui.Update("Resource", "ActionHoverStroke", actionHoverStroke)
            try ui.Update("Resource", "Accent", progress)
            try ui.Update("Resource", "ProgressBar", progress)
            try ui.Update("Resource", "FocusVisualBrush", progress)
            ; 页签选中背景（主窗口 tabItemStyle 用）
            try ui.Update("Resource", "TabSelBg", tabSelBg)
            try ui.Update("Resource", "BtnPressBg", btnPressBg)
            try ui.Update("Resource", "ActionPressBg", actionPressBg)
            try ui.Update("Resource", "OutlineStroke", outlineStroke)
            try ui.Update("Resource", "ScrollBarHover", progress)
            try ui.Update("Resource", "WarnColor", warnColor)
            try ui.Update("Resource", "ErrorColor", errorColor)
            try ui.Update("Resource", "NoticeColor", noticeColor)
            try ui.Update("Resource", "SuccessColor", successColor)
            try ui.Update("Resource", "TextLink", textLink)
            try ui.Update("Resource", "DangerHoverBg", dangerHoverBg)
            try ui.Update("Resource", "DangerPressBg", dangerPressBg)
            try ui.Update("Resource", "ErrorBtnHover", errorBtnHover)
            try ui.Update("Resource", "ErrorBtnPress", errorBtnPress)
            try ui.Update("Resource", "WarnBadgeBg", warnBadgeBg)
            try ui.Update("Resource", "WarnBadgeText", warnBadgeText)
            try ui.Update("Resource", "WarnHoverBg", warnHoverBg)
            try ui.Update("Resource", "WarnPressBg", warnPressBg)
            try ui.Update("Resource", "SuccessBadgeBg", successBadgeBg)
            try ui.Update("Resource", "SuccessHoverBg", successHoverBg)
            try ui.Update("Resource", "SuccessPressBg", successPressBg)
            try ui.Update("Resource", "IconBadgeBg", iconBadgeBg)
            for key, value in mainButtonColors
                try ui.Update("Resource", key, value)
            try ui.Update("Resource", "DropdownBg", elevatedBg)
            try ui.Update("Resource", "SurfaceElevated", elevatedBg)
            try ui.Update("Resource", "SidebarColor", sidebarColor)
            try ui.Update("Resource", "ModalScrim", modalScrim)
            try ui.Update("Resource", "DisabledSurface", disabledSurface)
            ; 列表斑马纹：取标题色 RGB，降低透明度，随主题变化
            try ui.Update("Resource", "ListAltBg", AppThemeUtil.MakeListAltBg(titleBg))
            try ui.Update("Resource", "ListRowAltBg", AppThemeUtil.MakeListRowAltBg(windowBg, actionBg))
            try ui.Update("Resource", "ListRowForbidBg", AppThemeUtil.MakeListRowForbidBg(windowBg, actionBg))
            try ui.Update("Resource", "FoldHeaderBg", AppThemeUtil.MakeFoldHeaderBg(windowBg, progress))
            try ui.Update("Resource", "FoldAltBg", AppThemeUtil.MakeFoldAltBg(windowBg, actionBg))
            try ui.Update("DragArea", "Background", titleBg)
            if (!isLayeredWin)
                try ui.Update("Window", "Background", windowBg)
        }
    }

    ; 主界面按钮使用独立派生色，不改变输入框的悬停配色或增加主题配置槽位。
    static MainButtonColors(bg, accent, text, action, actionText, danger, warning, track := "") {
        if (track == "")
            track := bg
        strong := AppThemeUtil.RgbLuma(bg) < 140
        actionContrast := AppThemeUtil.RgbLuma(actionText) >= 140 ? "#FF000000" : "#FFFFFFFF"
        return Map(
            "MainEditButtonBg", AppThemeUtil.BlendRgb(bg, accent, strong ? 0.12 : 0.08),
            "MainDeleteButtonBg", AppThemeUtil.BlendRgb(bg, danger, strong ? 0.18 : 0.14),
            "MainButtonHoverBg", AppThemeUtil.ButtonStateBg(bg, accent, text, strong ? 0.30 : 0.22, 28),
            "MainButtonPressBg", AppThemeUtil.ButtonStateBg(bg, accent, text, strong ? 0.44 : 0.34, 45),
            "MainSwitchHoverBg", AppThemeUtil.ButtonStateBg(track, accent, text, 0.30, 32),
            "MainSwitchPressBg", AppThemeUtil.ButtonStateBg(track, accent, text, 0.44, 48),
            "MainSelectedHoverBg", AppThemeUtil.ButtonStateBg(AppThemeUtil.BlendRgb(bg, accent, 0.50), accent, text, 0.22, 28),
            "MainActionHoverBg", AppThemeUtil.BlendRgb(action, actionContrast, 0.20),
            "MainActionPressBg", AppThemeUtil.BlendRgb(action, actionContrast, 0.34),
            "MainDangerHoverBg", AppThemeUtil.ButtonStateBg(bg, danger, text, strong ? 0.30 : 0.20, 28),
            "MainDangerPressBg", AppThemeUtil.ButtonStateBg(bg, danger, text, strong ? 0.44 : 0.32, 45),
            "MainDangerText", AppThemeUtil.BlendRgb(text, danger, 0.45),
            "MainDangerSolidHoverBg", AppThemeUtil.AdjustRgbBrightness(danger, 0.80),
            "MainDangerSolidPressBg", AppThemeUtil.AdjustRgbBrightness(danger, 0.66),
            "MainWarnHoverBg", AppThemeUtil.ButtonStateBg(bg, warning, text, strong ? 0.34 : 0.24, 28),
            "MainWarnPressBg", AppThemeUtil.ButtonStateBg(bg, warning, text, strong ? 0.46 : 0.36, 45))
    }

    static ButtonStateBg(bg, accent, text, amount, minDelta) {
        color := AppThemeUtil.BlendRgb(bg, accent, amount)
        base := AppThemeUtil.NormalizeArgb(bg)
        delta := 0
        for start in [4, 6, 8]
            delta := Max(delta, Abs(Integer("0x" SubStr(color, start, 2)) - Integer("0x" SubStr(base, start, 2))))
        if (delta >= minDelta)
            return color
        contrast := AppThemeUtil.NormalizeArgb(text)
        separation := 0
        for start in [4, 6, 8]
            separation := Max(separation, Abs(Integer("0x" SubStr(contrast, start, 2)) - Integer("0x" SubStr(base, start, 2))))
        if (separation < minDelta * 2) {
            contrast := AppThemeUtil.RgbLuma(bg) >= 128 ? "#FF000000" : "#FFFFFFFF"
            separation := Max(128, separation)
        }
        return AppThemeUtil.BlendRgb(bg, contrast, Max(amount, (minDelta + 1) / separation))
    }

    ; 列表交替行背景：标题色半透明（不同主题呈现不同色调）
    static MakeListAltBg(baseColor) {
        c := AppThemeUtil.NormalizeArgb(baseColor)  ; #AARRGGBB
        return "#40" SubStr(c, 4)                   ; ~25% 不透明度
    }

    ; 把 overlay 按 amt(0~1) 混进底色，得到不透明色（斑马纹/模块头跟主题色走）
    static BlendRgb(baseColor, overlayColor, amt) {
        amt := Max(0.0, Min(1.0, Float(amt)))
        b := AppThemeUtil.NormalizeArgb(baseColor)
        o := AppThemeUtil.NormalizeArgb(overlayColor)
        br := Integer("0x" SubStr(b, 4, 2)), bg := Integer("0x" SubStr(b, 6, 2)), bb := Integer("0x" SubStr(b, 8, 2))
        or_ := Integer("0x" SubStr(o, 4, 2)), og := Integer("0x" SubStr(o, 6, 2)), ob := Integer("0x" SubStr(o, 8, 2))
        r := Min(255, Max(0, Round(br * (1 - amt) + or_ * amt)))
        g := Min(255, Max(0, Round(bg * (1 - amt) + og * amt)))
        b2 := Min(255, Max(0, Round(bb * (1 - amt) + ob * amt)))
        return Format("#FF{:02X}{:02X}{:02X}", r, g, b2)
    }

    ; 禁用/跳过：同色轻微下沉，不铺灰块；内容变淡靠 Opacity
    static MakeListRowForbidBg(windowBg, actionBg) {
        factor := (AppThemeUtil.RgbLuma(windowBg) >= 140) ? 0.94 : 0.86
        return AppThemeUtil.AdjustRgbBrightness(windowBg, factor)
    }

    ; 宏行斑马：浅粉（比窗口白粉略深），混入少量操作色
    static MakeListRowAltBg(windowBg, actionBg) {
        c := AppThemeUtil.BlendRgb(windowBg, actionBg, 0.04)
        if (AppThemeUtil.RgbLuma(c) >= AppThemeUtil.RgbLuma(windowBg) - 3)
            c := AppThemeUtil.AdjustRgbBrightness(windowBg, 0.98)
        return c
    }

    ; 模块斑马：混入操作色，比宏行更深一档，无分割线时也能分清
    static MakeFoldAltBg(windowBg, actionBg) {
        c := AppThemeUtil.BlendRgb(windowBg, actionBg, 0.22)
        if (AppThemeUtil.RgbLuma(c) >= AppThemeUtil.RgbLuma(windowBg) - 8)
            c := AppThemeUtil.AdjustRgbBrightness(windowBg, 0.88)
        return c
    }

    static RgbLuma(color) {
        c := AppThemeUtil.NormalizeArgb(color)
        r := Integer("0x" SubStr(c, 4, 2)), g := Integer("0x" SubStr(c, 6, 2)), b := Integer("0x" SubStr(c, 8, 2))
        return Round(0.299 * r + 0.587 * g + 0.114 * b)
    }

    ; 模块头与偶数宏行同色（ControlBg / 窗口底），奇数行才用斑马纹加深
    ; 模块头底色：由主题主色混出的淡底（不写死颜色，换主题跟着变）
    static MakeFoldHeaderBg(windowBg, accent) {
        return AppThemeUtil.BlendRgb(windowBg, accent, 0.20)
    }

    ; 浮层表面：暗色内容面再抬亮一档；亮色已接近白则保持内容面（靠描边区分）。
    static MakeElevatedSurface(contentBg, windowBg) {
        luma := AppThemeUtil.RgbLuma(contentBg)
        if (luma >= 245)
            return AppThemeUtil.NormalizeArgb(contentBg)
        if (luma >= 180)
            return AppThemeUtil.BlendRgb(contentBg, "#FFFFFFFF", 0.35)
        ; 暗色：相对内容面提亮，并略高于窗底，形成 Layer2。
        raised := AppThemeUtil.AdjustRgbBrightness(contentBg, 1.14)
        if (AppThemeUtil.RgbLuma(raised) <= AppThemeUtil.RgbLuma(contentBg) + 4)
            raised := AppThemeUtil.BlendRgb(contentBg, "#FFFFFFFF", 0.10)
        return raised
    }

    ; 按 factor 缩放 RGB（factor<1 略加深，用于按钮按下背景）
    static AdjustRgbBrightness(color, factor := 1.0) {
        c := AppThemeUtil.NormalizeArgb(color)  ; #AARRGGBB
        r := Min(255, Max(0, Round(Integer("0x" SubStr(c, 4, 2)) * factor)))
        g := Min(255, Max(0, Round(Integer("0x" SubStr(c, 6, 2)) * factor)))
        b := Min(255, Max(0, Round(Integer("0x" SubStr(c, 8, 2)) * factor)))
        return Format("#FF{:02X}{:02X}{:02X}", r, g, b)
    }

    ; #AARRGGBB 颜色上叠加透明度：alphaHex 为两位十六进制（"40"≈25%）
    static WithAlpha(color, alphaHex) {
        c := AppThemeUtil.NormalizeArgb(color)      ; #AARRGGBB
        return "#" alphaHex SubStr(c, 4)
    }

    ; 次要文字色：从主文字色出发，朝底色方向退，退到「刚好还达标」为止。
    ; 直接拿主文字色当次要文字会丢掉层级；一直退到不达标又会低于 AA。
    ; bgList 传实际会落到的底色（窗口底、底栏），按其中最难的那个保证下限。
    ; 返回不透明色值：透明度叠加会随底色漂移，同一个 0x99 在不同主题下差近 1 个对比度档。
    static SecondaryTextColor(baseColor, bgList, targetRatio := 4.5) {
        if (!IsObject(bgList))
            bgList := [bgList]
        c := AppThemeUtil.NormalizeArgb(baseColor)
        bgs := []
        for bgColor in bgList {
            b := AppThemeUtil.NormalizeArgb(bgColor)
            bgs.Push((Integer("0x" SubStr(b, 4, 2)) << 16) | (Integer("0x" SubStr(b, 6, 2)) << 8) | Integer("0x" SubStr(b, 8, 2)))
        }
        ; 用第一项底色判断方向：亮底往浅退，暗底往深退。
        base := bgs[1]
        br := (base >> 16) & 0xFF, bgc := (base >> 8) & 0xFF, bb := base & 0xFF
        towardBg := ((0.2126 * br + 0.7152 * bgc + 0.0722 * bb) / 255) > 0.5
        r := Integer("0x" SubStr(c, 4, 2)), g := Integer("0x" SubStr(c, 6, 2)), bl := Integer("0x" SubStr(c, 8, 2))
        best := c
        loop 255 {
            nr := towardBg ? Min(255, r + 3) : Max(0, r - 3)
            ng := towardBg ? Min(255, g + 3) : Max(0, g - 3)
            nb := towardBg ? Min(255, bl + 3) : Max(0, bl - 3)
            if (nr == r && ng == g && nb == bl)
                break
            cand := Format("#FF{:02X}{:02X}{:02X}", nr, ng, nb)
            candRgb := (nr << 16) | (ng << 8) | nb
            ok := true
            for bgRgb in bgs {
                if (AppThemeUtil._ContrastOn(candRgb, bgRgb) < targetRatio) {
                    ok := false
                    break
                }
            }
            if (!ok)
                break       ; 再退就不达标，保留上一档
            best := cand
            r := nr, g := ng, bl := nb
        }
        return best
    }

    ; 两色 WCAG 对比度（输入为 0xRRGGBB 整数）。
    static _ContrastOn(rgb1, rgb2) {
        l1 := AppThemeUtil._RelLuminance(rgb1)
        l2 := AppThemeUtil._RelLuminance(rgb2)
        hi := Max(l1, l2), lo := Min(l1, l2)
        return (hi + 0.05) / (lo + 0.05)
    }

    static _RelLuminance(rgb) {
        channels := [(rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF]
        sum := 0.0, weights := [0.2126, 0.7152, 0.0722]
        loop 3 {
            c := channels[A_Index] / 255
            c := c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4
            sum += c * weights[A_Index]
        }
        return sum
    }

    ; 刷新已打开的全部 XAML 窗口（主题确定后主界面、编辑窗、设置窗等）
    static RefreshAllOpenWindows() {
        colors := IsObject(MainSoftData.ThemeColors) ? MainSoftData.ThemeColors : Map()
        try {
            if (IsSet(XAMLHost) && XAMLHost.HasOwnProp("_instances")) {
                for , host in XAMLHost._instances {
                    if (!IsObject(host) || !host.HasProp("wpfHwnd") || !host.wpfHwnd)
                        continue
                    if (!DllCall("user32\IsWindow", "Ptr", host.wpfHwnd, "Int"))
                        continue
                    AppThemeUtil.ApplyWinThemeToXaml(host, colors)
                }
            }
        }
        AppThemeUtil.RefreshOpenSettingWindows()
        if (IsSet(MacroGraphGui) && IsObject(MacroGraphGui))
            try MacroGraphGui.RefreshOpenThemes()
        if (IsSet(MyUIMacroGui) && IsObject(MyUIMacroGui))
            MyUIMacroGui.ApplyThemeColors()
        if (IsSet(MyCMDTipGui) && IsObject(MyCMDTipGui))
            MyCMDTipGui.ApplyThemeColors()
        if (IsSet(MyMenuWheel) && IsObject(MyMenuWheel))
            MyMenuWheel.ApplyThemeColors()
        ; 以下窗口的配色在开窗时以实色写进 XAML，不引用 DynamicResource，
        ; 只刷资源不会变色，必须显式推一次控件属性。
        try {
            if (IsSet(MyHudMap) && IsObject(MyHudMap)) {
                for , hud in MyHudMap {
                    if (IsObject(hud) && hud.HasMethod("ApplyThemeColors"))
                        hud.ApplyThemeColors()
                }
            }
        }
        try AppThemeUtil._RefreshBallThemes()
    }

    ; 悬浮球类：球的底色是实色，切主题需单独刷新
    static _RefreshBallThemes() {
        try {
            if (IsSet(MacroStatusGui))
                MacroStatusGui.ApplyThemeColors()
        }
        try {
            if (IsSet(MyVarListenGui) && IsObject(MyVarListenGui))
                MyVarListenGui.ApplyBallThemeColor()
        }
    }

    ; 刷新已打开的通用窗口类设置界面（主题保存后同步）
    ; 用类名字符串动态解析：Worker 未 Include 这些 Gui，直接写类名会触发 #Warn / 编译失败
    static RefreshOpenSettingWindows() {
        classNames := ["HotkeySettingGui", "ToolRecordSettingGui", "MenuWheelGlobalSettingGui",
            "UIMacroPosSettingGui", "ThemeSettingGui",
            "TimingGui", "MenuMacroSettingGui", "UIMacroSettingGui"]
        for name in classNames {
            try {
                if (!IsSet(%name%))
                    continue
                cls := %name%
                if (!IsObject(cls) || !cls.HasOwnProp("instances"))
                    continue
                for , inst in cls.instances {
                    if (!inst.closed && IsObject(inst.ui))
                        AppThemeUtil.ApplyWinThemeToXaml(inst.ui)
                }
            }
        }
        ; 变量监视器 / 变量修改（非 instances 模式）
        try {
            if (IsSet(MyVarListenGui) && IsObject(MyVarListenGui)
                && !MyVarListenGui.closed && IsObject(MyVarListenGui.ui))
                AppThemeUtil.ApplyWinThemeToXaml(MyVarListenGui.ui)
        }
        try {
            if (IsSet(MyVarListenGui) && IsObject(MyVarListenGui)
                && IsObject(MyVarListenGui.ModifyGui)
                && !MyVarListenGui.ModifyGui.closed && IsObject(MyVarListenGui.ModifyGui.ui))
                AppThemeUtil.ApplyWinThemeToXaml(MyVarListenGui.ModifyGui.ui)
        }
    }

    ; 已收缩：各窗标题栏铬钮请用 Style="{StaticResource TitleBarCloseButton}"（XAML_Host 补丁也会强制套上）。
    ; 本方法仅作旧 InjectResources 兼容，视觉与 TitleBarCloseButton 相同。
    static TitleCloseBtnStyle() {
        return '<Style TargetType="Button"><Setter Property="BorderThickness" Value="0"/><Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/><Setter Property="VerticalAlignment" Value="Stretch"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="border" Background="{TemplateBinding Background}" CornerRadius="{DynamicResource CloseBtnRadius}" HorizontalAlignment="Stretch" VerticalAlignment="Stretch" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="border" Property="Background" Value="{DynamicResource EditHoverBg}"/></Trigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="border" Property="Background" Value="{DynamicResource BtnPressBg}"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
    }
}
