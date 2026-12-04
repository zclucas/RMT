#Requires AutoHotkey v2.0

; 标准弹窗复用功能图标；显式传入的标题图标由标题栏优先保留。
RmtWindowTitleIcon(title) {
    static icons := [
        ["变量监视器", "monitor:variable"],
        ["宏监视器", "monitor:macro"],
        ["宏指令编辑器", "Images\Soft\MacroAction.png"],
        ["窗口绑定", "Images\Soft\WindowManage.png"],
        ["图片处理", Chr(0xE790)],
        ["文本构造", "Images\Soft\TextOps.png"],
        ["表达式", "Images\Soft\Operation.png"],
        ["分支", "Images\Soft\IfPro.png"],
        ["术语表", "Images\Soft\TextOps.png"],
        ["字串触发", "Images\Soft\Input.png"],
        ["定时", "Images\Soft\Time.png"],
        ["选择时间", "Images\Soft\Time.png"],
        ["键盘按键选择", "Images\Soft\KeyListen.png"],
        ["快捷方式编辑", Chr(0xE71B)],
        ["快捷键", "Images\Soft\Key.png"],
        ["下载管理", Chr(0xE896)],
        ["通知", Chr(0xE7F4)],
        ["日志中心", Chr(0xE9D9)],
        ["提交反馈", Chr(0xE939)],
        ["免责声明", Chr(0xE946)],
        ["使用说明", Chr(0xE8A5)],
        ["主题选项", Chr(0xE790)],
        ["配置管理", Chr(0xE8B7)],
        ["合并导入", Chr(0xE8B5)],
        ["共享中心", Chr(0xE72D)],
        ["共享详情", Chr(0xE72D)],
        ["上传分享", Chr(0xE898)],
        ["语音转文字", Chr(0xE720)],
        ["AI 设置", Chr(0xE713)],
        ["对话记录", Chr(0xE8F2)],
        ["右键菜单", Chr(0xE700)],
        ["轮盘选项", Chr(0xE713)],
        ["录制选项", Chr(0xE714)],
        ["界面浮窗", Chr(0xE737)],
        ["浮窗位置", Chr(0xE707)],
        ["当前页控件列表", Chr(0xE8A1)],
        ["挑选器", Chr(0xE707)],
        ["预览", Chr(0xE890)],
        ["修改", "Images\Soft\Var.png"],
        ["RMT错误", Chr(0xEA39)]
    ]
    for pair in icons {
        if (InStr(title, pair[1]) || InStr(title, GetLang(pair[1])))
            return pair[2]
    }
    icon := CmdEditorTitleIcon(title)
    if (icon != "")
        return icon
    for key in ["设置", "选项", "管理"] {
        if (InStr(title, key) || InStr(title, GetLang(key)))
            return Chr(0xE713)
    }
    return Chr(0xE8A5)
}
