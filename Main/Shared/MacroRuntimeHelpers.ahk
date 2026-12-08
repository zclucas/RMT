GetRandomStr(length) {
    result := Random(1, 9)
    loop length {
        if (A_Index + 1 > length)
            break

        result .= Random(0, 9)
    }
    return result
}

WaitIfPaused(tableItem, itemIndex) {
    item := tableItem.Items[itemIndex]
    if (!item)
        return
    while (item.Pause) {
        if (item.Killed)
            break

        Sleep(200)
    }
}

; 可中断休眠：间隔内定期检查暂停/终止
InterruptibleSleep(tableItem, index, duration, waitWhilePaused := true) {
    if (duration <= 0)
        return
    item := tableItem.Items[index]
    curTime := 0
    clip := Min(100, duration)
    while (curTime < duration) {
        if (waitWhilePaused)
            WaitIfPaused(tableItem, index)
        if (item && item.Killed)
            break
        Sleep(clip)
        curTime += clip
        clip := Min(waitWhilePaused ? 500 : 100, duration - curTime)
    }
}

; ============================================================
; 折叠归属辅助（对象化）：条目通过 item.FoldID 归属折叠框
; ============================================================
; 条目所属折叠框下标（1 基；无归属或找不到返回 0）
GetItemFoldIndex(tableItem, itemIndex) {
    item := tableItem.Items[itemIndex]
    if (!item || item.FoldID == "")
        return 0
    return GetFoldIndexInTable(tableItem, item.FoldID)
}

; 统一获取某项的所有Fold信息（对象化：条目 FoldID → 折叠框）
GetItemFoldData(tableItem, itemIndex) {
    item := tableItem.Items[itemIndex]
    if (!item || item.FoldID == "")
        return { foldIndex: 0, forbidState: false, frontInfo: "", kind: "Trigger", offset: 1 }

    for Index, fold in tableItem.Folds {
        if (fold.ID == item.FoldID) {
            return {
                foldIndex: Index,
                forbidState: fold.ForbidState,
                frontInfo: fold.FrontInfo,
                kind: GetFoldKind(fold, tableItem),
                offset: 1
            }
        }
    }
    return { foldIndex: 0, forbidState: false, frontInfo: "", kind: "Trigger", offset: 1 }
}

GetItemFoldForbidState(tableItem, itemIndex) {
    return GetItemFoldData(tableItem, itemIndex).forbidState
}

; 按条目的 FoldID 取所属模块绑定。宏条目自己的窗口绑定由 ResolveBindWindow 处理。
GetItemModuleWindowBinding(tableItem, itemIndex) {
    return GetItemFoldData(tableItem, itemIndex).frontInfo
}

GetItemOffsetOfFold(tableItem, itemIndex) {
    return GetItemFoldData(tableItem, itemIndex).offset
}

CustomMsgBox(Text := "", Title := "", Buttons := "") {
    ; 兼容旧调用：统一使用 XAML 对话框，返回按钮序号（关闭返回 0）。
    return RmtDialog.Choose(Text, Title, StrSplit(Buttons, "|"))
}

IncrementText(strArr, str) {
    str := IncrementTextNumber(str)
    for curStr in strArr {
        if (str == curStr)
            return IncrementText(strArr, str)
    }
    return str
}

IncrementTextNumber(str) {
    ; 使用正则表达式匹配文本+数字的模式
    if (RegExMatch(str, "^(.*?)(\d+)$", &match)) {
        ; 如果匹配成功，提取文本部分和数字部分
        textPart := match[1]
        numberPart := match[2]

        ; 将数字部分转换为整数并加1
        newNumber := Integer(numberPart) + 1

        ; 返回文本+新数字
        return textPart . newNumber
    }
    else {
        ; 如果没有数字部分，直接在后面添加"1"
        return str . "1"
    }
}

