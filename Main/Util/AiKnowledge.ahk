#Requires AutoHotkey v2.0
#Include AiRequestPolicy.ahk
#Include AiUserKnowledge.ahk

class AiKnowledge {
    static Root() => RmtPaths.Script("Docs\Knowledge")

    static Search(query, customOnly := false, limit := 5, maxChars := 1400) {
        limit := Min(5, Max(1, Integer(limit)))
        maxChars := Min(1400, Max(160, Integer(maxChars)))
        query := Trim(SubStr(query, 1, 160))
        if (query == "")
            return JSON.stringify(Map("ok", JSON.false, "error", "请提供知识库检索关键词。"))
        root := this.Root()
        files := AiUserKnowledge.Files()
        if (!customOnly && !files.Count && !DirExist(root))
            return JSON.stringify(Map("ok", JSON.false, "error", "随包知识库缺失，请使用文件校验补齐。"))
        ; “窗口居中指令怎么用”中，通用词“指令”不能盖过具体操作名。
        subject := ""
        if (!customOnly && RegExMatch(query, "^(?:请问|如何使用|怎么用|介绍|解释)?\s*[「【“]?([A-Za-z0-9\x{4e00}-\x{9fff}]{2,20})[」】”]?\s*指令", &topic))
            subject := topic[1]
        terms := Map()
        ; 中文问题拆为相邻双字，英文标识保留整词；完整关键词额外加权。
        pos := 1
        while (pos := RegExMatch(query, "[A-Za-z0-9_.-]+|[\x{4e00}-\x{9fff}]+", &match, pos)) {
            word := StrLower(match[0])
            if (RegExMatch(word, "^[\x{4e00}-\x{9fff}]{3,}$")) {
                loop StrLen(word) - 1
                    terms[SubStr(word, A_Index, 2)] := true
            } else
                terms[word] := true
            pos += StrLen(match[0])
        }
        hits := []
        if (!customOnly) {
            ; 更新可能留下旧版文章。发行清单有效时只读取本版列出的文档。
            articles := A_IsCompiled ? RmtKnowledgeEntries(RmtPaths.Join(root, "files.txt")) : []
            if (articles.Length) {
                for name in articles {
                    filePath := RmtPaths.Join(root, name)
                    files[filePath] := filePath
                }
            } else {
                loop files RmtPaths.Join(root, "*.md"), "FR"
                    files[A_LoopFileFullPath] := A_LoopFileFullPath
            }
            ; 发行版的手册已同步到 Knowledge\Manual。
            if (!A_IsCompiled) {
                loop files RmtPaths.Script("Docs\Web\*.md"), "F"
                    files[A_LoopFileFullPath] := A_LoopFileFullPath
                files[RmtPaths.Script("README.md")] := RmtPaths.Script("README.md")
            }
        }
        ; 高频旧名称可能占满全部摘录。查用法时优先当前手册，版本问题仍按原分数检索。
        historyQuery := RegExMatch(query, "i)更新|版本|变更|新增|修复|改动|历史|发布|日志|changelog|release|version|\d+\.\d+")
        for path, source in files {
            commandManual := !historyQuery && source == path && RegExMatch(path, "i)\\(?:Manual|Web)\\指令手册\.md$")
            historyFile := !historyQuery && source == path && RegExMatch(path, "i)\\(?:Manual|Web)\\更新日志\.md$")
            try stream := FileOpen(path, "r", "UTF-8")
            catch
                continue
            SplitPath(path, , , , &title)
            titleScore := InStr(title, query) ? 12 : 0
            for term in terms {
                if (StrLen(term) >= 2 && InStr(title, term))
                    titleScore := Min(20, titleScore + 3)
            }
            offset := 1, excerpt := ""
            while (!stream.AtEOF) {
                more := stream.Read(1400 - StrLen(excerpt))
                if (more == "")
                    break
                excerpt .= more
                anchor := InStr(excerpt, query)
                score := anchor ? (commandManual ? 18 : 12) : 0
                if (subject != "" && InStr(excerpt, subject)) {
                    score += 12
                    if (RegExMatch(excerpt, "im)^## +\d+ +" subject "[ \t]*\r?$"))
                        score += 12
                }
                for term in terms {
                    found := 1
                    loop 3 {
                        found := InStr(excerpt, term, false, found)
                        if (!found)
                            break
                        if (!anchor)
                            anchor := found
                        score += StrLen(term) > 2 ? 3 : 1
                        found += StrLen(term)
                    }
                }
                if (score > 0 && (!customOnly || score >= 2 || terms.Count == 1)) {
                    score += titleScore
                    if (source != path)
                        score += 3
                    if (InStr(path, "\Manual\") || InStr(path, "\Web\") && !InStr(path, "\Knowledge\"))
                        score += 2
                    if (historyFile)
                        score := Max(1, score - 8)
                    at := 1
                    while (at <= hits.Length && hits[at]["score"] >= score)
                        at++
                    ; 先按原文打分，仅裁剪最终候选。偏移量仍指向返回片段的首字符。
                    if (at <= limit) {
                        start := Max(1, Min(anchor - maxChars // 3, StrLen(excerpt) - maxChars + 1))
                        if (start > 1 && (code := Ord(SubStr(excerpt, start, 1))) >= 0xDC00 && code <= 0xDFFF)
                            start--
                        part := SubStr(excerpt, start, maxChars)
                        if ((code := Ord(SubStr(part, -1))) >= 0xD800 && code <= 0xDBFF)
                            part := SubStr(part, 1, -1)
                        hit := Map("path", source, "offset", offset + start - 2, "score", score, "content", part)
                        hits.InsertAt(at, hit)
                        if (hits.Length > limit)
                            hits.Pop()
                    }
                }
                if (stream.AtEOF)
                    break
                excerpt := SubStr(excerpt, 1201)
                offset += 1200
            }
            stream.Close()
        }
        if (customOnly && !hits.Length)
            return ""
        return JSON.stringify(Map("ok", JSON.true, "query", query, "results", hits,
            "note", "按正文回答并注明文档名；无匹配不代表软件没有该功能，可换用简短关键词。"), 0)
    }
}
