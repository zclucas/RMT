#Requires AutoHotkey v2.0

class JumpArrowOverlay {
    static Update(ui, roots, treeName := "MacroTree") {
        if !(ui is XAMLHost) || treeName != "MacroTree"
            return
        flat := []
        for root in roots
            JumpArrowOverlay._CollectVisible(root, 0, flat)

        pairs := []
        for idx, item in flat {
            node := item.node
            arr := StrSplit(node.text, "_")
            cmdKey := GetLangKey(arr[1])
            if (cmdKey == "")
                cmdKey := arr[1]
            if (cmdKey != "流程控制")
                continue
            if (arr.Length < 2)
                continue
            action := GetLangKey(arr[2])
            if (action == "")
                action := arr[2]
            levels := (arr.Length >= 3 && IsInteger(arr[3]) && Integer(arr[3]) >= 1) ? Integer(arr[3]) : 1

            targetNode := JumpArrowOverlay._FindTargetNode(node, action, levels)
            if !IsObject(targetNode)
                continue

            toIdx := -1
            toDepth := 0
            if (action == "循环-跳过本轮") {
                for j, it2 in flat {
                    if (it2.node == targetNode) {
                        toIdx := j - 1
                        toDepth := it2.depth
                        break
                    }
                }
            } else {
                lastSub := -1
                targetDepth := -1
                for j, it2 in flat {
                    if (it2.node == targetNode) {
                        lastSub := j - 1
                        targetDepth := it2.depth
                        continue
                    }
                    if (lastSub >= 0) {
                        if (it2.depth > targetDepth)
                            lastSub := j - 1
                        else
                            break
                    }
                }
                if (lastSub >= 0) {
                    toIdx := (lastSub + 1 < flat.Length) ? (lastSub + 1) : lastSub
                    toDepth := flat[toIdx + 1].depth
                }
            }
            if (toIdx >= 0)
                pairs.Push((idx - 1) ":" toIdx ":" item.depth ":" toDepth)
        }

        xml := ""
        fontSize := XAMLHost.MacroBodyFontSize()
        rowH := fontSize * 2 + 1.5
        slotW := 20
        for k, p in pairs {
            parts := StrSplit(p, ":")
            f := Integer(parts[1]), t := Integer(parts[2]), fd := Integer(parts[3]), td := Integer(parts[4])
            y1 := Round(f * rowH + rowH / 2)
            y2 := Round(t * rowH + rowH / 2)
            xFrom := slotW + fd * slotW
            xTo := slotW + td * slotW
            xLeft := Max(4, 10 - Mod(k - 1, 3) * 3)
            xml .= Format('<Polyline Points="{1},{2} {3},{2} {3},{4} {5},{4}" Stroke="{DynamicResource Accent}" StrokeThickness="1.5" StrokeDashArray="4,3"/>', xFrom, y1, xLeft, y2, xTo)
            xml .= Format('<Polyline Points="{1},{2} {3},{4} {1},{5}" Stroke="{DynamicResource Accent}" StrokeThickness="1.5"/>', xTo - 4, y2 - 3.5, xTo, y2, y2 + 3.5)
        }
        try {
            ui.Update("JumpArrowCanvas", "ClearItems", "")
            if (xml != "")
                ui.Update("JumpArrowCanvas", "AddXamlItem", '<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation">' xml '</Grid>')
        }
    }

    static _CollectVisible(node, depth, flat) {
        flat.Push({node: node, depth: depth})
        if (node.expanded && node.children.Length) {
            for child in node.children
                JumpArrowOverlay._CollectVisible(child, depth + 1, flat)
        }
    }

    static _FindTargetNode(node, action, levels) {
        cur := node.parent
        rem := levels
        while IsObject(cur) {
            key := GetCommandKey(GetCmdOnlyText(cur.text))
            matched := false
            if (action == "循环-跳过本轮" || action == "循环-跳出")
                matched := (key == "循环")
            else if (action == "分支-跳出")
                matched := (key == "如果" || key == "如果Pro" || key == "搜索" || key == "搜索Pro" || key == "搜索All" || key == "搜索Combo" || key == "YOLO")
            else if (action == "区块-跳出")
                matched := (key == "区块注释")
            if (matched) {
                rem -= 1
                if (rem <= 0)
                    return cur
            }
            cur := cur.parent
        }
        return ""
    }
}