; phase 区分开始/结束；循环提示策略只在首轮开始或末轮结束播放。
PlayMacroIterationCue(tableItem, itemIndex, phase, isFirst, isLast) {
    item := tableItem.Items[itemIndex]
    if (!item)
        return
    if (item.TipSoundRules != "") {
        if (item.Killed)
            return
        if (phase == "开始") {
            if (isFirst)
                MacroCueRules.PlayPhase(item, "pre")
            MacroCueRules.PlayPhase(item, "loopPre")
        } else {
            MacroCueRules.PlayPhase(item, "loopPost")

        }
        return
    }
    if (phase == "开始") {
        if (RuntimeChoice.Key("StartTipSound", item.StartTipSound) == "无")
            return

        if (RuntimeChoice.Key("StartTipSound", item.StartTipSound) == "触发提示") {
            PlayTipSound("开始")
            return
        }

        if (RuntimeChoice.Key("StartTipSound", item.StartTipSound) == "循环首次提示" && isFirst) {
            PlayTipSound("开始")
            return
        }
    }

    if (phase == "结束") {
        if (RuntimeChoice.Key("EndTipSound", item.EndTipSound) == "无")
            return

        if (RuntimeChoice.Key("EndTipSound", item.EndTipSound) == "结束提示") {
            PlayTipSound("结束")
            return
        }

        if (RuntimeChoice.Key("EndTipSound", item.EndTipSound) == "循环结束提示" && isLast) {
            PlayTipSound("结束")
            return
        }
    }
}

; phase 为开始、结束、终止，各自使用独立的内置提示音。
PlayTipSound(phase) {
    startPath := (IsSet(MainSoftData) && MainSoftData.StartTipAudio != "" && FileExist(MainSoftData.StartTipAudio)) ? MainSoftData.StartTipAudio : StartTipAudio
    endPath := (IsSet(MainSoftData) && MainSoftData.EndTipAudio != "" && FileExist(MainSoftData.EndTipAudio)) ? MainSoftData.EndTipAudio : EndTipAudio
    stopPath := (IsSet(MainSoftData) && MainSoftData.StopTipAudio != "" && FileExist(MainSoftData.StopTipAudio)) ? MainSoftData.StopTipAudio : ProjectRootDir "\Audio\Stop.wav"
    audioPathMap := Map("开始", startPath, "结束", endPath, "终止", stopPath)
    if (audioPathMap.Has(phase) && FileExist(audioPathMap[phase])) {
        SoundPlay(audioPathMap[phase])
    }
}

; 仅裁掉尾部未启用的行。中间的禁用行保留位置，与变量和值的下标对齐。
GetLastEnabledExtractRow(Arr) {
    Length := Arr.Length
    loop Arr.Length {
        index := Arr.Length - A_Index + 1
        if (Arr[index] == 0 || Arr[index] == false) {
            Length--
            continue
        }
        break
    }
    return Length
}

; 提示音规则使用稳定的时机键，空配置按旧数字配置迁移；{} 表示全部静音。
class MacroCueRules {
    static Get(item) {
        if (item.TipSoundRules != "") {
            try {
                rules := JSON.parse(item.TipSoundRules)
                if (rules is Map) {
                    valid := Map()
                    for phase in ["pre", "post", "stop", "loopPre", "loopPost"] {
                        if (rules.Has(phase) && Type(rules[phase]) == "String" && rules[phase] != "")
                            valid[phase] := rules[phase]
                    }
                    return valid
                }
            }
            return Map()
        }
        rules := Map()
        start := RuntimeChoice.Key("StartTipSound", item.StartTipSound)
        finish := RuntimeChoice.Key("EndTipSound", item.EndTipSound)
        if (start != "无")
            rules[start == "触发提示" ? "loopPre" : "pre"] := "开始"
        if (finish != "无")
            rules[finish == "结束提示" ? "loopPost" : "post"] := "结束"
        if (RuntimeChoice.Key("StopTipSound", item.StopTipSound) == "终止提示")
            rules["stop"] := "终止"
        return rules
    }

    static PlayPhase(item, phase) {
        rules := this.Get(item)
        if (rules.Has(phase))
            this.Play(rules[phase])
    }

    static Play(sound) {
        try {
            if (sound == "开始" || sound == "结束" || sound == "终止")
                PlayTipSound(sound)
            else if (FileExist(sound))
                SoundPlay(sound)
        } catch as err {
            RMTLog(RMT_LV_WARN, "macro", "提示音", err.Message)
        }
    }
}
